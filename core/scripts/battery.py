#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# Crerated on Tue Aug 05 2025
# Updated on Sat Dec 26 2026
#
# This file is part of Cyclosafe
# Copyright (c) 2025 Nicolas Pirard @Anvently
#
# This software is governed by the CeCILL license under French law and
# abiding by the rules of distribution of free software. You can use,
# modify and/or redistribute the software under the terms of the CeCILL
# license as circulated by CEA, CNRS and INRIA at:
# https://cecill.info/licences/Licence_CeCILL-B_V1-en.html

# Battery monitoring: stops with BATTERY_SHUTDOWN when the battery is empty, then battery.sh shuts down.
# The gauge is optional: a failure is only printed. The screen is handled by display.py.

import json, os, sys, time

# Battery gauge, on GPIO0 and GPIO1. See dtoverlay=i2c6 in setup/config.txt
GAUGE_I2C_BUS = 6

# Read by display.py
BATTERY_STATE_FILE = "/run/cyclosafe-battery"

# In seconds
CHECK_PERIOD = 10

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

def write_state(percent, empty = False):
	state = {
		"percent": percent,
		"low": percent is not None and percent < LOW_BATTERY_PERCENT * 100,
		"empty": empty,
		# The clock may jump when the GPS gives the time, not this one
		"time": time.monotonic(),
	}
	try:
		with open(BATTERY_STATE_FILE + ".new", "w") as file:
			json.dump(state, file)
		os.replace(BATTERY_STATE_FILE + ".new", BATTERY_STATE_FILE)
	except OSError as e:
		print(f"Failed to write the battery state: {e!r}", flush=True)

def main():
	gauge = None
	error = None
	while True:
		try:
			if not gauge:
				from bq34z100 import BQ34Z100
				gauge = BQ34Z100(GAUGE_I2C_BUS)
			voltage = gauge.get_voltage_V()
			percent = gauge.get_state_of_charge()
			error = None
		except Exception as e:
			if repr(e) != error:
				error = repr(e)
				print(f"Failed to read the gauge: {error}", flush=True)
			write_state(None)
		else:
			empty = voltage < BATTERY_VOLTAGE_TRESHOLD
			write_state(percent, empty)
			if empty:
				print(f"Battery empty: {voltage:.2f} V (code {BATTERY_SHUTDOWN})", flush=True)
				sys.exit(BATTERY_SHUTDOWN)
		time.sleep(CHECK_PERIOD)

if __name__ == '__main__':
	main()
