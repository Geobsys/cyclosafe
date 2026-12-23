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

# Sourced by the installation scripts.

# 1 when building an SD card image (chroot): systemd and the hardware are not available,
# and nobody reads the warnings. Set by install.sh --image.
IMAGE_BUILD="${CYCLOSAFE_IMAGE_BUILD:-0}"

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
  echo "$(color green '[INFO]')" "$1"
}

function error() {
  echo "$(color red '[ERROR]')" "$1" >&2
}

function warning() {
  echo "$(color yellow '[WARNING]')" "$1"
}

# A device can work without some of the dependencies, but an incomplete image must not be released
function warning_or_fail() {
  if [ "$IMAGE_BUILD" = "1" ]; then
    error "$1"
    exit 1
  fi
  warning "$1"
}

# Never ask for a password during an image build
function require_sudo() {
  sudo -n true 2> /dev/null && return 0
  if [ "$IMAGE_BUILD" = "1" ]; then
    error "sudo without password is required to build an image"
    return 1
  fi
  info "Please log in"
  sudo -v
}

# Create .env from .env.template. If it already exists, its values are kept and only the
# variables added to the template since then are appended.
function create_env() {
  local dir line name
  dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P) || return 1
  if ! [ -f "$dir/.env" ]; then
    info "Creating $dir/.env from .env.template"
    cp "$dir/.env.template" "$dir/.env"
    return
  fi
  while IFS= read -r line; do
    name="${line%%=*}"
    [[ "$line" =~ ^[A-Z_]+= ]] || continue
    grep -q "^$name=" "$dir/.env" && continue
    # The last line may not end with a newline
    [ -z "$(tail -c 1 "$dir/.env")" ] || echo >> "$dir/.env" || return 1
    echo "$line" >> "$dir/.env" || return 1
    info "Added to .env: $line"
  done < "$dir/.env.template"
}

# When the system is read-only, the changes would be lost at the next shutdown
function require_writable_system() {
  [ "$IMAGE_BUILD" = "1" ] && return 0
  [ "$(findmnt -no FSTYPE /)" = "overlay" ] || return 0
  error "The system is read-only. Run: sudo bash scripts/readonly.sh disable (in core/), then reboot and try again"
  return 1
}

function is_raspberry_pi() {
  tr -d '\0' 2> /dev/null < /proc/device-tree/model | grep -q "Raspberry Pi"
}
