#!/bin/bash
# Created on Tue Aug 05 2025
# Updated on Wed Dec 23 2026
#
#  This file is part of Cyclosafe
# Copyright (c) 2025 Nicolas Pirard @Anvently
#
# This software is governed by the CeCILL license under French law and
# abiding by the rules of distribution of free software. You can use,
# modify and/or redistribute the software under the terms of the CeCILL
# license as circulated by CEA, CNRS and INRIA at:
# https://cecill.info/licences/Licence_CeCILL-B_V1-en.html


set -e
LOG_DIR="$CYCLOSAFE_LOGS"
LOG_FILE="$CYCLOSAFE_LOGS/cyclosafe.log"
echo $LOG_DIR $CYCLOSAFE_LOGS
mkdir -p "$LOG_DIR"
touch "$LOG_FILE"
source "$CYCLOSAFE_WORKSPACE/setup/.bashrc"

# Fonction de logging avec niveau de gravité
log() {
	local level="$1"
	local message="$2"
	echo "$(date '+%Y-%m-%d %H:%M:%S') - [$level] $message" | tee -a "$LOG_FILE"
}

# Vérification de l'espace disque disponible
# The records may be on their own partition
mkdir -p "$CYCLOSAFE_RECORD"
DISK_USAGE=$(df -BM "$CYCLOSAFE_RECORD" | awk 'NR==2{print $4}' | sed 's/M//')
RECORD_OPTION="true"

if [ "$ENCRYPTION" = "1" ]; then
	ENCRYPT_OPTION="true"
	log "INFO" "Encryption enabled."
else
	ENCRYPT_OPTION="false"
	log "INFO" "Encryption disabled."
fi

if [ $DISK_USAGE -lt $LOW_STORAGE_TRESHOLD ]; then
	log "INFO" "Low storage detected ($DISK_USAGE MB available). Recording disabled"
	RECORD_OPTION="false"
else
	log "INFO" "Storage OK ($DISK_USAGE MB available). Recording enabled"
fi

# Without CYCLOSAFE_CONFIG, the launch description uses its own config.py
CONFIG_OPTION=()
if [ -n "$CYCLOSAFE_CONFIG" ]; then
	if ! [ -f "$CYCLOSAFE_CONFIG" ]; then
		log "ERROR" "CYCLOSAFE_CONFIG not found: $CYCLOSAFE_CONFIG"
		exit 1
	fi
	CONFIG_OPTION=("config:=$CYCLOSAFE_CONFIG")
fi
log "INFO" "Sensors config: ${CYCLOSAFE_CONFIG:-default}"

# Number of nodes that should be running: one per enabled sensor, and the recorder
if EXPECTED_NODES=$(python3 "$CYCLOSAFE_WORKSPACE/scripts/count_sensors.py" ${CYCLOSAFE_CONFIG:+"$CYCLOSAFE_CONFIG"} | tail -n 1) \
		&& [[ "$EXPECTED_NODES" =~ ^[0-9]+$ ]]; then
	if [ "$RECORD_OPTION" = "true" ]; then
		EXPECTED_NODES=$((EXPECTED_NODES + 1))
	fi
else
	log "WARNING" "Unable to count the sensors of the config, missing nodes will not be reported"
	EXPECTED_NODES=0
fi

# Gestionnaire de signal SIGINT
cleanup() {
	log "INFO" "Stopped via SIGINT"
	if [ -n "$LAUNCH_PID" ] && kill -0 $LAUNCH_PID 2>/dev/null; then
		log "INFO" "Terminating ros2 launch process..."
		kill -SIGINT $LAUNCH_PID
		wait $LAUNCH_PID 2>/dev/null || true
		log "INFO" "Gracefull shutdown of cyclosafe completed."
	fi
	exit 0
}

# Intercepter SIGINT
trap cleanup SIGINT


# Bash makes background commands ignore SIGINT: without --default-signal, the recorder would
# never be asked to stop, and would be killed before closing the bag
env --default-signal=INT ros2 launch cyclosafe cyclosafe.launch.py record:=$RECORD_OPTION encrypt:=$ENCRYPT_OPTION "${CONFIG_OPTION[@]}" &

LAUNCH_PID=$!
CHECK_INTERVAL=2
NODES_CHECK_INTERVAL=30

LAST_COUNT=""

# Only logs, when the number of nodes changes. Sensor nodes are respawned one by one by the
# launch description, which stops if the recorder exits.
log_nodes() {
	local nodes count

	if ! nodes=$(timeout -k 2 10 ros2 node list); then
		if [ "$LAST_COUNT" != "unknown" ]; then
			log "WARNING" "Unable to list the running nodes"
		fi
		LAST_COUNT="unknown"
		return 0
	fi

	count=$(grep -c '^/' <<< "$nodes" || true)
	if [ "$count" != "$LAST_COUNT" ]; then
		if [ "$count" -lt "$EXPECTED_NODES" ]; then
			log "WARNING" "Only $count/$EXPECTED_NODES nodes found: $(echo $nodes)"
		elif [ -n "$LAST_COUNT" ]; then
			log "INFO" "$count/$EXPECTED_NODES nodes running"
		fi
		LAST_COUNT="$count"
	fi
}

# Boucle de vérification tant que ros2 launch est en vie
log "INFO" "Cyclosafe launch config running (record=$RECORD_OPTION, expected nodes=$EXPECTED_NODES)"
LAST_NODES_CHECK=$SECONDS
while kill -0 $LAUNCH_PID 2>/dev/null; do
	sleep "$CHECK_INTERVAL"
	if [ $((SECONDS - LAST_NODES_CHECK)) -ge $NODES_CHECK_INTERVAL ]; then
		log_nodes
		LAST_NODES_CHECK=$SECONDS
	fi
done

# A requested stop goes through cleanup(): getting here means ros2 launch died, or stopped
# because the recorder exited. The service is restarted by systemd.
wait $LAUNCH_PID || true
log "ERROR" "ros2 launch stopped unexpectedly"
exit 1
