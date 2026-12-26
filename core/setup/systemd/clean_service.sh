#!/bin/bash

if [ "$EUID" -ne 0 ]; then
  echo This script must be run as root. Use sudo
  exit 1
fi

# cyclosafe-firstboot, -data-partition, -hostname, -clock and -readonly are only installed in an SD card image
for service in cyclosafed.service gpiod.service cyclosafe-battery.service cyclosafe-display.service cyclosafe-button.service cyclosafe-wifi-boot.service cyclosafe-encryptor.service cyclosafe-firstboot.service cyclosafe-data-partition.service cyclosafe-hostname.service cyclosafe-clock.service cyclosafe-readonly.service; do
  [ -f "/etc/systemd/system/$service" ] || continue
  # The unit file is needed to stop and disable the service
  systemctl disable --now "$service"
  rm "/etc/systemd/system/$service"
done

systemctl daemon-reload
systemctl reset-failed
