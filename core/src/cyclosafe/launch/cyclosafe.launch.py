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


from launch import LaunchDescription
from ament_index_python.packages import get_package_share_directory
from launch.actions import DeclareLaunchArgument, OpaqueFunction, SetEnvironmentVariable, ExecuteProcess, TimerAction, Shutdown
from launch_ros.actions import Node
from launch.substitutions import TextSubstitution, LaunchConfiguration
import time
import os, shutil, sys
import importlib.util
from typing import List

package_dir = get_package_share_directory('cyclosafe')
launch_dir = os.path.join(package_dir, 'launch')
sys.path.insert(0, launch_dir)
from cyclosafe_config import Sensor

# Delay before restarting a sensor node that exited
RESPAWN_DELAY = 10.0

# Time given to the recorder to close the last bag after SIGINT, before SIGTERM then SIGKILL.
# The total must stay below TimeoutStopSec in cyclosafed.service
RECORDER_SIGTERM_TIMEOUT = '20'
RECORDER_SIGKILL_TIMEOUT = '5'

def str2bool(v):
    return v.lower() in ("yes", "true", "t", "1")

def import_sensors_list(config_path=None):
    if config_path:
        config_path = os.path.expanduser(config_path)
        # Never fall back on the default config: the wrong sensors would be recorded
        if not os.path.isfile(config_path):
            raise FileNotFoundError(f"Config file not found: {config_path}")
        module_name = os.path.basename(config_path).replace('.py', '')
        spec = importlib.util.spec_from_file_location(module_name, config_path)
        config_module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(config_module)
        return config_module.sensors_list
    else:
        # Import from default config.py
        from config import sensors_list
        return sensors_list

launch_args = [
    DeclareLaunchArgument('out_path', default_value=TextSubstitution(text=""), description="Path in which a data directory for this simulation will be created"),
    DeclareLaunchArgument('log_level', default_value=TextSubstitution(text="info"), description="Log level for all nodes"),
    DeclareLaunchArgument('record', default_value=TextSubstitution(text="false"), description="Capture every topic in a bag"),
    DeclareLaunchArgument('config', default_value=TextSubstitution(text=""), description="Optional path to a custom config file containing sensors_list"),
    DeclareLaunchArgument('encrypt', default_value=TextSubstitution(text="false"), description="Let cyclosafe-encryptor.service encrypt the bags"),
]

def setup_directory(parent_dir: str, time_start: float) -> str:
    if not parent_dir:
        parent_dir = os.getenv("CYCLOSAFE_RECORD", None)
        if parent_dir is None:
            raise Exception("CYCLOSAFE_RECORD env variable is not set, make sure to source cyclosafe workspace.")
    
    os.makedirs(parent_dir, exist_ok=True)
    
    path = os.path.join(parent_dir, time.strftime("%Y%m%d-%H%M%S", time.localtime(time_start)))

    while True:
        try:
            os.mkdir(path, 0o711)
            break
        except FileExistsError:
            path += "-2"

    latest_link = os.path.join(parent_dir, "latest")
    try:
        if os.path.islink(latest_link):
            os.unlink(latest_link)
        
        os.symlink(path, latest_link)
    except OSError as e:
        print(f"Warning: Could not create symlink: {e}")
    os.mkdir(os.path.join(path, "logs"), 0o755)
    return (path)

def save_config(config_path: str, record_path: str):
    """Keep the config with the record, to know later how the data was acquired"""
    if config_path:
        config_path = os.path.expanduser(config_path)
    else:
        config_path = os.path.join(launch_dir, 'config.py')
    try:
        shutil.copyfile(config_path, os.path.join(record_path, 'config.py'))
    except OSError as e:
        # Not a reason to lose the record
        print(f"Warning: Could not save the config in the record: {e}")

def launch_setup(context):
    parent_dir = LaunchConfiguration('out_path').perform(context)
    log_level = LaunchConfiguration('log_level').perform(context)
    record = str2bool(LaunchConfiguration('record').perform(context))
    config_path = LaunchConfiguration('config').perform(context)
    encrypt = str2bool(LaunchConfiguration('encrypt').perform(context))
    time_start = time.time()
    print(f"Simulation start time = {time_start}")

    sensors_list: List[Sensor] = import_sensors_list(config_path)

    ld = []
    if record:
        path = setup_directory(parent_dir, time_start)
        save_config(config_path, path)
        if not encrypt:
            # Tells cyclosafe-encryptor.service to leave this record as it is
            open(os.path.join(path, ".no_encryption"), "w").close()
        elif os.path.realpath(os.path.dirname(path)) != os.path.realpath(os.getenv("CYCLOSAFE_RECORD", "")):
            print(f"Warning: {path} is outside of CYCLOSAFE_RECORD, its bags will NOT be encrypted")
        ld.append(SetEnvironmentVariable(name='ROS_LOG_DIR', value=os.path.join(path, "logs")))
        if encrypt:
            # Compression is done inside of the mcap files: they can be read as is once decrypted
            compression = ['--storage-preset-profile', 'zstd_fast']
        else:
            compression = ['--compression-mode', 'file', '--compression-format', 'zstd']
        ld.append(ExecuteProcess(
            cmd=['ros2', 'bag', 'record', '-a', '-b', '50000000', *compression, '-o', os.path.join(path, "bag")],
            output='screen',
            sigterm_timeout=RECORDER_SIGTERM_TIMEOUT,
            sigkill_timeout=RECORDER_SIGKILL_TIMEOUT,
            # Never keep running without recording: everything is restarted by systemd
            on_exit=Shutdown(reason='the recorder exited')
        ))
    for sensor in sensors_list:
        if not sensor.enable:
            continue
        if sensor.port is None:
            print(f"Warning: port not found, sensor {sensor.topic} is not started")
            continue
        node = Node(
            package=sensor.package,
            executable=sensor.executable,
            namespace=sensor.namespace,
            output='screen',
            emulate_tty=True,
            parameters=sensor.parameters,
            # A failing sensor is restarted alone, without interrupting the others
            respawn=True,
            respawn_delay=RESPAWN_DELAY,
            arguments=['--ros-args', '--log-level', log_level if sensor.log_level is None else sensor.log_level],
        )
        if sensor.delay is not None:
            ld.append(TimerAction(period=sensor.delay, actions=[node]))
        else:
            ld.append(node)
    return ld

def generate_launch_description():
    opfunc = OpaqueFunction(function = launch_setup)
    ld = LaunchDescription(launch_args)

    ld.add_action(opfunc)
    return ld
