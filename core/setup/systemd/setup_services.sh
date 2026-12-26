#!/bin/bash

# Also run in a chroot by install.sh --image: the services are then enabled but not started

parent_path=$( cd "$(dirname "${BASH_SOURCE[0]}")" ; pwd -P )
echo $parent_path
cd "$parent_path"
source ../common.sh

# 0 to only enable the services, which start at the next boot
START_SERVICES="${CYCLOSAFE_START_SERVICES:-1}"
[ "$IMAGE_BUILD" = "1" ] && START_SERVICES=0

if [ "$EUID" -eq 0 ]; then
  error "This script must be run as normal user."
  exit 1
fi

if [ "$IMAGE_BUILD" != "1" ] && ! is_raspberry_pi; then
  error "This device does not appear to be a raspberry pi"
  exit 1
fi

require_writable_system || exit 1

# Not SUDO_USER: it is root when run with "sudo -u cyclosafe" by an image builder
USERNAME=$(id -un)

create_env || exit 1
env_file=$(realpath $parent_path/../.env)

HOME=$(eval echo ~$USERNAME)
source $env_file

# Escape the characters which are special in the replacement part of sed
function sed_escape() {
  printf '%s' "$1" | sed 's/[&|\\]/\\&/g'
}

# Fill the @MARKERS@ of a unit file of this directory and install it, replacing the installed one.
# Local changes must be made with "systemctl edit", which are kept in a separate file.
function install_service() {
  local content
  info "Installing $1"
  content=$(sed \
    -e "s|@USERNAME@|$(sed_escape "$USERNAME")|g" \
    -e "s|@ENV_FILE@|$(sed_escape "$env_file")|g" \
    -e "s|@CYCLOSAFE_RECORD@|$(sed_escape "$CYCLOSAFE_RECORD")|g" \
    "$parent_path/$1") || return 1
  printf '%s\n' "$content" | sudo tee "/etc/systemd/system/$1" > /dev/null
}

# These values are written in the unit files
for name in CYCLOSAFE_WORKSPACE CYCLOSAFE_RECORD; do
  if [ -z "${!name}" ]; then
    error "$name is not defined in $env_file"
    exit 1
  fi
done

for service in cyclosafed.service cyclosafe-battery.service cyclosafe-encryptor.service cyclosafe-wifi-boot.service cyclosafe-button.service cyclosafe-display.service; do
  if ! install_service "$service"; then
    error "Failed to install $service"
    exit 1
  fi
done

# Former name of cyclosafe-battery.service: they must not both run
if [ -f /etc/systemd/system/gpiod.service ]; then
  info "Removing gpiod.service, replaced by cyclosafe-battery.service"
  [ "$START_SERVICES" = "1" ] && sudo systemctl stop gpiod.service
  sudo systemctl disable gpiod.service && sudo rm /etc/systemd/system/gpiod.service || exit 1
fi

if ! command -v age > /dev/null; then
  warning_or_fail "age is not installed, the records will not be encrypted. Use: sudo apt install age"
fi

info "Configuring hardware watchdog"

sudo mkdir -p /etc/systemd/system.conf.d
sudo cp "$parent_path/cyclosafe-watchdog.conf" /etc/systemd/system.conf.d/90-cyclosafe-watchdog.conf

info "Configuring the button"

if ! sudo apt-get install -y python3-evdev; then
  error "Failed to install python3-evdev, needed by the button"
  exit 1
fi
sudo mkdir -p /etc/systemd/logind.conf.d
sudo cp "$parent_path/cyclosafe-logind.conf" /etc/systemd/logind.conf.d/90-cyclosafe.conf || exit 1
# Older installations: the kernel ignored the presses shorter than 1s. Only once logind is
# configured, otherwise a short press would shut down. Both are applied at the next boot.
sudo sed -i '/^dtoverlay=gpio-shutdown,/s/debounce=1000/debounce=50/' /boot/firmware/config.txt || exit 1

info "Configuring persistent system logs"

sudo mkdir -p /etc/systemd/journald.conf.d
sudo cp "$parent_path/cyclosafe-journald.conf" /etc/systemd/journald.conf.d/90-cyclosafe.conf

info "Configuring GPS time synchronisation (gpsd + chrony + PPS)"

sudo cp $parent_path/../gpsd/gpsd.default /etc/default/gpsd

sudo cp $parent_path/../chrony/cyclosafe-gps.conf /etc/chrony/conf.d/cyclosafe-gps.conf
# No RTC: allow chrony to step the clock at any time if the offset exceeds 1s
sudo sed -i 's/^makestep .*/makestep 1 -1/' /etc/chrony/chrony.conf

# No RTC: start from the time of the last shutdown until the GPS gives the right one. The package
# enables its own units.
if ! sudo apt-get install -y fake-hwclock; then
  warning_or_fail "Failed to install fake-hwclock, records made without a GPS fix may be wrongly dated and out of order"
fi

info "Configuring the Wi-Fi access point"

# dnsmasq-base: gives their address to the devices connected to the access point
if ! sudo apt-get install -y network-manager dnsmasq-base iw; then
  warning_or_fail "Failed to install the dependencies of the Wi-Fi access point"
fi
# The Wi-Fi stays blocked until the country is set
if ! grep -q "cfg80211.ieee80211_regdom=" /boot/firmware/cmdline.txt; then
  sudo raspi-config nonint do_wifi_country "${WIFI_COUNTRY:-FR}" || warning_or_fail "Failed to set the Wi-Fi country"
fi

services=(gpsd.service chrony.service cyclosafe-battery.service cyclosafe-encryptor.service cyclosafe-wifi-boot.service cyclosafe-button.service cyclosafe-display.service)

if [ "$IMAGE_BUILD" = "1" ]; then
  # Without host keys, sshd does not start
  sudo cp "$parent_path/cyclosafe-firstboot.service" /etc/systemd/system/
  for service in cyclosafe-data-partition.service cyclosafe-hostname.service cyclosafe-clock.service cyclosafe-readonly.service; do
    if ! install_service "$service"; then
      error "Failed to install $service"
      exit 1
    fi
  done
  # The system is read-only after the first boot: see readonly.sh
  clock_file="$CYCLOSAFE_RECORD/.system/fake-hwclock.data"
  if ! grep -qxF "FILE=\"$clock_file\"" /etc/default/fake-hwclock; then
    echo "FILE=\"$clock_file\"" | sudo tee -a /etc/default/fake-hwclock > /dev/null || exit 1
  fi
  # Replaced by cyclosafe-clock.service: they run when the partition of the records is not mounted.
  # Not masked: fake-hwclock-save.timer, still used to save the clock every hour, starts the second one.
  if ! sudo systemctl disable fake-hwclock-load.service fake-hwclock-save.service; then
    error "Failed to disable the default services of fake-hwclock"
    exit 1
  fi
  sudo mkdir -p /etc/rpi/swap.conf.d
  sudo cp "$parent_path/cyclosafe-swap.conf" /etc/rpi/swap.conf.d/90-cyclosafe.conf || exit 1
  # The devices must record without any manual step
  services+=(cyclosafe-firstboot.service cyclosafe-data-partition.service cyclosafe-hostname.service cyclosafe-clock.service cyclosafe-readonly.service cyclosafed.service)
fi

if ! sudo systemctl enable "${services[@]}"; then
  error "Failed to enable the services"
  exit 1
fi
info "Services enabled: ${services[*]}"

if [ "$START_SERVICES" = "1" ]; then
  # Also reloads the units, and applies the watchdog configuration
  sudo systemctl daemon-reexec
  sudo systemctl restart systemd-journald.service
  # Move the logs of this boot from the memory to the SD card
  sudo journalctl --flush
  sudo systemctl restart gpsd.service chrony.service cyclosafe-encryptor.service
  sudo systemctl start cyclosafe-battery.service cyclosafe-display.service
  info "Services started"
  info "If some of the services were already running, reboot to apply all the changes made to them"
else
  info "The services will start at the next boot"
fi

if [ "$WIFI_AT_BOOT" != "1" ]; then
  warning "The Wi-Fi will be off after the next boot. Press the button 3 times to turn the access point on, or set WIFI_AT_BOOT=1 in .env"
fi

if [ "$IMAGE_BUILD" != "1" ]; then
  info "cyclosafed.service was not enabled. If you want to enable at startup, use: sudo systemctl enable cyclosafed.service."
fi
