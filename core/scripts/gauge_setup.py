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

# Configure and calibrate the BQ34Z100-G1 battery fuel gauge, once per board. See README.md.
# The settings are stored in the flash of the gauge.

import argparse, json, os, subprocess, sys, time
from bq34z100 import BQ34Z100
from battery import GAUGE_I2C_BUS, NBR_CELLS, MIN_VOLTAGE, CHARGE_VOLTAGE

DEVICE_TYPE = 0x0100

# Keeppower P2153C, 2 cells in series
CELL_CAPACITY_MAH = 5300
CELL_NOMINAL_VOLTAGE = 3.6

# External divider of the board: R8 = 137k, R11 = 16.5k
VOLTAGE_DIVIDER = round(1000 * (137 + 16.5) / 16.5)

# The IP2369 stops the charge at about 100mA: the gauge must see the end of the charge before
TAPER_CURRENT_MA = 250

# Data flash: (subclass, offset, size)
TAPER_CURRENT = (36, 0, 2)
CC_THRESHOLD = (48, 8, 2)
DESIGN_CAPACITY = (48, 11, 2)
DESIGN_ENERGY = (48, 13, 2)
PACK_CONFIGURATION = (64, 0, 2)
SERIES_CELLS = (64, 7, 1)
CELL_TERMINATE_VOLTAGE = (80, 53, 2)
QMAX = (82, 0, 2)
UPDATE_STATUS = (82, 4, 1)
CC_GAIN = (104, 0, 4)
CC_DELTA = (104, 4, 4)
DIVIDER = (104, 14, 2)

VOLTSEL = 0x0800

# Blocks saved by the backup: subclass -> number of blocks
BACKUP_BLOCKS = {36: 1, 48: 1, 64: 1, 80: 3, 81: 1, 82: 1, 88: 1, 89: 1, 104: 1}

# Above this voltage, the battery is not empty enough to start the learning cycle
LEARN_MAX_VOLTAGE = NBR_CELLS * 3.4

UPDATE_STATUS_TEXT = {
	0x00: "learning not started",
	0x02: "learned, but Impedance Track is disabled",
	0x04: "learning started, nothing learned yet",
	0x05: "capacity learned, resistance not learned yet",
	0x06: "learning complete",
}

def decode_float(data) -> float:
	"""Decode the 4-byte float format of the TI gauges."""
	mantissa = ((data[1] | 0x80) << 16 | data[2] << 8 | data[3]) / (1 << 24)
	value = mantissa * 2.0 ** (data[0] - 128)
	return -value if data[1] & 0x80 else value

def encode_float(value) -> bytes:
	"""Encode a positive number to the 4-byte float format of the TI gauges."""
	exponent = 128
	while value >= 1:
		value /= 2
		exponent += 1
	while value < 0.5:
		value *= 2
		exponent -= 1
	mantissa = min(round(value * (1 << 24)), (1 << 24) - 1)
	return bytes([exponent, (mantissa >> 16) & 0x7F, (mantissa >> 8) & 0xFF, mantissa & 0xFF])

def read_int(gauge, field) -> int:
	return int.from_bytes(gauge.read_flash(*field), "big")

def write_int(gauge, field, value):
	subclass, offset, size = field
	gauge.write_flash(subclass, offset, value.to_bytes(size, "big"))

def check_battery_service_stopped():
	# battery.py shuts the raspberry pi down when the voltage is wrong
	if subprocess.run(["systemctl", "is-active", "--quiet", "cyclosafe-battery.service"]).returncode == 0:
		sys.exit("cyclosafe-battery.service must be stopped first: sudo systemctl stop cyclosafe-battery.service")

def average(read, count = 10) -> float:
	values = []
	for _ in range(count):
		values.append(read())
		time.sleep(1)
	return sum(values) / count

def save_backup(gauge, path = None):
	if not path:
		directory = os.getenv("CYCLOSAFE_RECORD") or os.path.expanduser("~")
		path = os.path.join(directory, time.strftime("gauge_backup_%Y%m%d-%H%M%S.json"))
	blocks = {
		f"{subclass}/{block}": gauge.read_flash_block(subclass, block).hex()
		for subclass, count in BACKUP_BLOCKS.items() for block in range(count)
	}
	with open(path, "x") as file:
		json.dump(blocks, file, indent=1)
	print(f"Settings of the gauge saved to {path}")

def cmd_status(gauge, args):
	update_status = read_int(gauge, UPDATE_STATUS)
	external = bool(read_int(gauge, PACK_CONFIGURATION) & VOLTSEL)
	print(f"Voltage            : {gauge.get_voltage_V():.3f} V")
	print(f"Current            : {gauge.get_current_mA()} mA")
	print(f"Temperature        : {gauge.get_temperature_C():.1f} °C")
	print(f"State of charge    : {gauge.get_state_of_charge()} % (max error {gauge.get_max_error()} %)")
	print(f"Capacity           : {gauge.get_remaining_capacity_mAh()} / {gauge.get_full_charge_capacity_mAh()} mAh")
	print(f"Control status     : 0x{gauge.read_control(gauge.CONTROL_STATUS):04X}")
	print(f"Flags              : 0x{gauge.get_flags():04X}")
	print(f"Chemistry ID       : 0x{gauge.read_control(gauge.CONTROL_CHEM_ID):04X}")
	print(f"Cells in series    : {read_int(gauge, SERIES_CELLS)}")
	print(f"Divider            : {read_int(gauge, DIVIDER)} ({'external' if external else 'internal'})")
	print(f"Design capacity    : {read_int(gauge, DESIGN_CAPACITY)} mAh")
	print(f"Qmax               : {read_int(gauge, QMAX)} mAh")
	print(f"Terminate voltage  : {read_int(gauge, CELL_TERMINATE_VOLTAGE)} mV per cell")
	print(f"Taper current      : {read_int(gauge, TAPER_CURRENT)} mA")
	print(f"Sense resistor     : {4.768 / decode_float(gauge.read_flash(*CC_GAIN)):.3f} mOhm")
	print(f"Learning           : 0x{update_status:02X}, {UPDATE_STATUS_TEXT.get(update_status, 'unknown')}")

def cmd_backup(gauge, args):
	save_backup(gauge, args.file)

def cmd_restore(gauge, args):
	check_battery_service_stopped()
	with open(args.file) as file:
		blocks = {key: bytes.fromhex(data) for key, data in json.load(file).items()}
	if any(len(data) != 32 for data in blocks.values()):
		sys.exit("Invalid backup")
	save_backup(gauge)
	for key, data in blocks.items():
		subclass, block = map(int, key.split("/"))
		gauge.write_flash_block(subclass, block, data)
	gauge.reset()
	print("Settings restored")

def cmd_configure(gauge, args):
	check_battery_service_stopped()
	if not 500 <= args.capacity <= 9000:
		sys.exit("Unexpected capacity: give the one of a cell, in mAh")
	save_backup(gauge)

	# First the voltage: the gauge does not write its flash when it measures a low voltage
	pack_configuration = read_int(gauge, PACK_CONFIGURATION)
	if not pack_configuration & VOLTSEL:
		write_int(gauge, DIVIDER, VOLTAGE_DIVIDER)
		write_int(gauge, PACK_CONFIGURATION, pack_configuration | VOLTSEL)
	else:
		print("External divider already selected, its calibration is kept")
	write_int(gauge, SERIES_CELLS, NBR_CELLS)
	gauge.reset()
	gauge.unseal()

	write_int(gauge, DESIGN_CAPACITY, args.capacity)
	# Energy of one cell: the one of the pack exceeds the maximum. Not used by the default load mode.
	write_int(gauge, DESIGN_ENERGY, round(args.capacity * CELL_NOMINAL_VOLTAGE))
	write_int(gauge, CC_THRESHOLD, round(args.capacity * 0.9))
	write_int(gauge, TAPER_CURRENT, TAPER_CURRENT_MA)
	write_int(gauge, CELL_TERMINATE_VOLTAGE, round(MIN_VOLTAGE * 1000))
	if read_int(gauge, UPDATE_STATUS) & 0x03:
		print("Capacity already learned, it is kept")
	else:
		write_int(gauge, QMAX, args.capacity)
	gauge.reset()
	gauge.unseal()
	print("Gauge configured\n")
	cmd_status(gauge, args)

def cmd_calibrate_voltage(gauge, args):
	check_battery_service_stopped()
	if not NBR_CELLS * 2.5 <= args.measured <= NBR_CELLS * CHARGE_VOLTAGE + 0.1:
		sys.exit("Unexpected voltage: give the one of the whole pack, in volts")
	if not read_int(gauge, PACK_CONFIGURATION) & VOLTSEL:
		sys.exit("Run the configure command first")
	voltage = average(gauge.get_voltage_V)
	ratio = args.measured / voltage if voltage else 0
	print(f"Gauge: {voltage:.3f} V, multimeter: {args.measured:.3f} V")
	if not 0.9 <= ratio <= 1.1:
		sys.exit("More than 10% of difference: check the measurement and the configuration. Nothing written")
	save_backup(gauge)
	write_int(gauge, DIVIDER, round(read_int(gauge, DIVIDER) * ratio))
	gauge.reset()
	print(f"Voltage after calibration: {average(gauge.get_voltage_V):.3f} V")

def cmd_calibrate_current(gauge, args):
	check_battery_service_stopped()
	current = average(gauge.get_current_mA)
	print(f"Gauge: {current:.0f} mA, ammeter: {args.measured:.0f} mA")
	if abs(args.measured) < 300:
		sys.exit("At least 300 mA are needed. Nothing written")
	ratio = args.measured / current if current else 0
	if not 0.8 <= ratio <= 1.25:
		sys.exit("Too much difference: check the measurement and its sign (negative when discharging). Nothing written")
	values = [(field, decode_float(gauge.read_flash(*field)) * ratio) for field in (CC_GAIN, CC_DELTA)]
	# Limits given by the technical reference
	if not (0.1 <= values[0][1] <= 40 and 2.98e4 <= values[1][1] <= 1.19e6):
		sys.exit("Unexpected calibration in the gauge. Nothing written")
	save_backup(gauge)
	for (subclass, offset, _), value in values:
		gauge.write_flash(subclass, offset, encode_float(value))
	gauge.reset()
	print(f"Current after calibration: {average(gauge.get_current_mA):.0f} mA")

def cmd_learn(gauge, args):
	if gauge.read_control(gauge.CONTROL_STATUS) & gauge.STATUS_QEN:
		sys.exit("Learning already started, see the status command")
	if not read_int(gauge, PACK_CONFIGURATION) & VOLTSEL or read_int(gauge, SERIES_CELLS) != NBR_CELLS:
		sys.exit("Run the configure command first")
	voltage = gauge.get_voltage_V()
	if voltage > LEARN_MAX_VOLTAGE and not args.now:
		sys.exit(f"The battery must be empty (below {LEARN_MAX_VOLTAGE:.1f} V, now {voltage:.3f} V)")
	gauge.send_control(gauge.CONTROL_IT_ENABLE)
	time.sleep(1)
	if not gauge.read_control(gauge.CONTROL_STATUS) & gauge.STATUS_QEN:
		sys.exit("The gauge did not start the learning")
	if args.now:
		print("Gauge enabled. The percentage is approximate until a full learning cycle is done")
		return
	print("Learning started: plug the charger now, until the battery is full")

def main():
	parser = argparse.ArgumentParser(description="Configure and calibrate the BQ34Z100-G1 battery gauge")
	commands = parser.add_subparsers(dest="command", required=True)

	commands.add_parser("status", help="print the settings and the progress of the learning").set_defaults(run=cmd_status)
	command = commands.add_parser("backup", help="save the settings of the gauge to a file")
	command.add_argument("file", nargs="?")
	command.set_defaults(run=cmd_backup)
	command = commands.add_parser("restore", help="write the settings of a backup of the same board")
	command.add_argument("file")
	command.set_defaults(run=cmd_restore)
	command = commands.add_parser("configure", help="write the settings of the battery and of the board")
	command.add_argument("--capacity", type=int, default=CELL_CAPACITY_MAH, metavar="MAH", help="capacity of a cell (default: %(default)s)")
	command.set_defaults(run=cmd_configure)
	command = commands.add_parser("calibrate-voltage", help="correct the voltage")
	command.add_argument("measured", type=float, help="voltage of the pack measured with a multimeter, in V")
	command.set_defaults(run=cmd_calibrate_voltage)
	command = commands.add_parser("calibrate-current", help="correct the current (optional)")
	command.add_argument("measured", type=float, help="current measured with an ammeter in mA, negative when discharging")
	command.set_defaults(run=cmd_calibrate_current)
	command = commands.add_parser("learn", help="start the learning cycle, with an empty battery")
	command.add_argument("--now", action="store_true", help="enable the gauge whatever the charge, without a proper learning cycle")
	command.set_defaults(run=cmd_learn)
	args = parser.parse_args()

	gauge = BQ34Z100(GAUGE_I2C_BUS)
	try:
		device_type = gauge.read_control(gauge.CONTROL_DEVICE_TYPE)
		if device_type != DEVICE_TYPE:
			sys.exit(f"Unexpected device type: 0x{device_type:04X}")
		gauge.unseal()
		args.run(gauge, args)
	except OSError as e:
		sys.exit(f"Failed: {e}")

if __name__ == "__main__":
	main()
