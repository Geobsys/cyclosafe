# Changelog

## [Unreleased]

### Added

- **INSTALLATION**
  - install.sh: added `--image` option to prepare an SD card image from a chroot
  - configure_eeprom.sh: checks and configures the EEPROM, once per device
  - cyclosafe-firstboot.service: creates the SSH keys at the first boot of an image
  - set_hostname.sh: with an image, gives its own name to each device
  - data_partition.sh: with an image, creates a separate partition for the records at the first boot
  - readonly.sh: with an image, the system partition is read-only from the second boot. The records, the logs and the clock are kept on the partition of the records
  - setup_services.sh: the system logs are kept after a reboot (30MB at most)
  - setup_services.sh: installs `fake-hwclock`, to keep the records in order when there is no GPS fix
- display.py: the screen has its own cyclosafe-display.service, separated from the battery monitoring
- wifi.sh: 3 short presses on the button turn on a Wi-Fi access point, with its password on the screen. It can then join another network
- gauge_setup.py: configures and calibrates the battery gauge, once per board

### Modified

- **the Wi-Fi is off at each boot**, unless `WIFI_AT_BOOT=1` in .env
- ROS is installed with the `ros-base` variant instead of `desktop`
- core/setup/.env is not tracked by git anymore: it is created from .env.template by install.sh and setup_services.sh, which also add the missing variables to an existing one
- install.sh runs in a single pass, the reboot is only needed at the end
- setup_services.sh installs the unit files of `core/setup/systemd` instead of its own copies, and replaces the installed ones. Local changes must be made with `systemctl edit`
- **ENCRYPTION**
  - bags are now encrypted with [age](https://age-encryption.org), by the new cyclosafe-encryptor.service instead of a ROS node
  - unencrypted bags left by a power cut are encrypted after the next boot
  - corrupted files are detected when decrypting
  - `$PUBLIC_KEY_PATH` refers to a list of public keys (recipients.txt), the existing RSA key is still used
- encrypted records are compressed inside of the mcap files
- bag_converter.py: the JPEG images are exported as recorded, without being encoded again
- gpx_exporter.py: uses the GPS time instead of the clock of the raspberry, when available
- gpio.py, gpio.sh and gpiod.service, which only monitor the battery now, are renamed to battery.py, battery.sh and cyclosafe-battery.service. setup_services.sh removes the old service
- the battery gauge and the screen use the I2C bus 6 (GPIO0 and GPIO1), as wired on the CM4 board, instead of 1
- the camera (IMX477) is declared in config.txt, as it is not detected automatically on the CM4 board. On a device already installed, add the lines by hand
- the button is handled by the new cyclosafe-button.service instead of gpio.py, with the key events of the kernel (`gpio-shutdown` overlay): a press of 1s shuts down. If this service does not work, systemd-logind shuts down after 5s. On a device already installed, run install.sh and setup_services.sh again then reboot
- cyclosafe.launch.py
  - the `log_level` argument was ignored, it now applies to every sensor without its own `log_level`
  - fails if the `config` file does not exist, instead of using the default one
  - the recorder has 20s instead of 5s to close the last bag
  - the sensors config is saved in each record, as `config.py`
- gps node: an unexpected report from gpsd is ignored, instead of reconnecting after 10s
- Sensor: a ColorRGBA `color`, or `port=None` without `port_hint`, no longer raise an AttributeError
- the `frame_id` of the GPS and camera messages is set to `gps` and `camera`, instead of being empty
- .env: added `$CYCLOSAFE_CONFIG`, path to the sensors config used by cyclosafed.service instead of the default config.py

### Removed

- decryptor.py and the `.mcap.enc` format
- sd_flash.sh, replaced by Raspberry Pi Imager
- design/: 3D models of the case, PCB of the old board (Raspberry Pi 4B) and BOM
- camera_webcam node, obsolete
- ASerialSensor class, not used anymore
- `start_time` parameter of the nodes, not used anymore
- .env: `$GPS_SERIAL_PORT` and `$GPS_BAUDRATE`, now set in core/setup/gpsd/gpsd.default
- .env: `$SCRIPTS_PATH`, replaced by `$CYCLOSAFE_WORKSPACE/scripts`
- .env: `$EXPECTED_NODES`, now deduced from the enabled sensors of the config
- .env: `$SHUTDOWN_DELAY`, replaced by a fixed 30s timeout in cyclosafed.service. gpio.sh lets systemd stop the services

## [1.2.0] - 2025-08-19

### Added

- **ENCRYPTION**
  - encryptor node to compress and encrypt ros bag as they are created
  - encryptor node use AES algorithm, the key is encrypted with an RSA public key.
    - the only way to decrypt the AES key is to have to RSA private key
- core/.env : `$ENCRYPTION` environment variable can be defined to 1 to enable encryption
- import_recordings : added verbose option to enable `INFO` log level (default is set to WARNING)
- launch_wrapper.sh: `$EXPECTED_NODE` is now defined by an env variable.
- camera_node : added `no_compression` to disable jpeg compression when saving images
- bag_converter.py : updated script to export non-compressed images

### Modified

- cyclosafe.launch.py:
  - if `$ENCRYPTION=1` :
    - rosbag recorder is launched withtout compression
    - encryptor node is launched
  - else
    - rosbag recorder is launched with compression
    - encryptor node is not launched*
- launch_wrapper.sh :
  - adapted `$EXPECTED_NODE` calculation to handle the encryptor node
- .env: `$SHUTDOWN_DELAY` default value increased to 10s in order for the encryptor node to finish its encryptions
- scripts/csv_importer : adapted scripts to be more efficient, simplified module imports
- core/launch_wrapper.sh : number of node is now checked twice
- gpio.py : removed pigpiod dependancy and now use gpiozero
- package.json : changed python3-pigpio to python3-gpiozero
- gpio.sh : SHUTDOWN_DELAY is now a maximum timeout, and the system can stop quicker if cyclosafed.service has exited cleanly.

### Fixed

- core/gpio.sh : last warning check to log when shutdown while cyclosafed.service still active was targetting wrong service name
- issue with pigpiod :  the stop button was randomly not working

## [1.1.1] - 2025-08-14

### Added
- cyclosafe_viewer : implementd invert_lidar argument to use another urdf model where both lidar transformation are inverted , in case lidar connections are wrong
- various readme : uml modl + simplified node schematic added

### Modified
- design/ : updated BOM

## [1.1.0] - 2025-08-08
### Added
- CHANGELOG.md file
- CONTRIBUTORS.md file
- viewer/cyclosafe_player: visualize gps trace on map widget + live position + gps data curve and live output
- scripts/import_recording: env check in import_recording script
- viewer/dependancies: python3-rich to ROS env (viewer/cyclosafe_viewer/package.json)
- README: section mentionning context of the project
- README: section expliciting what material is concerned by the new CeCILL-B license
- added 3 csv script exporter files in scripts/
- added automatic csv conversion to import_recording script

### Modified
- License CeCILL updated to CeCILL-B (from GPL to BSD) in order to make the project easier to redistribute
- README: 
  - updated project description 
  - translated main page to english
  - new name for the repo to be more exhaustive
- core/gpio.py: changed shutdown button max latency from 0.5s to 0.25s
- viewer/cyclosafe_player: updated image preview
- scripts/README: added recommendation to install cyclosafe env from viewer/README
- core/README : added reference to ROS2.md

### Fix
- cyclosafe_player:
  - missing python3-pyqt5.qtwebengine dependancy in package.json
  - nan check for angle_min, angle_max and angle_increment in lidar message
- core/scripts/gpio.py : missing import pigpio (removed in a previous commit for no reason), missing import sys (non fatal) + intercept exception related to i2c to ensure the script won't crash

## [1.0.0] - 2025-08-06
### Added
- Initial version of repo associated with a compressed firmware image. 
