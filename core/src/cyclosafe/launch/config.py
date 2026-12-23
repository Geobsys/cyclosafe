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


from typing import List, Any
from std_msgs.msg import ColorRGBA
import os
from enum import IntEnum
from cyclosafe_config import Sensor, SensorTypeEnum

# Wiring of all the sensors: see core/setup/README.md. The port of the GPS is not set here, but in
# core/setup/gpsd/gpsd.default: gpsd also gives the time to the system, and must work without ROS.
sensors_list = [
	Sensor(
		enable=True,
		type=SensorTypeEnum.CameraSensor,
		package="cyclosafe",
		executable="camera_pi",
		namespace="",
		description="camera node",
		port="",
		topic="images/compressed",
		color=None,
		parameters=[{'resolution': [2028, 1520],
            'interval': 0.5,
            'compression': 60,
            'preview': False,
        }],
	),
	Sensor(
		enable=True,
		type=SensorTypeEnum.GPSSensor,
		package="cyclosafe",
		executable="gps",
		namespace="",
		description="gps node (gpsd client, serial port set in setup/gpsd/gpsd.default)",
		port="",
		transform=None,
		topic="gps",
		color=None,
		parameters=[],
	),
	Sensor(
		type=SensorTypeEnum.Lidar360Sensor,
		package="rplidar_ros",
		executable="rplidar_node",
		namespace="lidar360_1",
		description="360° lidar",
		port='/dev/ttyAMA3',
		topic="scan",
		color=None,
		parameters=[{'channel_type': 'serial',
						'serial_port': '/dev/ttyAMA3',
						'serial_baudrate': 460800,
						'frame_id': 'laser1',
						'inverted': False,
						'angle_compensate': False,
						'scan_mode': 'Standard',
						}],
	),
	Sensor(
		type=SensorTypeEnum.Lidar360Sensor,
		package="rplidar_ros",
		executable="rplidar_node",
		namespace="lidar360_2",
		description="360° lidar",
		port='/dev/ttyAMA5',
		topic="scan",
		color=None,
		parameters=[{'channel_type': 'serial',
						'serial_port': '/dev/ttyAMA5',
						'serial_baudrate': 460800,
						'frame_id': 'laser2',
						'inverted': False,
						'angle_compensate': False,
						'scan_mode': 'Standard',
						}],
	),
]