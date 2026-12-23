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

# Run as root by cyclosafe-data-partition.service, on an SD card made from an image.
# Grow the system partition up to a fixed size, then create a partition for the records with the
# rest of the SD card. The power may be cut at any time: every step can be done again.

ROOT_SIZE_MB="${ROOT_SIZE_MB:-12288}"
# Below this size, the whole SD card is given to the system partition
MIN_DATA_SIZE_MB="${MIN_DATA_SIZE_MB:-2048}"
LABEL="cyclosafe-data"
DATA_PART_NUM=3
# 8MB, as the other partitions
ALIGN=16384
SECTORS_PER_MB=2048

FSTAB="${FSTAB:-/etc/fstab}"
# Exists from before the creation of the partition until it is ready to be used
STATE_DIR="${STATE_DIR:-/var/lib/cyclosafe}"
PENDING="$STATE_DIR/data-partition.pending"

fail() {
	echo "[ERROR] $1, the records are kept on the system partition" >&2
	exit 1
}

grep -q "^LABEL=$LABEL " "$FSTAB" && exit 0
[ -n "$CYCLOSAFE_RECORD" ] || fail "CYCLOSAFE_RECORD is not defined"

root_dev="${ROOT_PART:-$(findmnt -no SOURCE /)}"
root_name=$(basename "$root_dev")
root_sys=$(readlink -f "/sys/class/block/$root_name")
[ -f "$root_sys/partition" ] || fail "$root_dev is not a partition"
root_num=$(cat "$root_sys/partition")
disk_name=$(basename "$(dirname "$root_sys")")
disk="/dev/$disk_name"
data_dev="/dev/${root_name%"$root_num"}$DATA_PART_NUM"
[ "$root_num" = "2" ] || fail "Unexpected partition table"

disk_size=$(cat "/sys/class/block/$disk_name/size")
root_start=$(cat "$root_sys/start")
root_size=$(cat "$root_sys/size")

if [ -e "/sys/class/block/$(basename "$data_dev")" ] && ! [ -f "$PENDING" ]; then
	fail "$data_dev already exists and was not created by this script"
fi

if ! [ -e "/sys/class/block/$(basename "$data_dev")" ]; then
	target_size=$((ROOT_SIZE_MB * SECTORS_PER_MB))
	[ "$root_size" -gt "$target_size" ] && target_size=$root_size
	data_start=$(((root_start + target_size + ALIGN - 1) / ALIGN * ALIGN))
	target_size=$((data_start - root_start))
	enough_space=1
	if [ $((disk_size - data_start)) -lt $((MIN_DATA_SIZE_MB * SECTORS_PER_MB)) ]; then
		echo "[WARNING] The SD card is too small for a data partition"
		enough_space=0
		target_size=$((disk_size - root_start))
	fi

	if [ "$root_size" -lt "$target_size" ]; then
		echo "Growing $root_dev to $((target_size / SECTORS_PER_MB)) MB"
		# --no-reread: the disk is in use. The kernel is told by partx.
		echo ",$target_size" | sfdisk -q --no-reread --no-tell-kernel --force -N "$root_num" "$disk" || fail "Failed to grow $root_dev"
		partx --update --nr "$root_num" "$disk" || fail "Failed to update $root_dev"
	fi
fi
# Nothing to do if it already has the right size
resize2fs "$root_dev" || fail "Failed to grow the filesystem of $root_dev"
[ "$enough_space" = "0" ] && exit 0

if ! [ -e "/sys/class/block/$(basename "$data_dev")" ]; then
	echo "Creating $data_dev"
	mkdir -p "$STATE_DIR" && touch "$PENDING" && sync || fail "Failed to write in $STATE_DIR"
	echo "start=$data_start, type=83" | sfdisk -q --no-reread --no-tell-kernel --force --append "$disk" || fail "Failed to create $data_dev"
	partx --add --nr "$DATA_PART_NUM" "$disk" || fail "Failed to add $data_dev"
	udevadm settle 2> /dev/null
fi

mkfs.ext4 -q -F -m 1 -L "$LABEL" "$data_dev" || fail "Failed to format $data_dev"

# The logs, and the records made if a previous attempt failed
tmp=$(mktemp -d)
mkdir -p "$CYCLOSAFE_RECORD"
mount "$data_dev" "$tmp" || fail "Failed to mount $data_dev"
if ! cp -a "$CYCLOSAFE_RECORD/." "$tmp/" || ! sync -f "$tmp"; then
	umount "$tmp"
	fail "Failed to copy the content of $CYCLOSAFE_RECORD"
fi
umount "$tmp" && rmdir "$tmp"

# nofail: the raspberry pi must stay reachable if this partition is damaged
cp "$FSTAB" "$FSTAB.new" || fail "Failed to copy $FSTAB"
[ -z "$(tail -c 1 "$FSTAB.new")" ] || echo >> "$FSTAB.new"
echo "LABEL=$LABEL $CYCLOSAFE_RECORD ext4 defaults,noatime,nofail,x-systemd.device-timeout=30s 0 2" >> "$FSTAB.new"
sync && mv "$FSTAB.new" "$FSTAB" && sync || fail "Failed to update $FSTAB"

# Already copied, and hidden by the partition once it is mounted
find "$CYCLOSAFE_RECORD" -mindepth 1 -delete
mount "$data_dev" "$CYCLOSAFE_RECORD" || fail "Failed to mount $data_dev"
rm -f "$PENDING"
systemctl daemon-reload 2> /dev/null
echo "The records are saved on $data_dev ($(df -h --output=size "$CYCLOSAFE_RECORD" | tail -1 | tr -d ' '))"
