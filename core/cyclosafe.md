# Résumé

A chaque capteur est associé un noeud ROS qui implémente éventuellement un driver et publie les mesures sur des topics dédiés.

Chaque noeud peut-être lancé indépendemment ou l'ensemble des noeuds sont lancés ensembles via la launch description [**cyclosafe.launch.py**](src/cyclosafe/README.md#launch-description)

- [Résumé](#résumé)
- [Schémas](#schémas)
	- [Schéma simplifié](#schéma-simplifié)
- [Structure](#structure)
	- [cyclosafe](#cyclosafe)
	- [cyclosafe\_config](#cyclosafe_config)
	- [rplidar\_ros](#rplidar_ros)


# Schémas

## Schéma simplifié

```mermaid
flowchart TD
	launch["cyclosafe.launch.py"]
	lidar1(["Noeud lidar 1"])
	lidar2(["Noeud lidar 2"])
	camera(["Noeud caméra"])
	gps(["Noeud GPS"])
	recorder["ros2 bag record"]
	mcap[("bag .mcap")]
	encryptor["cyclosafe-encryptor.service<br/>(hors ROS, si ENCRYPTION=1)"]
	age[("bag chiffré .mcap.age")]

	launch -->|démarre| lidar1 & lidar2 & camera & gps
	gpsd["gpsd"] -->|position, heure| gps
	lidar1 -->|"/lidar360_1/scan<br/>sensor_msgs/msg/LaserScan"| recorder
	lidar2 -->|"/lidar360_2/scan<br/>sensor_msgs/msg/LaserScan"| recorder
	camera -->|"/images/compressed<br/>sensor_msgs/msg/CompressedImage"| recorder
	gps -->|"/gps<br/>gps_msgs/msg/GPSFix"| recorder
	recorder -->|enregistre| mcap
	mcap --> encryptor -->|chiffre| age
```

> **cyclosafe.launch.py** démarre aussi l'enregistrement (`ros2 bag record`), sauf si l'espace disponible est insuffisant.

# Structure

## cyclosafe

[**src/cyclosafe/README.md**](src/cyclosafe/README.md)

Noeud central du projet.

Contient :
- l'ensemble des noeuds de capteur écrits en python, à savoir :
	- [**noeud gps**](src/cyclosafe/README.md#gpspy) publiant des *gps_msgs/msg/GPSFix*
	- [**noeud caméra**](src/cyclosafe/README.md#camera_pipy) publiant des *sensor_msgs/msg/CompressedImage* sur le topic ***
- l'implémentation de classes utilisées par des noeuds ou d'autres packages :
	- [**ASerialSensor**](src/cyclosafe/README.md#aserialsensor) : modèle de noeud générique parsant des données envoyées via serial
	- [**ACamera**](src/cyclosafe/README.md#acamera) : modèle de noeud caméra0
- la [**launch description**](src/cyclosafe/README.md#launch-description) permettant de lancer l'ensemble des noeuds ensembles.

## cyclosafe_config

[**src/cyclosafe_config/README.md**](src/cyclosafe_config/README.md)

Package python dont la seule fonction est d'exporter les classes `Sensor` et `SensorTypeEnum`, utiles à l'intégration d'un node dans une launch description, en permettant d'uniformiser la déclaration des paramètres à travers plusieurs launch description.

Ces classes sont également utilisées par l'environnement [**viewer/**](../viewer/README.md), raison pour laquelle elles sont isolées dans un package.

## rplidar_ros

[**src/rplidar_ros/README.md**](src/rplidar_ros/README.md)

Clone de https://github.com/CreedyNZ/rplidar_ros2

Implémente le driver du lidar rplidar-c1 et l'intègre à ROS2.
