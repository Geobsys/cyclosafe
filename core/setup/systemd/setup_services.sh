#!/bin/bash

function color() {
  if [ "$#" -ne 2 ] ; then
    echo "[ERROR] color <color-name> <text> expected two arguments, but got $#" >&2
    return 1
  fi

  local -r colorName="$1"
  local -r message="$2"
  
  local colorCode="0;37"
  case "${colorName,,}" in
    black          ) colorCode='0;30' ;;
    red            ) colorCode='0;31' ;;
    green          ) colorCode='0;32' ;;
    yellow         ) colorCode='0;33' ;;
    blue           ) colorCode='0;34' ;;
    magenta        ) colorCode='0;35' ;;
    cyan           ) colorCode='0;36' ;;
    white          ) colorCode='0;37' ;;
    bright_black   ) colorCode='0;90' ;;
    bright_red     ) colorCode='0;91' ;;
    bright_green   ) colorCode='0;92' ;;
    bright_yellow  ) colorCode='0;93' ;;
    bright_blue    ) colorCode='0;94' ;;
    bright_magenta ) colorCode='0;95' ;;
    bright_cyan    ) colorCode='0;96' ;;
    bright_white   ) colorCode='0;97' ;;
    gray           ) colorCode='0;90' ;;
    *              ) colorCode='0;37' ;;
  esac
 
  echo -e "\e[${colorCode}m${message}\e[0m"
}

function info() {
  echo $(color green '[INFO]') $1
}

function error() {
  echo $(color red '[ERROR]') $1
}

function warning() {
  echo $(color yellow '[WARNING]') $1
}

parent_path=$( cd "$(dirname "${BASH_SOURCE[0]}")" ; pwd -P )
echo $parent_path
cd "$parent_path"

if [ "$EUID" -eq 0 ]; then
  error "This script must be run as normal user."
  exit 1
fi

uname -a | grep rpi > /dev/null
if [ $? -eq 1 ]; then
  error "This device does not appear to be a raspberry pi"
  exit 1
fi

if [ -n "$SUDO_USER" ]; then
  USERNAME="$SUDO_USER"
else
  USERNAME=$USER
fi

env_file=$(realpath $parent_path/../.env)

HOME=$(eval echo ~$USERNAME)
source $env_file

SCRIPTS_PATH="$CYCLOSAFE_WORKSPACE/scripts"

sudo systemctl status cyclosafed.service > /dev/null
if [ $? -eq 4 ]; then
  info "Installing cyclosafed service"
  # Créer le fichier service
cat << EOF | sudo tee /etc/systemd/system/cyclosafed.service
[Unit]
Description=cyclosafe daemon
After=gpiod.service gpsd.service chrony.service
Requires=gpiod.service
Wants=gpsd.service chrony.service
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
TimeoutStopSec=$SHUTDOWN_DELAY
KillMode=mixed
KillSignal=SIGINT
RestartKillSignal=SIGINT
SendSIGKILL=yes
KillMode=control-group

[Install]
WantedBy=multi-user.target
EOF
fi

sudo systemctl status gpiod.service > /dev/null
if [ $? -eq 4 ]; then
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

sudo systemctl status cyclosafe-encryptor.service > /dev/null
if [ $? -eq 4 ]; then
  info "Installing cyclosafe-encryptor service"
cat << EOF | sudo tee /etc/systemd/system/cyclosafe-encryptor.service
[Unit]
Description=cyclosafe bags encryption
# Services are stopped in reverse order: the last bag is closed before the final pass
Before=cyclosafed.service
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
  warning "age is not installed, the records will not be encrypted. Use: sudo apt install age"
fi

info "Configuring hardware watchdog"

sudo mkdir -p /etc/systemd/system.conf.d
sudo cp "$parent_path/cyclosafe-watchdog.conf" /etc/systemd/system.conf.d/90-cyclosafe-watchdog.conf
sudo systemctl daemon-reexec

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

sudo systemctl enable gpsd.service chrony.service
sudo systemctl restart gpsd.service chrony.service
info "gpsd.service and chrony.service enabled and started"

sudo systemctl enable gpiod.service
sudo systemctl start gpiod.service
info "gpiod.service enabled and started"

sudo systemctl enable cyclosafe-encryptor.service
sudo systemctl restart cyclosafe-encryptor.service
info "cyclosafe-encryptor.service enabled and started"

info "cyclosafed.service was not enabled. If you want to enable at startup, use: sudo systemctl enable cyclosafed.service."


