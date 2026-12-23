#!/bin/bash
# Created on Tue Aug 05 2025
# Updated on Thu Dec 24 2026
#
#  This file is part of Cyclosafe
# Copyright (c) 2025 Nicolas Pirard @Anvently
#
# This software is governed by the CeCILL license under French law and
# abiding by the rules of distribution of free software. You can use,
# modify and/or redistribute the software under the terms of the CeCILL
# license as circulated by CEA, CNRS and INRIA at:
# https://cecill.info/licences/Licence_CeCILL-B_V1-en.html

# Usage: ./install.sh          install everything on a running raspberry pi
#        ./install.sh --image  prepare an SD card image, from a chroot (no hardware access)

case "$1" in
  "") ;;
  --image) export CYCLOSAFE_IMAGE_BUILD=1 ;;
  *) echo "Usage: $0 [--image]" >&2; exit 1 ;;
esac

parent_path=$( cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P )
cd "$parent_path" || exit 1
source ./common.sh

if [ "$EUID" -eq 0 ]; then
  error "This script must be run as normal user."
  exit 1
fi

require_writable_system || exit 1
require_sudo || exit 1
export DEBIAN_FRONTEND=noninteractive

if [ "$IMAGE_BUILD" != "1" ] && ! is_raspberry_pi; then
  error "This device does not appear to be a raspberry pi"
  exit 1
fi

# Not SUDO_USER: it is root when run with "sudo -u cyclosafe" by an image builder
USERNAME=$(id -un)

HOME=$(eval echo "~$USERNAME")
create_env || exit 1
source .env

mkdir -p "$CYCLOSAFE_RECORD"
mkdir -p "$CYCLOSAFE_LOGS"

info "Updating boot config files"

boot_changed=0
if ! grep -q "ipv6.disable=1" /boot/firmware/cmdline.txt; then
  sudo cp /boot/firmware/cmdline.txt /boot/firmware/cmdline.txt.backup
  # The kernel options must stay on a single line
  cmdline="$(head -n 1 /boot/firmware/cmdline.txt)$(cat ./cmdline.txt)"
  echo "$cmdline" | sudo tee /boot/firmware/cmdline.txt > /dev/null || exit 1
  boot_changed=1
fi
if ! grep -q "^#Cyclosafe specifics" /boot/firmware/config.txt; then
  sudo cp /boot/firmware/config.txt /boot/firmware/config.txt.backup
  sudo tee -a /boot/firmware/config.txt < ./config.txt > /dev/null || exit 1
  boot_changed=1
else
  # Options added since the device was installed
  config_saved=0
  for option in "dtoverlay=gpio-shutdown" "dtoverlay=i2c6"; do
    if ! grep -q "^$option" /boot/firmware/config.txt; then
      [ "$config_saved" = "1" ] || sudo cp /boot/firmware/config.txt /boot/firmware/config.txt.backup
      config_saved=1
      line=$(grep "^$option" ./config.txt) || exit 1
      sudo sed -i "/^#Cyclosafe specifics/a $line" /boot/firmware/config.txt || exit 1
      boot_changed=1
    fi
  done
fi

# Creates /dev/i2c-6, used by the battery gauge and the screen
sudo mkdir -p /etc/modules-load.d
echo i2c-dev | sudo tee /etc/modules-load.d/cyclosafe-i2c.conf > /dev/null || exit 1

if [ "$IMAGE_BUILD" = "1" ]; then
  # Raspberry Pi OS would give the whole SD card to the system: done by data_partition.sh instead
  sudo sed -i -E 's/(^| )resize( |$)/\2/' /boot/firmware/cmdline.txt || exit 1
  if ! sudo apt-get install -y fdisk e2fsprogs; then
    error "Failed to install the partitioning tools"
    exit 1
  fi
  # Used by readonly.sh. Runs from the initramfs, which the firmware loads from /boot/firmware.
  if ! sudo apt-get install -y overlayroot || ! sudo update-initramfs -u -k all; then
    error "Failed to install overlayroot"
    exit 1
  fi
  # initramfs8: the one of the CM4 and the Raspberry Pi 4
  if ! sudo lsinitramfs /boot/firmware/initramfs8 | grep "scripts/init-bottom/overlayroot" > /dev/null; then
    error "overlayroot is missing from the initramfs"
    exit 1
  fi
fi

if [ "$IMAGE_BUILD" != "1" ]; then
  # Same effect as ipv6.disable=1, without waiting for the reboot: ipv6 breaks some downloads
  sudo sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 2> /dev/null

  ./configure_eeprom.sh || warning "The EEPROM is not configured: the lidars and the camera stay powered after a shutdown"
fi

# Always run for an image: ROS may be there, but not all the other dependencies
if [ "$IMAGE_BUILD" = "1" ] || ! [ -f /opt/ros/jazzy/setup.bash ]; then
  info "Installing ROS2 and its dependencies"
  # ROS_VARIANT can be set in .env, see ros_install.sh for the default value
  if ! ROS_VARIANT="$ROS_VARIANT" ./ros_install.sh || ! [ -f /opt/ros/jazzy/setup.bash ]; then
    error "ROS2 installation failed."
    exit 1
  fi
fi

info "Sourcing ROS2"

source /opt/ros/jazzy/setup.bash

cd "$CYCLOSAFE_WORKSPACE" || exit 1

info "Installing dependencies"

# On Trixie, rosdep can't map ROS keys (std_msgs, sensor_msgs, ...) to ros-jazzy-*
# and falls back to Debian's ROS 1 packages (libstd-msgs-dev, ...), which then
# shadow the ROS 2 ones and break the build. So: every key that exists as a
# ros-jazzy-* package is installed from apt directly and skipped in rosdep.
ros_pkgs=()
skip_keys=()
while read -r key; do
  [ -z "$key" ] && continue
  candidate="ros-jazzy-${key//_/-}"
  if apt-cache show "$candidate" > /dev/null 2>&1; then
    ros_pkgs+=("$candidate")
    skip_keys+=("$key")
  fi
done < <(rosdep keys --ignore-src --from-paths src 2>/dev/null | sort -u)

if [ ${#ros_pkgs[@]} -ne 0 ]; then
  if ! sudo apt-get install -y "${ros_pkgs[@]}"; then
    warning_or_fail "Some ros-jazzy-* dependency failed to install"
  fi
fi

if ! rosdep install -ry --ignore-src --from-paths src --skip-keys "${skip_keys[*]}"; then
  warning_or_fail "Some ROS package dependency failed to install"
fi

# Debian ROS 1 packages shadow ROS 2 message packages in CMake: refuse to build with them
ros1_pkgs=$(dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' \
  libstd-msgs-dev libsensor-msgs-dev libgeometry-msgs-dev libroscpp-core-dev 2>/dev/null \
  | awk '$1 == "ii" {print $2}')
if [ -n "$ros1_pkgs" ]; then
  error "Debian ROS 1 packages are installed and will break the ROS 2 build: $(echo $ros1_pkgs)"
  error "Remove them with: sudo apt remove $(echo $ros1_pkgs)"
  exit 1
fi

info "Installing OLED screen driver"

if ! sudo pip install --break-system-packages luma.oled; then
  warning_or_fail "Failed to install luma.oled, the OLED screen will not work"
fi

info "Installing GPS time synchronisation dependencies"

if ! sudo apt-get install -y gpsd gpsd-clients pps-tools chrony python3-gps; then
  warning_or_fail "Failed to install gpsd/chrony, GPS node and time synchronisation will not work"
fi

info "Installing age, used to encrypt the records"

if ! sudo apt-get install -y age; then
  warning_or_fail "Failed to install age, the records will not be encrypted"
fi

info "Building ROS packages"

if ! colcon build --symlink-install --parallel-workers=2; then
  warning "You can use cy_core_build (after sourcing cyclosafe_environment) to retry the build."
  warning_or_fail "Build errors detected. Check build output for any fatal error."
fi

cd "$parent_path" || exit 1

if [ "$IMAGE_BUILD" = "1" ] || ! [ -f /etc/systemd/system/cyclosafed.service ]; then
  info "Setting up cyclosafe services"
  # The gps and the PPS are only available once rebooted with the new boot config
  if [ "$boot_changed" = "1" ]; then
    export CYCLOSAFE_START_SERVICES=0
  fi
  ./systemd/setup_services.sh || exit 1
fi

if [ "$IMAGE_BUILD" = "1" ]; then
  info "Removing the identity of the device, created again at first boot"
  # Must be empty and not removed: systemd would reset the enabled services
  sudo truncate -s 0 /etc/machine-id || exit 1
  sudo rm -f /var/lib/dbus/machine-id /etc/ssh/ssh_host_*
  sudo apt-get clean
  info "The image is ready."
  exit 0
fi

info "Installation is done. Make sure no error or warning show up in the logs."
info "You can source cyclosafe environment using : source $CYCLOSAFE_WORKSPACE/setup/.bashrc"
info "You can enable environment at startup using : echo 'source $CYCLOSAFE_WORKSPACE/setup/.bashrc' >> ~/.bashrc"
info "To start cyclosafe recordings you can use: sudo systemctl start cyclosafed.service"

if [ "$boot_changed" = "1" ]; then
  warning "The boot config was updated: you must reboot the raspberry pi."
fi
