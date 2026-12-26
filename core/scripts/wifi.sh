#!/bin/bash
# Created on Sat Dec 26 2026
# Updated on Sat Dec 26 2026
#
# This file is part of Cyclosafe
# Copyright (c) 2026 GEOBSYS
#
# This software is governed by the CeCILL license under French law and
# abiding by the rules of distribution of free software. You can use,
# modify and/or redistribute the software under the terms of the CeCILL
# license as circulated by CEA, CNRS and INRIA at:
# https://cecill.info/licences/Licence_CeCILL-B_V1-en.html

# Usage: sudo ./wifi.sh ap           create the network of the device (access point)
#        sudo ./wifi.sh sta [SSID]   join a network. Without SSID: the one saved in the image.
#                                    Back to the access point if it fails.
#        sudo ./wifi.sh off
#        sudo ./wifi.sh toggle       off -> ap, ap or sta -> off. Used by button.py.
#        sudo ./wifi.sh status
#
# "boot" is used by cyclosafe-wifi-boot.service. "switch", "run" and "cleanup" are internal.
#
# The mode lasts as long as the transient service cyclosafe-wifi.service, which turns the Wi-Fi
# off when it stops, for any reason. Nothing is kept after a reboot, except the password of the
# access point.

IFACE="wlan0"
AP_CONNECTION="cyclosafe-ap"
STA_CONNECTION="cyclosafe-sta"
# Created by build_image.sh
SAVED_CONNECTION="cyclosafe-wifi"
AP_ADDRESS="10.42.0.1"
JOB="cyclosafe-wifi"

# Read by display.py: mode, name of the network, password, address
STATE_FILE="${WIFI_STATE_FILE:-/run/cyclosafe-wifi}"
NM_STATE_FILE="${NM_STATE_FILE:-/var/lib/NetworkManager/NetworkManager.state}"

# In seconds
AP_IDLE_TIMEOUT="${AP_IDLE_TIMEOUT:-900}"
STA_TIMEOUT="${STA_TIMEOUT:-60}"
POLL_PERIOD="${POLL_PERIOD:-10}"

script_path=$( cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P )/$(basename "${BASH_SOURCE[0]}")

fail() {
	echo "[ERROR] $1" >&2
	exit 1
}

write_state() {
	(umask 077; printf '%s\n' "$@" > "$STATE_FILE.new") && mv "$STATE_FILE.new" "$STATE_FILE"
}

random_password() {
	# Without the characters which look the same on the screen
	LC_ALL=C tr -dc 'abcdefghjkmnpqrstuvwxyz23456789' < /dev/urandom 2> /dev/null | head -c 10
}

# Different on each device, created the first time it is needed
ap_password() {
	local file="$CYCLOSAFE_RECORD/.system/wifi_ap_password" password
	password=$(cat "$file" 2> /dev/null)
	if [ "${#password}" -lt 8 ]; then
		password=$(random_password)
		# Still usable if it can't be saved: it is displayed on the screen
		{ mkdir -p "$(dirname "$file")" && (umask 077; echo "$password" > "$file.new") && mv "$file.new" "$file" && sync; } \
			|| echo "[WARNING] The password of the access point is not saved" >&2
	fi
	echo "$password"
}

# The interface takes a few seconds to appear once the radio is on
enable_radio() {
	nmcli radio wifi on || return 1
	for _ in $(seq 15); do
		nmcli -t -f DEVICE,STATE device | grep "^$IFACE:" | grep -qvE ':(unavailable|unmanaged)' && return 0
		sleep 1
	done
	echo "[ERROR] $IFACE is not available" >&2
	return 1
}

run_ap() {
	local ssid password idle=0
	ssid=$(hostname)
	password=$(ap_password)
	write_state starting
	nmcli connection delete "$AP_CONNECTION" > /dev/null 2>&1
	# pmf 1 (disabled): not supported by the access point mode of this Wi-Fi chip
	if ! enable_radio \
		|| ! nmcli connection add save no type wifi ifname "$IFACE" con-name "$AP_CONNECTION" autoconnect no \
			ssid "$ssid" 802-11-wireless.mode ap 802-11-wireless.band bg 802-11-wireless.channel 6 \
			wifi-sec.key-mgmt wpa-psk wifi-sec.proto rsn wifi-sec.pairwise ccmp wifi-sec.group ccmp \
			wifi-sec.pmf 1 wifi-sec.psk "$password" \
			ipv4.method shared ipv4.addresses "$AP_ADDRESS/24" ipv6.method disabled > /dev/null \
		|| ! nmcli -w 30 connection up "$AP_CONNECTION"; then
		write_state error
		# Let the message on the screen
		sleep "$POLL_PERIOD"
		fail "Failed to start the access point"
	fi
	write_state ap "$ssid" "$password" "$AP_ADDRESS"
	echo "Access point started: $ssid"

	while [ "$idle" -lt "$AP_IDLE_TIMEOUT" ]; do
		sleep "$POLL_PERIOD"
		if iw dev "$IFACE" station dump | grep -q "^Station"; then
			idle=0
		else
			idle=$((idle + POLL_PERIOD))
		fi
	done
	echo "Nobody is connected, turning the Wi-Fi off"
}

# The network may only be found after a few scans
connect_sta() {
	local deadline=$((SECONDS + STA_TIMEOUT))
	while [ "$SECONDS" -lt "$deadline" ]; do
		nmcli -w 20 connection up "$1" && return 0
		sleep 3
		nmcli device wifi rescan ifname "$IFACE" 2> /dev/null
	done
	return 1
}

run_sta() {
	local connection="$1" ssid address
	ssid=$(nmcli -e no -g 802-11-wireless.ssid connection show "$connection")
	write_state connecting "$ssid"
	enable_radio
	while connect_sta "$connection"; do
		address=$(nmcli -g IP4.ADDRESS device show "$IFACE" | head -n 1 | cut -d / -f 1)
		write_state sta "$ssid" "" "$address"
		echo "Connected to $ssid: $address"
		while nmcli -t -f NAME connection show --active | grep -qxF "$connection"; do
			sleep "$POLL_PERIOD"
		done
		echo "Connection to $ssid lost"
		write_state connecting "$ssid"
		# Do not loop too fast on an unstable network
		sleep "$POLL_PERIOD"
	done
	echo "Failed to connect to $ssid, back to the access point"
	run_ap
}

# Run by systemd, so that it goes on when the connection used to start it is cut
start_switch() {
	systemd-run --quiet --collect --unit="$JOB-switch" --setenv=CYCLOSAFE_RECORD="$CYCLOSAFE_RECORD" \
		bash "$script_path" switch "$@" || fail "Another change is in progress"
}

switch() {
	# Let the last messages reach the user
	sleep 1
	systemctl stop "$JOB.service" 2> /dev/null
	[ "$1" = "off" ] && return 0
	systemd-run --quiet --collect --unit="$JOB" --setenv=CYCLOSAFE_RECORD="$CYCLOSAFE_RECORD" \
		--property=ExecStopPost="/bin/bash \"$script_path\" cleanup" \
		bash "$script_path" run "$@"
}

cleanup() {
	nmcli connection delete "$AP_CONNECTION" > /dev/null 2>&1
	nmcli radio wifi off
	rm -f "$STATE_FILE"
}

sta() {
	local ssid="$1" password
	if [ -z "$ssid" ]; then
		nmcli connection show "$SAVED_CONNECTION" > /dev/null 2>&1 || fail "No saved network. Usage: $0 sta SSID"
		start_switch sta "$SAVED_CONNECTION"
	else
		read -rsp "Password of $ssid: " password; echo
		[ "${#password}" -ge 8 ] && [ "${#password}" -le 63 ] || fail "The password must have 8 to 63 characters"
		nmcli connection delete "$STA_CONNECTION" > /dev/null 2>&1
		nmcli connection add save no type wifi ifname "$IFACE" con-name "$STA_CONNECTION" autoconnect no \
			ssid "$ssid" wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$password" > /dev/null || fail "Invalid network"
		start_switch sta "$STA_CONNECTION"
	fi
	echo "Connecting: this connection will be cut. The new address will be displayed on the screen."
	echo "If it fails, the access point comes back after about $STA_TIMEOUT seconds."
}

# Before NetworkManager starts, so that the Wi-Fi is never turned on
boot() {
	local enabled="false"
	[ "$WIFI_AT_BOOT" = "1" ] && enabled="true"
	mkdir -p "$(dirname "$NM_STATE_FILE")"
	printf '[main]\nNetworkingEnabled=true\nWirelessEnabled=%s\nWWANEnabled=true\n' "$enabled" > "$NM_STATE_FILE" \
		|| fail "Failed to write $NM_STATE_FILE"
	echo "Wi-Fi enabled at boot: $enabled"
}

status() {
	if [ -f "$STATE_FILE" ]; then
		head -n 1 "$STATE_FILE"
		sed -n '2p;4p' "$STATE_FILE"
	else
		echo "off (radio: $(nmcli radio wifi))"
	fi
}

[ "$EUID" -eq 0 ] || [ -n "$WIFI_TEST" ] || fail "This script must be run as root. Use sudo"
# Already defined when run by systemd
if [ -z "$CYCLOSAFE_RECORD" ]; then
	source "$(dirname "$script_path")/../setup/.env" || fail "setup/.env not found"
fi

case "$1" in
	ap|off) start_switch "$1" ;;
	toggle)
		if systemctl is-active --quiet "$JOB.service"; then start_switch off; else start_switch ap; fi ;;
	sta) sta "$2" ;;
	run) shift; "run_$1" "$2" ;;
	switch) shift; switch "$@" ;;
	boot|cleanup|status) "$1" ;;
	*) echo "Usage: $0 ap|sta [SSID]|off|toggle|status" >&2; exit 1 ;;
esac
