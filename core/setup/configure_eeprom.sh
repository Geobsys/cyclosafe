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

# Usage: ./configure_eeprom.sh          configure the EEPROM if needed
#        ./configure_eeprom.sh --check  only check it
#
# Required to release RUN_PG once the raspberry pi is halted. To run once per device: the EEPROM
# is on the board and not on the SD card. Returns 0 only if there is nothing left to do but reboot.

cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
source ./common.sh

if ! eeprom_config=$(sudo rpi-eeprom-config) || ! grep -qE '^(BOOT_ORDER=|\[all\])' <<< "$eeprom_config"; then
  error "Unable to read the EEPROM configuration, left as is"
  exit 1
fi

eeprom_options=$(grep -E '^(POWER_OFF_ON_HALT|WAKE_ON_GPIO)=' <<< "$eeprom_config" | sort)
if [ "$eeprom_options" = $'POWER_OFF_ON_HALT=1\nWAKE_ON_GPIO=0' ]; then
  info "EEPROM already configured"
  exit 0
fi

if [ "$1" = "--check" ]; then
  error "The EEPROM must be configured with POWER_OFF_ON_HALT=1 and WAKE_ON_GPIO=0"
  exit 1
fi

if tr -d '\0' < /proc/device-tree/model | grep -q "Compute Module 4"; then
  # rpi-eeprom-config --apply does nothing on CM4, without reporting any error
  error "The EEPROM of the CM4 must be configured with rpiboot: set POWER_OFF_ON_HALT=1 and WAKE_ON_GPIO=0. See setup/README.md"
  exit 1
fi

eeprom_file=$(mktemp)
trap 'rm -f "$eeprom_file"' EXIT
grep -vE '^(POWER_OFF_ON_HALT|WAKE_ON_GPIO)=' <<< "$eeprom_config" > "$eeprom_file"
printf '[all]\nPOWER_OFF_ON_HALT=1\nWAKE_ON_GPIO=0\n' >> "$eeprom_file"
if ! sudo rpi-eeprom-config --apply "$eeprom_file"; then
  error "Failed to configure the EEPROM"
  exit 1
fi
info "EEPROM updated, reboot to apply"
