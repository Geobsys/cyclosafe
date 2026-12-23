#!/usr/bin/env python3
# Created on Wed Dec 23 2026
# Updated on Wed Dec 23 2026
#
# This file is part of Cyclosafe
# Copyright (c) 2025 Nicolas Pirard @Anvently
#
# This software is governed by the CeCILL license under French law and
# abiding by the rules of distribution of free software. You can use,
# modify and/or redistribute the software under the terms of the CeCILL
# license as circulated by CEA, CNRS and INRIA at:
# https://cecill.info/licences/Licence_CeCILL-B_V1-en.html

"""
Prints the number of enabled sensors of a config file (default: the one of the cyclosafe package).
Used by launch_wrapper.sh to know how many nodes should be running.

A sensor whose port is not found is counted too: its absence must be reported.
"""

import os
import runpy
import sys

from ament_index_python.packages import get_package_share_directory


def main():
	if len(sys.argv) > 1:
		path = sys.argv[1]
	else:
		path = os.path.join(get_package_share_directory('cyclosafe'), 'launch', 'config.py')
	sensors_list = runpy.run_path(path)['sensors_list']
	print(sum(1 for sensor in sensors_list if sensor.enable))


if __name__ == '__main__':
	main()
