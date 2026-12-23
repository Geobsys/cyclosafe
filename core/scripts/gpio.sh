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


LOG_DIR="$CYCLOSAFE_LOGS"
LOG_FILE="$CYCLOSAFE_LOGS/cyclosafe.log"
SCRIPT_DIR="$SCRIPTS_PATH"
PYTHON_SCRIPT="gpio.py"

echo $LOG_DIR $CYCLOSAFE_LOGS

mkdir -p "$LOG_DIR"
touch "$LOG_FILE"
chmod 777 $LOG_FILE
chmod 777 $LOG_DIR

# Fonction de logging avec niveau de gravité
log() {
	local level="$1"
	local message="$2"
	echo "$(date '+%Y-%m-%d %H:%M:%S') - [$level] $message" | tee -a "$LOG_FILE"
}

log "INFO" "Powered on"

cd $SCRIPT_DIR
export PYTHONPATH=$SCRIPT_DIR:$PYTHONPATH
export LOW_STORAGE_TRESHOLD=$LOW_STORAGE_TRESHOLD

# The shutdown button depends on this script: restart it forever if it crashes,
# and never stop the recording for any other reason than a shutdown request.
while true; do
	python3 "$PYTHON_SCRIPT"
	EXIT_CODE="$?"

	if [ $EXIT_CODE -eq 255 ]; then
		log "INFO" "Shutdown triggered by button"
		break
	elif [ $EXIT_CODE -eq 254 ]; then
		log "INFO" "Shutdown triggered by low battery"
		break
	fi
	log "ERROR" "$PYTHON_SCRIPT stopped unexpectedly (exit code $EXIT_CODE), restarting"
	sleep 2
done

log "INFO" "Shutting down system"

# systemd stops cyclosafed properly, then waits for the last bag to be encrypted.
# The delays are bounded by the TimeoutStopSec of the services.
if ! shutdown -h now; then
	log "ERROR" "Normal shutdown failed, forcing it"
	# A forced poweroff does not stop the services properly
	systemctl stop cyclosafed.service
	systemctl poweroff --force
fi
