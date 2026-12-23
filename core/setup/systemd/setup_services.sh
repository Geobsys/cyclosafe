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

# Not SUDO_USER: it is root when run with "sudo -u cyclosafe" by an image builder
USERNAME=$(id -un)

env_file=$(realpath $parent_path/../.env)

HOME=$(eval echo ~$USERNAME)
source $env_file

SCRIPTS_PATH="$CYCLOSAFE_WORKSPACE/scripts"

if ! [ -f /etc/systemd/system/cyclosafed.service ]; then
  info "Installing cyclosafed service"
  # Créer le fichier service
cat << EOF | sudo tee /etc/systemd/system/cyclosafed.service
[Unit]
Description=cyclosafe daemon
After=gpiod.service gpsd.service chrony.service
Requires=gpiod.service
Wants=gpsd.service chrony.service
# Do not start if the partition of the records is declared in fstab but can't be mounted
RequiresMountsFor=$CYCLOSAFE_RECORD
StartLimitIntervalSec=0

[Service]
Type=simple
User=$USERNAME
Restart=on-failure
RestartSec=10
EnvironmentFile=$env_file
ExecStartPre=-/usr/bin/chronyc waitsync 12 0.1
TimeoutStartSec=150
ExecStart=/bin/bash -c "source \$SCRIPTS_PATH/launch_wrapper.sh"
# Maximum time to close the last bag, then the service is killed
TimeoutStopSec=30
KillMode=mixed
KillSignal=SIGINT
RestartKillSignal=SIGINT
SendSIGKILL=yes
KillMode=control-group

[Install]
WantedBy=multi-user.target
EOF
fi

if ! [ -f /etc/systemd/system/gpiod.service ]; then
  info "Installing gpiod service"
  # Créer le fichier service
cat << EOF | sudo tee /etc/systemd/system/gpiod.service
[Unit]
Description=gpio daemon controlling screen, button press and battery monitoring
StartLimitIntervalSec=0

[Service]
Type=simple
User=root
Restart=on-failure
RestartSec=2
EnvironmentFile=$env_file
ExecStart=/bin/bash -c "source \$SCRIPTS_PATH/gpio.sh"
TimeoutStopSec=1
KillMode=mixed
KillSignal=SIGKILL
SendSIGKILL=yes

[Install]
WantedBy=multi-user.target
EOF
fi

if ! [ -f /etc/systemd/system/cyclosafe-encryptor.service ]; then
  info "Installing cyclosafe-encryptor service"
cat << EOF | sudo tee /etc/systemd/system/cyclosafe-encryptor.service
[Unit]
Description=cyclosafe bags encryption
# Services are stopped in reverse order: the last bag is closed before the final pass
Before=cyclosafed.service
# Do not start if the partition of the records is declared in fstab but can't be mounted
RequiresMountsFor=$CYCLOSAFE_RECORD
StartLimitIntervalSec=0

[Service]
Type=simple
User=$USERNAME
Nice=10
Restart=on-failure
RestartSec=10
EnvironmentFile=$env_file
ExecStart=/bin/bash -c "exec python3 \$SCRIPTS_PATH/encryptor.py"
TimeoutStopSec=60
KillMode=mixed

[Install]
WantedBy=multi-user.target
EOF
fi

if ! command -v age > /dev/null; then
  warning_or_fail "age is not installed, the records will not be encrypted. Use: sudo apt install age"
fi

info "Configuring hardware watchdog"

sudo mkdir -p /etc/systemd/system.conf.d
sudo cp "$parent_path/cyclosafe-watchdog.conf" /etc/systemd/system.conf.d/90-cyclosafe-watchdog.conf

info "Configuring GPS time synchronisation (gpsd + chrony + PPS)"

# -n: read the GPS without waiting for a client (required by chrony)
# -b: read-only, gpsd does not change the GPS module configuration
cat << EOF | sudo tee /etc/default/gpsd
START_DAEMON="true"
USBAUTO="false"
DEVICES="$GPS_SERIAL_PORT"
GPSD_OPTIONS="-n -b -s ${GPS_BAUDRATE:-9600}"
EOF

sudo cp $parent_path/../chrony/cyclosafe-gps.conf /etc/chrony/conf.d/cyclosafe-gps.conf
# No RTC: allow chrony to step the clock at any time if the offset exceeds 1s
sudo sed -i 's/^makestep .*/makestep 1 -1/' /etc/chrony/chrony.conf

services=(gpsd.service chrony.service gpiod.service cyclosafe-encryptor.service)

if [ "$IMAGE_BUILD" = "1" ]; then
  # Without host keys, sshd does not start
  sudo cp "$parent_path/cyclosafe-firstboot.service" /etc/systemd/system/
  # The devices must record without any manual step
  services+=(cyclosafe-firstboot.service cyclosafed.service)
fi

if ! sudo systemctl enable "${services[@]}"; then
  error "Failed to enable the services"
  exit 1
fi
info "Services enabled: ${services[*]}"

if [ "$START_SERVICES" = "1" ]; then
  # Also reloads the units, and applies the watchdog configuration
  sudo systemctl daemon-reexec
  sudo systemctl restart gpsd.service chrony.service cyclosafe-encryptor.service
  sudo systemctl start gpiod.service
  info "Services started"
else
  info "The services will start at the next boot"
fi

if [ "$IMAGE_BUILD" != "1" ]; then
  info "cyclosafed.service was not enabled. If you want to enable at startup, use: sudo systemctl enable cyclosafed.service."
fi
