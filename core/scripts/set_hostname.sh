#!/bin/bash
# Created on Wed Dec 23 2026
# Updated on Wed Dec 23 2026
#
# This file is part of Cyclosafe
# Copyright (c) 2026 GEOBSYS
#
# This software is governed by the CeCILL license under French law and
# abiding by the rules of distribution of free software. You can use,
# modify and/or redistribute the software under the terms of the CeCILL
# license as circulated by CEA, CNRS and INRIA at:
# https://cecill.info/licences/Licence_CeCILL-B_V1-en.html

# Run as root by cyclosafe-hostname.service at each boot, on an SD card made from an image.
# Gives its own name to each device, from the serial number of the board: cyclosafe-cd3f2a

SERIAL_FILE="${SERIAL_FILE:-/proc/device-tree/serial-number}"
ETC="${ETC:-/etc}"
KERNEL_HOSTNAME="${KERNEL_HOSTNAME:-/proc/sys/kernel/hostname}"

current=$(cat "$ETC/hostname")
# Keep a name chosen by the user
if [ "$current" != "raspberrypi" ] && ! [[ "$current" =~ ^cyclosafe-[0-9a-f]{6}$ ]]; then
	exit 0
fi

serial=$(tr -d '\0\n' < "$SERIAL_FILE" | tr 'A-F' 'a-f')
if ! [[ "$serial" =~ [0-9a-f]{6}$ ]]; then
	echo "[ERROR] No serial number, the name stays $current" >&2
	exit 1
fi
name="cyclosafe-${serial: -6}"
[ "$name" = "$current" ] && exit 0

# /etc/hosts first: if the power is cut in between, everything is done again at the next boot
sed "s/^127\.0\.1\.1[[:space:]].*/127.0.1.1\t$name/" "$ETC/hosts" > "$ETC/hosts.new" || exit 1
grep -q "^127\.0\.1\.1" "$ETC/hosts.new" || printf '127.0.1.1\t%s\n' "$name" >> "$ETC/hosts.new"
echo "$name" > "$ETC/hostname.new" || exit 1
sync
mv "$ETC/hosts.new" "$ETC/hosts" && mv "$ETC/hostname.new" "$ETC/hostname" || exit 1
sync
echo "$name" > "$KERNEL_HOSTNAME"
echo "This device is now named $name"
