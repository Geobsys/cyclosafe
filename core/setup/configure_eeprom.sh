#!/bin/bash
# Created on Wed Dec 23 2026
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

# Usage: ./configure_eeprom.sh          configure the EEPROM if needed
#        ./configure_eeprom.sh --check  only check it
#        ./configure_eeprom.sh --write-cm4  configure the EEPROM of a CM4. If the power is cut during
#                                       the next boot, the CM4 may only be repaired with rpiboot.
#
# Required to release RUN_PG once the raspberry pi is halted. To run once per device: the EEPROM
# is on the board and not on the SD card. Returns 0 only if there is nothing left to do but reboot.

cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
source ./common.sh

DEVICE_TREE="${DEVICE_TREE:-/proc/device-tree}"
BOOT_DIR="${BOOT_DIR:-/boot/firmware}"
# First version able to update itself from the SD card (april 2022), same value as rpi-eeprom-update
CM4_MIN_BOOTLOADER=1650968668

case "$1" in
  ""|--check|--write-cm4) ;;
  *) echo "Usage: $0 [--check|--write-cm4]" >&2; exit 1 ;;
esac

[ "$1" = "--check" ] || require_writable_system || exit 1

if ! eeprom_config=$(sudo rpi-eeprom-config) || ! grep -qE '^(BOOT_ORDER=|\[all\])' <<< "$eeprom_config"; then
  error "Unable to read the EEPROM configuration, left as is"
  exit 1
fi

eeprom_options=$(grep -E '^(POWER_OFF_ON_HALT|WAKE_ON_GPIO)=' <<< "$eeprom_config" | sort)
if [ "$eeprom_options" = $'POWER_OFF_ON_HALT=1\nWAKE_ON_GPIO=0' ]; then
  info "EEPROM already configured"
  # Not removed by the system on a CM4: it would be written on any other CM4 using this SD card
  if [ "$1" != "--check" ] && [ -f "$BOOT_DIR/pieeprom.upd" ]; then
    sudo rm -f "$BOOT_DIR/pieeprom.upd" "$BOOT_DIR/pieeprom.sig" || exit 1
    info "Update files removed from the SD card"
  fi
  exit 0
fi

if [ "$1" = "--check" ]; then
  error "The EEPROM must be configured with POWER_OFF_ON_HALT=1 and WAKE_ON_GPIO=0"
  exit 1
fi

is_cm4=0
if tr -d '\0' < "$DEVICE_TREE/model" | grep -q "Compute Module 4"; then
  is_cm4=1
  if [ "$1" != "--write-cm4" ]; then
    error "The EEPROM of this CM4 is not configured. Read setup/README.md, then run: ./configure_eeprom.sh --write-cm4"
    exit 1
  fi
  # The CM4 updates its EEPROM itself at the next boot, only if all these conditions are met
  bootloader=$(od -An -tu4 --endian=big "$DEVICE_TREE/chosen/bootloader/build-timestamp" 2> /dev/null | tr -d ' ')
  if [ "${bootloader:-0}" -lt "$CM4_MIN_BOOTLOADER" ]; then
    error "The bootloader of this CM4 is too old to update itself: use rpiboot. See setup/README.md"
    exit 1
  fi
  if grep -qE '^(ENABLE_SELF_UPDATE=0|FREEZE_VERSION=1)' <<< "$eeprom_config" || grep -q '^bootloader_update=0' "$BOOT_DIR/config.txt"; then
    error "The updates are disabled on this CM4: use rpiboot. See setup/README.md"
    exit 1
  fi
elif [ "$1" = "--write-cm4" ]; then
  error "This device is not a CM4"
  exit 1
fi

eeprom_file=$(mktemp)
trap 'rm -f "$eeprom_file"' EXIT
grep -vE '^(POWER_OFF_ON_HALT|WAKE_ON_GPIO)=' <<< "$eeprom_config" > "$eeprom_file"
printf '[all]\nPOWER_OFF_ON_HALT=1\nWAKE_ON_GPIO=0\n' >> "$eeprom_file"
# Without these variables, nothing is done on a CM4 and no error is reported
if ! sudo env CM4_ENABLE_RPI_EEPROM_UPDATE="$is_cm4" RPI_EEPROM_SELF_UPDATE="$is_cm4" rpi-eeprom-config --apply "$eeprom_file"; then
  error "Failed to configure the EEPROM"
  exit 1
fi
if [ "$is_cm4" = "1" ]; then
  if ! [ -s "$BOOT_DIR/pieeprom.upd" ] || ! [ -s "$BOOT_DIR/pieeprom.sig" ]; then
    error "The update of the EEPROM was not prepared"
    exit 1
  fi
  sync
  warning "The EEPROM will be written at the next boot: do NOT cut the power or press the button until the system is back"
  info "Reboot with: sudo reboot. Then run ./configure_eeprom.sh again to check the result."
  exit 0
fi
info "EEPROM updated, reboot to apply"
