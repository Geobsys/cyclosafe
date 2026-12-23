#!/bin/bash
# Created on Thu Dec 24 2026
# Updated on Thu Dec 24 2026
#
# This file is part of Cyclosafe
# Copyright (c) 2026 GEOBSYS
#
# This software is governed by the CeCILL license under French law and
# abiding by the rules of distribution of free software. You can use,
# modify and/or redistribute the software under the terms of the CeCILL
# license as circulated by CEA, CNRS and INRIA at:
# https://cecill.info/licences/Licence_CeCILL-B_V1-en.html

# Usage: sudo ./readonly.sh enable   the system partition becomes read-only at the next boot
#        sudo ./readonly.sh disable  the system partition becomes writable at the next boot
#        ./readonly.sh status
#
# "boot" is used by cyclosafe-readonly.service at each boot, on an SD card made from an image.
#
# Based on overlayroot: the changes made to the system are kept in memory and lost at shutdown.
# Do not use the overlay option of raspi-config: it would also keep the records in memory.

# recurse=0: only the system partition, the one of the records stays writable
ENABLED='overlayroot="tmpfs:recurse=0"'
DISABLED='overlayroot="disabled"'
CONF="/etc/overlayroot.local.conf"
ROOT_RO="/media/root-ro"
BOOT_DIR="/boot/firmware"
INITRAMFS_SCRIPT="/usr/share/initramfs-tools/scripts/init-bottom/overlayroot"
DATA_PENDING="/var/lib/cyclosafe/data-partition.pending"
DATA_LABEL="cyclosafe-data"

fail() {
	echo "[ERROR] $1" >&2
	exit 1
}

is_active() {
	[ "$(findmnt -no FSTYPE /)" = "overlay" ]
}

# Replace a file. The power may be cut at any time: it is either the old or the new one.
# $1: path, content on stdin
replace_file() {
	cat > "$1.new" && sync "$1.new" && mv "$1.new" "$1" && sync
}

# $1: line to write in the configuration of overlayroot, read by the initramfs
set_config() {
	if ! is_active; then
		replace_file "$CONF" <<< "$1" || fail "Failed to write $CONF"
		return
	fi
	mount -o remount,rw "$ROOT_RO" || fail "Failed to make $ROOT_RO writable"
	replace_file "$ROOT_RO$CONF" <<< "$1"
	local result=$?
	mount -o remount,ro "$ROOT_RO" || echo "[WARNING] $ROOT_RO stays writable until the reboot"
	[ "$result" = "0" ] || fail "Failed to write $ROOT_RO$CONF"
}

# Everything which must survive a reboot has to be on the partition of the records, or already
# written on the system partition
prepare() {
	local journal
	[ -f "$INITRAMFS_SCRIPT" ] || fail "overlayroot is not installed"
	[ -n "$CYCLOSAFE_RECORD" ] || fail "CYCLOSAFE_RECORD is not defined"
	# Without its own partition, the records would be lost at each shutdown
	if [ -f "$DATA_PENDING" ] || ! grep -q "^LABEL=$DATA_LABEL $CYCLOSAFE_RECORD " /etc/fstab || ! mountpoint -q "$CYCLOSAFE_RECORD"; then
		fail "The records do not have their own partition, the system stays writable"
	fi
	[[ "$CYCLOSAFE_LOGS/" == "$CYCLOSAFE_RECORD"/* ]] || fail "CYCLOSAFE_LOGS must be in $CYCLOSAFE_RECORD"
	# Otherwise, they would be different at each boot
	[ -s /etc/machine-id ] && ! mountpoint -q /etc/machine-id || fail "The machine-id is not saved yet"
	[ -f /etc/ssh/ssh_host_ed25519_key ] || fail "The SSH keys are not created yet"

	# Keep the system logs
	journal="$CYCLOSAFE_RECORD/.system/journal"
	mkdir -p "$CYCLOSAFE_RECORD/.system" /var/log/journal || fail "Failed to create the folder of the logs"
	install -d -m 2755 -g systemd-journal "$journal" || fail "Failed to create $journal"
	if ! grep -q "^$journal " /etc/fstab; then
		{
			cat /etc/fstab
			# The last line may not end with a newline
			[ -z "$(tail -c 1 /etc/fstab)" ] || echo
			echo "$journal /var/log/journal none bind,nofail,x-systemd.requires-mounts-for=$CYCLOSAFE_RECORD 0 0"
		} | replace_file /etc/fstab || fail "Failed to update /etc/fstab"
	fi
}

enable() {
	# Already prepared if it is active
	is_active || prepare
	set_config "$ENABLED"
	echo "The system will be read-only from the next boot"
}

boot() {
	if is_active; then
		mount -o remount,ro "$BOOT_DIR" || echo "[WARNING] $BOOT_DIR stays writable"
		# They would fill the memory
		systemctl stop apt-daily.timer apt-daily-upgrade.timer
		echo "The system is read-only"
	elif ! [ -f "$CONF" ]; then
		enable
	elif grep -qxF "$ENABLED" "$CONF"; then
		echo "[WARNING] The system should be read-only but is writable, see /run/initramfs/overlayroot.log" >&2
	else
		echo "The system is writable. To protect it again: readonly.sh enable"
	fi
}

status() {
	local conf="$CONF"
	if is_active; then
		conf="$ROOT_RO$CONF"
		echo "Now: read-only"
	else
		echo "Now: writable"
	fi
	if grep -qsxF "$ENABLED" "$conf"; then
		echo "Next boot: read-only"
	else
		echo "Next boot: writable"
	fi
}

if [ "$1" = "status" ]; then
	status
	exit 0
fi
case "$1" in
	enable|disable|boot) ;;
	*) echo "Usage: $0 enable|disable|status" >&2; exit 1 ;;
esac
[ "$EUID" -eq 0 ] || fail "This script must be run as root. Use sudo"

# Already defined when run by systemd
if [ -z "$CYCLOSAFE_RECORD" ]; then
	source "$(dirname "${BASH_SOURCE[0]}")/../setup/.env" || fail "setup/.env not found"
fi

case "$1" in
	enable) enable ;;
	disable)
		set_config "$DISABLED"
		echo "The system will be writable from the next boot"
		;;
	boot) boot ;;
esac
