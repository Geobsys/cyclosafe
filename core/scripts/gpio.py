#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# Crerated on Tue Aug 05 2025
# Updated on Wed Dec 23 2026
#
# This file is part of Cyclosafe
# Copyright (c) 2025 Nicolas Pirard @Anvently
#
# This software is governed by the CeCILL license under French law and
# abiding by the rules of distribution of free software. You can use,
# modify and/or redistribute the software under the terms of the CeCILL
# license as circulated by CEA, CNRS and INRIA at:
# https://cecill.info/licences/Licence_CeCILL-B_V1-en.html

# The gauge, the screen and the storage are optional: a failure of one of them is only printed.

import os, signal, subprocess, time

# Battery gauge and screen, on GPIO0 and GPIO1. See dtoverlay=i2c6 in setup/config.txt
GAUGE_I2C_BUS = 6
OLED_I2C_BUS = 6
OLED_I2C_ADDRESS = 0x3C
OLED_WIDTH = 128
OLED_HEIGHT = 32
OLED_LINE_HEIGHT = 11

class BatteryException(Exception):
	pass

BATTERY_SHUTDOWN = 254

NBR_CELLS = 2
CHARGE_VOLTAGE = 4.2
MIN_VOLTAGE = 3

VOLTAGE_RANGE = CHARGE_VOLTAGE - MIN_VOLTAGE
BUS_CHARGE_VOLTAGE = NBR_CELLS * CHARGE_VOLTAGE
BATTERY_VOLTAGE_TRESHOLD = BUS_CHARGE_VOLTAGE - (NBR_CELLS * VOLTAGE_RANGE)

def env_number(name, default):
	try:
		return float(os.getenv(name, default))
	except ValueError:
		print(f"Invalid value for {name}, using {default}", flush=True)
		return float(default)

LOW_BATTERY_PERCENT = env_number("LOW_BATTERY_PERCENT", 0.2)

LOW_STORAGE_TRESHOLD = env_number("LOW_STORAGE_TRESHOLD", 512)

# The records may be on their own partition
RECORD_PATH = os.getenv("CYCLOSAFE_RECORD") or "/"

class GPIOController():
	def __init__(self):
		self.battery_percent = None
		self.battery_low = False
		self.storage_percent = None
		self.storage_free_gb = None
		self.storage_low = False
		self.recording = False
		self.heartbeat = False

		self.oled = None
		self.gauge = None
		self.errors = {}
		self.stopping = False
		self.terminated = False

	def init_oled(self):
		from luma.core.interface.serial import i2c
		from luma.oled.device import ssd1306
		self.oled = ssd1306(i2c(port=OLED_I2C_BUS, address=OLED_I2C_ADDRESS), width=OLED_WIDTH, height=OLED_HEIGHT)

	def draw(self, lines):
		if not self.oled:
			return
		try:
			from luma.core.render import canvas
			with canvas(self.oled) as draw:
				for i, line in enumerate(lines):
					draw.text((0, i * OLED_LINE_HEIGHT), line, fill="white")
				# Blinking dot showing that the script is still running
				if self.heartbeat:
					draw.rectangle((OLED_WIDTH - 4, 1, OLED_WIDTH - 2, 3), fill="white")
		except Exception as e:
			print(f"OLED draw failed: {e}")

	def refresh_display(self):
		if self.battery_percent is None:
			battery = "BAT  --"
		else:
			battery = f"BAT  {self.battery_percent:d}%"
			if self.battery_low:
				battery += "  LOW"

		if self.storage_percent is None:
			storage = "SD   --"
		elif self.storage_low:
			storage = f"SD   {self.storage_percent:.0f}%  FULL"
		else:
			storage = f"SD   {self.storage_percent:.0f}%  {self.storage_free_gb:.1f}G free"

		recording = "REC  ON" if self.recording else "REC  OFF"

		self.draw([battery, storage, recording])

	def check_battery_state(self):
		try:
			if not self.gauge:
				from bq34z100 import BQ34Z100
				self.gauge = BQ34Z100(GAUGE_I2C_BUS)
			voltage = self.gauge.get_voltage_V()
			state_of_charge = self.gauge.get_state_of_charge()
		except Exception:
			self.battery_percent = None
			raise
		self.battery_percent = state_of_charge
		self.battery_low = state_of_charge < LOW_BATTERY_PERCENT * 100
		if voltage < BATTERY_VOLTAGE_TRESHOLD:
			raise BatteryException()

	def check_sd_card(self) -> bool:
		import psutil
		usage = psutil.disk_usage(RECORD_PATH)
		mb_available = usage.free / 1024 / 1024
		self.storage_percent = usage.percent
		self.storage_free_gb = usage.free / 1024 / 1024 / 1024
		self.storage_low = mb_available < LOW_STORAGE_TRESHOLD
		return not self.storage_low

	def check_recording(self):
		# Recording is started by the launch description through "ros2 bag record"
		import psutil
		recording = False
		for proc in psutil.process_iter(["cmdline"]):
			cmdline = proc.info["cmdline"] or []
			if "bag" in cmdline and "record" in cmdline and any(arg.endswith("ros2") for arg in cmdline):
				recording = True
				break
		self.recording = recording

	def terminate(self, signum, frame):
		self.terminated = True

	def check_shutdown(self):
		# Whatever the origin of the shutdown (button, ssh, ...)
		state = subprocess.run(["systemctl", "is-system-running"], capture_output=True, text=True, timeout=5)
		self.stopping = state.stdout.strip() == "stopping"

	def run_step(self, step):
		"""Run a monitoring step. A failure is printed (once per error) but never propagated."""
		try:
			step()
			self.errors.pop(step.__name__, None)
		except BatteryException:
			raise
		except Exception as e:
			if self.errors.get(step.__name__) != repr(e):
				self.errors[step.__name__] = repr(e)
				print(f"{step.__name__} failed: {e!r}", flush=True)

	def monitor(self):
		"""Battery, storage and screen loop. Return when the raspberry pi must be, or is being shut down."""
		self.run_step(self.init_oled)
		count = 0
		try:
			while not self.stopping and not self.terminated:
				if count % 40 == 0:
					self.run_step(self.check_battery_state)
				if count % 120 == 0:
					self.run_step(self.check_sd_card)
				if count % 8 == 0:
					self.run_step(self.check_recording)
				if count % 4 == 0:
					self.run_step(self.check_shutdown)
					self.heartbeat = not self.heartbeat
					self.run_step(self.refresh_display)
				time.sleep(0.25)
				count += 1
			if self.terminated:
				# Only this service may be stopping
				self.run_step(self.check_shutdown)
			message = ["Shutting down..."] if self.stopping else ["Stopped"]
		except BatteryException:
			message = ["Battery empty", "Shutting down..."]
		# The message stays on screen until power is cut
		self.heartbeat = False
		self.draw(message)

def main():
	controller = GPIOController()
	signal.signal(signal.SIGTERM, controller.terminate)
	controller.monitor()

	# Already shutting down: nothing left to do until systemd stops this script
	while controller.stopping and not controller.terminated:
		time.sleep(0.25)

	# Skip the exit handlers: they access the I2C bus and would clear the screen
	if controller.terminated:
		os._exit(0)
	print(f"Shutting down (code {BATTERY_SHUTDOWN})", flush=True)
	os._exit(BATTERY_SHUTDOWN)

if __name__ == '__main__':
	main()
