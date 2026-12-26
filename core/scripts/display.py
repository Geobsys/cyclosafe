#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# Created on Sat Dec 26 2026
# Updated on Sat Dec 26 2026
#
# This file is part of Cyclosafe
# Copyright (c) 2026 GEOBSYS
#
# This software is governed by the CeCILL license under French law and
# abiding by the rules of distribution of free software. You can use,
# modify and/or redistribute the software under the terms of the CeCILL
# license as circulated by CEA, CNRS and INRIA at:
# https://cecill.info/licences/Licence_CeCILL-B_V1-en.html

# The only script writing on the screen. The others give their state in a file of /run.
# A failure of any part is only printed.

import json, os, signal, subprocess, time
from battery import BATTERY_STATE_FILE, env_number

# On GPIO0 and GPIO1. See dtoverlay=i2c6 in setup/config.txt
OLED_I2C_BUS = 6
OLED_I2C_ADDRESS = 0x3C
OLED_WIDTH = 128
OLED_HEIGHT = 32
OLED_LINE_HEIGHT = 11

# Written by wifi.sh
WIFI_STATE_FILE = "/run/cyclosafe-wifi"

# In seconds. An older state means that battery.py does not work anymore
BATTERY_STATE_MAX_AGE = 30

LOW_STORAGE_TRESHOLD = env_number("LOW_STORAGE_TRESHOLD", 512)

# The records may be on their own partition
RECORD_PATH = os.getenv("CYCLOSAFE_RECORD") or "/"

class Display():
	def __init__(self):
		self.battery_percent = None
		self.battery_low = False
		self.battery_empty = False
		self.storage_percent = None
		self.storage_free_gb = None
		self.storage_low = False
		self.recording = False
		self.wifi_lines = None
		self.heartbeat = False

		self.oled = None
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

		# Alternate with the state of the device
		if self.wifi_lines and time.monotonic() % 12 < 8:
			self.draw(self.wifi_lines)
			return
		self.draw([battery, storage, recording])

	def check_battery(self):
		"""Read the state written by battery.py."""
		self.battery_percent = None
		with open(BATTERY_STATE_FILE) as file:
			state = json.load(file)
		self.battery_empty = state["empty"]
		if time.monotonic() - state["time"] <= BATTERY_STATE_MAX_AGE:
			self.battery_percent = state["percent"]
			self.battery_low = state["low"]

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

	def check_wifi(self):
		"""Read the state written by wifi.sh."""
		self.wifi_lines = None
		try:
			with open(WIFI_STATE_FILE) as file:
				mode, ssid, password, address = (file.read().split("\n") + [""] * 4)[:4]
		except FileNotFoundError:
			return
		if mode == "ap":
			self.wifi_lines = [ssid, f"PASS {password}", address]
		elif mode == "sta":
			self.wifi_lines = ["WIFI connected", ssid, address]
		elif mode == "connecting":
			self.wifi_lines = ["WIFI connecting...", ssid]
		elif mode == "error":
			self.wifi_lines = ["WIFI error"]
		else:
			self.wifi_lines = ["WIFI starting..."]

	def terminate(self, signum, frame):
		self.terminated = True

	def check_shutdown(self):
		# Whatever the origin of the shutdown (button, ssh, ...)
		state = subprocess.run(["systemctl", "is-system-running"], capture_output=True, text=True, timeout=5)
		self.stopping = state.stdout.strip() == "stopping"

	def run_step(self, step):
		"""Run a step. A failure is printed (once per error) but never propagated."""
		try:
			step()
			self.errors.pop(step.__name__, None)
		except Exception as e:
			if self.errors.get(step.__name__) != repr(e):
				self.errors[step.__name__] = repr(e)
				print(f"{step.__name__} failed: {e!r}", flush=True)

	def run(self):
		self.run_step(self.init_oled)
		count = 0
		while not self.stopping and not self.terminated:
			if count % 30 == 0:
				self.run_step(self.check_sd_card)
				# Not connected or not ready yet
				if not self.oled:
					self.run_step(self.init_oled)
			if count % 2 == 0:
				self.run_step(self.check_recording)
			self.run_step(self.check_shutdown)
			self.run_step(self.check_battery)
			self.run_step(self.check_wifi)
			self.heartbeat = not self.heartbeat
			self.run_step(self.refresh_display)
			time.sleep(1)
			count += 1
		if self.terminated:
			# Only this service may be stopping
			self.run_step(self.check_shutdown)
		message = ["Shutting down..."] if self.stopping else ["Stopped"]
		if self.stopping and self.battery_empty:
			message.insert(0, "Battery empty")
		# The message stays on screen until power is cut
		self.heartbeat = False
		self.draw(message)

def main():
	display = Display()
	signal.signal(signal.SIGTERM, display.terminate)
	display.run()

	# Already shutting down: nothing left to do until systemd stops this script
	while not display.terminated:
		time.sleep(0.25)
	# Skip the exit handlers: they would clear the screen
	os._exit(0)

if __name__ == "__main__":
	main()
