#!/bin/bash
# Created on Tue Aug 05 2025
# Updated on Tue Aug 05 2025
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
DISK_USAGE=$(df -BM / | awk 'NR==2{print $4}' | sed 's/M//')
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
	# Neither the recorder nor the encryptor are started
	EXPECTED_NODES=$((EXPECTED_NODES - 1))
	if [ "$ENCRYPT_OPTION" = "true" ]; then
		EXPECTED_NODES=$((EXPECTED_NODES - 1))
	fi
else
	log "INFO" "Storage OK ($DISK_USAGE MB available). Recording enabled"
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


ros2 launch cyclosafe cyclosafe.launch.py record:=$RECORD_OPTION encrypt:=$ENCRYPT_OPTION &

LAUNCH_PID=$!
CHECK_INTERVAL=30

# Only these nodes trigger a full restart. Sensor nodes are respawned one by one by
# the launch description: a dead sensor must not interrupt the others.
REQUIRED_NODES=()
if [ "$RECORD_OPTION" = "true" ]; then
	REQUIRED_NODES+=("/rosbag2_recorder")
	if [ "$ENCRYPT_OPTION" = "true" ]; then
		REQUIRED_NODES+=("/bag_crypto_node")
	fi
fi

# Print the required nodes missing from the given node list
missing_nodes() {
	local node
	for node in "${REQUIRED_NODES[@]}"; do
		grep -qxF -- "$node" <<< "$1" || echo "$node"
	done
}

LAST_COUNT=""

check_nodes() {
	local nodes missing count

	nodes=$(ros2 node list || true)
	missing=$(missing_nodes "$nodes")
	if [ -n "$missing" ]; then
		# Check twice, discovery may be temporarily incomplete
		sleep 1
		nodes=$(ros2 node list || true)
		missing=$(missing_nodes "$nodes")
	fi

	if [ -n "$missing" ]; then
		log "WARNING" "Required nodes not found: $(echo $missing). Restarting..."
		kill -SIGINT $LAUNCH_PID 2>/dev/null || true
		exit 1
	fi

	# Missing sensors are only logged, when the count changes
	count=$(grep -c '^/' <<< "$nodes" || true)
	if [ "$count" != "$LAST_COUNT" ]; then
		if [ "$count" -lt "$EXPECTED_NODES" ]; then
			log "WARNING" "Only $count/$EXPECTED_NODES nodes running, at least one sensor is down: $(echo $nodes)"
		elif [ -n "$LAST_COUNT" ]; then
			log "INFO" "$count/$EXPECTED_NODES nodes running"
		fi
		LAST_COUNT="$count"
	fi
}

# Boucle de vérification tant que ros2 launch est en vie
log "INFO" "Cyclosafe launch config running (record=$RECORD_OPTION, expected nodes=$EXPECTED_NODES)"
while kill -0 $LAUNCH_PID 2>/dev/null; do
	sleep "$CHECK_INTERVAL"
	check_nodes
done

# A requested stop goes through cleanup(): getting here means ros2 launch died
wait $LAUNCH_PID || true
log "ERROR" "ros2 launch stopped unexpectedly"
exit 1
