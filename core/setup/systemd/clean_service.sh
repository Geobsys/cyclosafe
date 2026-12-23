#!/bin/bash

if [ "$EUID" -ne 0 ]; then
  echo This script must be run as root. Use sudo
  exit 1
fi

# cyclosafe-firstboot, cyclosafe-data-partition and cyclosafe-hostname are only installed in an SD card image
for service in cyclosafed.service gpiod.service cyclosafe-encryptor.service cyclosafe-firstboot.service cyclosafe-data-partition.service cyclosafe-hostname.service; do
  [ -f "/etc/systemd/system/$service" ] || continue
  # The unit file is needed to stop and disable the service
  systemctl disable --now "$service"
  rm "/etc/systemd/system/$service"
done

systemctl daemon-reload
systemctl reset-failed
