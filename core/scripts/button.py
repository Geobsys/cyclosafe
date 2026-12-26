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

# Button of the device: a press of 1s shuts down, 3 short presses turn the Wi-Fi on or off.
# The kernel sends its presses as key events (gpio-shutdown overlay, see setup/config.txt).
# If this script does not work, systemd-logind shuts down after a press of 5s.

import os, select, subprocess, sys, time
import evdev
from evdev import ecodes

# From the name of the node in the gpio-shutdown overlay
DEVICE_NAME = "shutdown_button"

# In seconds
SHUTDOWN_PRESS = 1
WIFI_PRESS_COUNT = 3
WIFI_PRESS_WINDOW = 3

WIFI_SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "wifi.sh")

class Button():
	"""Turn the presses into actions. The times come from a clock which never jumps."""
	def __init__(self):
		self.pressed_at = None
		self.presses = []

	def press(self, now):
		self.pressed_at = now

	def release(self, now):
		"""Return "wifi" at the end of the last short press."""
		if self.pressed_at is None:
			return None
		start, self.pressed_at = self.pressed_at, None
		self.presses = [t for t in self.presses if now - t <= WIFI_PRESS_WINDOW] + [start]
		if len(self.presses) < WIFI_PRESS_COUNT:
			return None
		self.presses = []
		return "wifi"

	def time_left(self, now):
		"""Time before the current press becomes a long one, None if the button is released."""
		if self.pressed_at is None:
			return None
		return max(0, self.pressed_at + SHUTDOWN_PRESS - now)

	def long_press(self):
		"""The rest of this press is ignored."""
		self.pressed_at = None
		self.presses = []

def find_device():
	for path in evdev.list_devices():
		device = evdev.InputDevice(path)
		if DEVICE_NAME in device.name:
			return device
		device.close()
	return None

def run(*command):
	try:
		result = subprocess.run(command, timeout=20)
		if result.returncode != 0:
			print(f"{command} failed: {result.returncode}", flush=True)
	except (OSError, subprocess.TimeoutExpired) as e:
		print(f"{command} failed: {e!r}", flush=True)

def main():
	device = find_device()
	if not device:
		# Restarted by systemd
		sys.exit("Button not found, check dtoverlay=gpio-shutdown in config.txt")
	print(f"Button: {device.name}", flush=True)

	button = Button()
	while True:
		readable, _, _ = select.select([device], [], [], button.time_left(time.monotonic()))
		now = time.monotonic()
		if not readable:
			print("Long press: shutting down", flush=True)
			button.long_press()
			run("systemctl", "poweroff")
			continue
		for event in device.read():
			if event.type != ecodes.EV_KEY or event.code != ecodes.KEY_POWER:
				continue
			if event.value == 1:
				button.press(now)
			elif event.value == 0 and button.release(now) == "wifi":
				print("Short presses: switching the Wi-Fi", flush=True)
				run("bash", WIFI_SCRIPT, "toggle")

if __name__ == "__main__":
	main()
