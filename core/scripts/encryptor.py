#!/usr/bin/env python3
# Created on Wed Dec 23 2026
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

"""
Encrypts the finished bag files of every record with age (https://age-encryption.org).

Independent from ROS: the whole record directory is scanned periodically, so files left
behind by a power cut or a crash are encrypted too, after the next boot.
"""

import fcntl
import logging
import os
import signal
import subprocess
import sys
import threading
from pathlib import Path

SCAN_INTERVAL = 5.0
# Delay before trying again after a failure (disk full...)
RETRY_INTERVAL = 60.0
# Created by the launch description in the records which must stay readable
NO_ENCRYPTION_MARKER = '.no_encryption'

logger = logging.getLogger('encryptor')


def is_in_use(path: Path) -> bool:
	"""Tell if any process has the file open. The kernel refuses a write lease in that case."""
	fd = os.open(path, os.O_RDONLY)
	try:
		fcntl.fcntl(fd, fcntl.F_SETLEASE, fcntl.F_WRLCK)
		fcntl.fcntl(fd, fcntl.F_SETLEASE, fcntl.F_UNLCK)
		return False
	except BlockingIOError:
		return True
	finally:
		os.close(fd)


def find_bags(record_dir: Path) -> list:
	"""List the unencrypted bag files, oldest record first"""
	bags = []
	for record in sorted(record_dir.iterdir()):
		# "latest" is a link to one of the other records
		if record.is_symlink() or not record.is_dir():
			continue
		# Only readable by root, exists when the records have their own partition
		if record.name == 'lost+found':
			continue
		if (record / NO_ENCRYPTION_MARKER).exists():
			continue
		bags.extend(sorted((record / 'bag').glob('*.mcap')))
	return bags


def sync(path: Path):
	"""Make sure a file or a directory is really written on the disk"""
	fd = os.open(path, os.O_RDONLY)
	try:
		os.fsync(fd)
	finally:
		os.close(fd)


def run_age(recipients: str, *args):
	result = subprocess.run(
		['age', '--encrypt', '--recipients-file', recipients, *args],
		stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True
	)
	if result.returncode != 0:
		raise RuntimeError(result.stderr.strip())


def encrypt(path: Path, recipients: str):
	"""Replace bag_0.mcap by bag_0.mcap.age"""
	output = path.with_name(path.name + '.age')
	tmp = path.with_name(path.name + '.age.tmp')
	# The power may be cut at any time: the final name only ever refers to a complete file,
	# and the original is deleted once the encrypted one is really on the disk
	try:
		run_age(recipients, '--output', str(tmp), str(path))
		sync(tmp)
		os.replace(tmp, output)
		sync(output.parent)
	except Exception:
		tmp.unlink(missing_ok=True)
		raise
	path.unlink()
	logger.info(f"{output} encrypted")


def scan(record_dir: Path, recipients: str) -> bool:
	"""Encrypt every finished bag file. Return False if any of them failed"""
	success = True
	for path in find_bags(record_dir):
		try:
			if path.stat().st_size > 0 and not is_in_use(path):
				encrypt(path, recipients)
		except Exception as e:
			logger.error(f"Failed to encrypt {path}: {e}")
			success = False
	return success


def main() -> int:
	handlers = [logging.StreamHandler()]
	log_dir = os.getenv('CYCLOSAFE_LOGS')
	if log_dir:
		os.makedirs(log_dir, exist_ok=True)
		handlers.append(logging.FileHandler(os.path.join(log_dir, 'cyclosafe.log')))
	logging.basicConfig(level=logging.INFO, handlers=handlers,
		format='%(asctime)s - [%(levelname)s] encryptor: %(message)s', datefmt='%Y-%m-%d %H:%M:%S')

	if os.getenv('ENCRYPTION') != '1':
		logger.info("Encryption disabled")
		return 0

	stop = threading.Event()
	for sig in (signal.SIGTERM, signal.SIGINT):
		signal.signal(sig, lambda *_: stop.set())
	# Sent if a file is opened by another process while its lease is held. Fatal by default.
	signal.signal(signal.SIGIO, signal.SIG_IGN)

	try:
		record_dir = Path(os.environ['CYCLOSAFE_RECORD'])
		recipients = os.environ['PUBLIC_KEY_PATH']
		record_dir.mkdir(parents=True, exist_ok=True)
		# Encrypt nothing, only to check that age is installed and the keys are valid
		run_age(recipients)
	except Exception as e:
		logger.error(f"Bags are NOT encrypted: {type(e).__name__}: {e}")
		return 1

	logger.info(f"Encrypting the bags of {record_dir}")
	while not stop.is_set():
		stop.wait(SCAN_INTERVAL if scan(record_dir, recipients) else RETRY_INTERVAL)

	# The recorder is stopped before this service: its last file is now finished
	logger.info("Stopping, encrypting the remaining bags")
	return 0 if scan(record_dir, recipients) else 1


if __name__ == '__main__':
	sys.exit(main())
