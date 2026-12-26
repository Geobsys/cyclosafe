#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# Created on Mon Oct 26 2026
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

# Minimal driver for the TI BQ34Z100-G1 battery fuel gauge (I2C).
# Datasheet : https://www.ti.com/lit/ds/symlink/bq34z100-g1.pdf
# Technical reference : https://www.ti.com/lit/ug/sluubw5a/sluubw5a.pdf

import time
import smbus

class BQ34Z100:

	BQ34Z100_I2C_ADDRESS = (0x55)

	# Standard data commands (16-bit little-endian words, except SOC and MaxError which are 1 byte)
	_CMD_CONTROL = (0x00)
	_CMD_STATE_OF_CHARGE = (0x02)
	_CMD_MAX_ERROR = (0x03)
	_CMD_REMAINING_CAPACITY = (0x04)
	_CMD_FULL_CHARGE_CAPACITY = (0x06)
	_CMD_VOLTAGE = (0x08)
	_CMD_AVERAGE_CURRENT = (0x0A)
	_CMD_TEMPERATURE = (0x0C)
	_CMD_FLAGS = (0x0E)
	_CMD_CURRENT = (0x10)
	_CMD_FLAGS_B = (0x12)

	# Data flash access
	_CMD_DATA_FLASH_CLASS = (0x3E)
	_CMD_DATA_FLASH_BLOCK = (0x3F)
	_CMD_BLOCK_DATA = (0x40)
	_CMD_BLOCK_DATA_CHECKSUM = (0x60)
	_CMD_BLOCK_DATA_CONTROL = (0x61)
	_BLOCK_SIZE = 32

	# Control() subcommands
	CONTROL_STATUS = (0x0000)
	CONTROL_DEVICE_TYPE = (0x0001)
	CONTROL_CHEM_ID = (0x0008)
	CONTROL_IT_ENABLE = (0x0021)
	CONTROL_RESET = (0x0041)
	# Default unseal key
	_UNSEAL_KEYS = (0x0414, 0x3672)

	STATUS_SEALED = (0x2000)
	STATUS_QEN = (0x0001)

	def __init__(self, bus, addr = BQ34Z100_I2C_ADDRESS):
		self.i2cbus = smbus.SMBus(bus)
		self.i2c_addr = addr

	def _read_byte(self, cmd) -> int:
		return self.i2cbus.read_byte_data(self.i2c_addr, cmd)

	def _read_word(self, cmd) -> int:
		return self.i2cbus.read_word_data(self.i2c_addr, cmd)

	def _read_signed_word(self, cmd) -> int:
		value = self._read_word(cmd)
		if value & 0x8000:
			return value - 0x10000
		return value

	def get_state_of_charge(self) -> int:
		"""State of charge estimated by the gauge, in % (0-100)."""
		return self._read_byte(self._CMD_STATE_OF_CHARGE)

	def get_battery_state(self) -> float:
		return float(self.get_state_of_charge())

	def get_voltage_V(self) -> float:
		"""Pack voltage (requires the gauge's Voltage Divider to be calibrated)."""
		return self._read_word(self._CMD_VOLTAGE) * 0.001

	def get_current_mA(self) -> int:
		"""Instantaneous current, negative when discharging."""
		return self._read_signed_word(self._CMD_CURRENT)

	def get_average_current_mA(self) -> int:
		return self._read_signed_word(self._CMD_AVERAGE_CURRENT)

	def get_power_mW(self) -> float:
		return self.get_voltage_V() * self.get_current_mA()

	def get_remaining_capacity_mAh(self) -> int:
		return self._read_word(self._CMD_REMAINING_CAPACITY)

	def get_full_charge_capacity_mAh(self) -> int:
		return self._read_word(self._CMD_FULL_CHARGE_CAPACITY)

	def get_temperature_C(self) -> float:
		# Temperature() is expressed in 0.1 K
		return self._read_word(self._CMD_TEMPERATURE) * 0.1 - 273.15

	def get_flags(self) -> int:
		return self._read_word(self._CMD_FLAGS)

	def get_max_error(self) -> int:
		"""Expected error of the state of charge, in %."""
		return self._read_byte(self._CMD_MAX_ERROR)

	def send_control(self, subcommand):
		self.i2cbus.write_word_data(self.i2c_addr, self._CMD_CONTROL, subcommand)
		time.sleep(0.02)

	def read_control(self, subcommand) -> int:
		self.send_control(subcommand)
		return self._read_word(self._CMD_CONTROL)

	def is_sealed(self) -> bool:
		return bool(self.read_control(self.CONTROL_STATUS) & self.STATUS_SEALED)

	def unseal(self):
		for _ in range(3):
			if not self.is_sealed():
				return
			for key in self._UNSEAL_KEYS:
				self.send_control(key)
			time.sleep(0.1)
		if self.is_sealed():
			raise IOError("the gauge is sealed, and not with the default key")

	def reset(self):
		self.send_control(self.CONTROL_RESET)
		# Let the gauge restart and measure again
		time.sleep(5)

	def _select_flash_block(self, subclass, block):
		self.i2cbus.write_byte_data(self.i2c_addr, self._CMD_BLOCK_DATA_CONTROL, 0)
		self.i2cbus.write_byte_data(self.i2c_addr, self._CMD_DATA_FLASH_CLASS, subclass)
		self.i2cbus.write_byte_data(self.i2c_addr, self._CMD_DATA_FLASH_BLOCK, block)
		time.sleep(0.02)

	def read_flash_block(self, subclass, block) -> bytes:
		"""Read 32 bytes of data flash. The gauge must be unsealed."""
		for _ in range(5):
			self._select_flash_block(subclass, block)
			data = bytes(self.i2cbus.read_i2c_block_data(self.i2c_addr, self._CMD_BLOCK_DATA, self._BLOCK_SIZE))
			if self._read_byte(self._CMD_BLOCK_DATA_CHECKSUM) == 255 - sum(data) % 256:
				return data
		raise IOError(f"invalid checksum when reading the data flash ({subclass}, {block})")

	def write_flash_block(self, subclass, block, data):
		"""Write the bytes which differ in a block of data flash, then read it again to check it."""
		current = self.read_flash_block(subclass, block)
		if current == bytes(data):
			return
		for i, (old, new) in enumerate(zip(current, data)):
			if old != new:
				self.i2cbus.write_byte_data(self.i2c_addr, self._CMD_BLOCK_DATA + i, new)
		# The gauge only writes its flash if the checksum matches
		self.i2cbus.write_byte_data(self.i2c_addr, self._CMD_BLOCK_DATA_CHECKSUM, 255 - sum(data) % 256)
		time.sleep(0.3)
		if self.read_flash_block(subclass, block) != bytes(data):
			raise IOError(f"the data flash was not written ({subclass}, {block})")

	def read_flash(self, subclass, offset, size) -> bytes:
		block, start = divmod(offset, self._BLOCK_SIZE)
		return self.read_flash_block(subclass, block)[start:start + size]

	def write_flash(self, subclass, offset, value):
		block, start = divmod(offset, self._BLOCK_SIZE)
		if start + len(value) > self._BLOCK_SIZE:
			raise ValueError("value across two blocks")
		data = bytearray(self.read_flash_block(subclass, block))
		data[start:start + len(value)] = value
		self.write_flash_block(subclass, block, data)

	def scan(self):
		try:
			self.i2cbus.read_byte_data(self.i2c_addr, self._CMD_STATE_OF_CHARGE)
			return True
		except:
			return False
