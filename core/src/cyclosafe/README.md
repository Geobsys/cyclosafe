# cyclosafe package

Package python central du projet.

Contient :
- l'ensemble des noeuds de capteur écrits en python, à savoir :
	- [**noeud gps**](#gpspy) publiant des *gps_msgs/msg/GPSFix*
	- [**noeud caméra**](#camera_pipy) publiant des *sensor_msgs/msg/CompressedImage* sur le topic ***
- l'implémentation de classes utilisées par des noeuds ou d'autres packages :
	- [**ASerialSensor**](#aserialsensor) : modèle de noeud générique parsant des données envoyées via serial
	- [**ACamera**](#acamera) : modèle de noeud caméra0
- la [**launch description**](#launch-description) permettant de lancer l'ensemble des noeuds ensembles.

# Noeuds executables

Chacun de ces noeuds peut-être executé independemment avec :

~~~
ros2 run cyclosafe [executable_sans_extension]
~~~

Pour lancer un noeud en précisant des paramètres :
~~~
ros2 run cyclosafe [executable] --ros-args [-p name1:=value -p name2:=value] [--log-level debug]
~~~

Pour débugger (si on utilise les fonctions debug de ROS) :
~~~
ros2 run cyclosafe [executable] --ros-args --log-level debug
~~~

Pour ajouter un namespace à l'executable (exemple: publier sur /lidar1/range au lieu de /range) :
~~~
ros2 run cyclosafe [executable] --ros-args -r __ns:=/lidar1
~~~

## gps.py

Client **gpsd**. Le port série du GPS est lu exclusivement par gpsd (qui fournit aussi l'heure système via chrony, voir [**services systemd**](../../setup/systemd/README.md#synchronisation-de-lheure-gpsd--chrony)). Le port et le baudrate sont donc définis par `GPS_SERIAL_PORT` et `GPS_BAUDRATE` dans le fichier **.env**, et non par des paramètres du noeud.

Lit les rapports **TPV** et **SKY** de gpsd pour publier les informations suivantes sous forme de *gps_msgs/msg/GPSFix* sur le topic **/gps**:

- **status** : `STATUS_FIX` si fix 2D/3D, `STATUS_NO_FIX` sinon. Contient également les satellites visibles et utilisés
- **latitude/longitude**: en format décimal (NaN sans fix)
- **altitude**: hauteur en mètres au-dessus de l'ellipsoïde WGS84 (NaN sans fix 3D)
- **hdop/pdop** (0 si inconnu)
- **speed**: en mètres/s
- **track**: direction en degrés par rapport au nord
- **climb**: vitesse verticale en mètres/s
- **err_horz/err_vert/err_speed**: incertitudes estimées par gpsd
- **time**: heure GPS, en secondes depuis l'epoch (0 si inconnue). L'écart avec **header.stamp** (heure système) permet de corriger l'heure d'un enregistrement démarré avant la synchronisation. Il inclut le délai de transmission du port série

Un message est publié à chaque rapport **TPV** reçu : la fréquence est celle du module GPS. Si le GPS ne répond plus, rien n'est publié.

Si gpsd n'est pas joignable ou si la connexion est perdue, une nouvelle tentative est faite toutes les 10s.

**Détail de l'interface** :

~~~
ros2 interface show gps_msgs/msg/GPSFix
~~~

### Paramètres

> **host** : string
> - adresse de gpsd
> - **défaut** : *127.0.0.1*

> **gpsd_port** : string
> - port TCP de gpsd
> - **défaut** : *2947*

> **start_time** : float
> - peut-être précisée dans le cadre d'une launch description pour référencer tous les noeuds sur un même départ. Non utilisée dans les faits car les timestamp attribués aux messages ne prennent pas compte de cette valeur.
> - **défaut** : *0.0*
> - **unité** : secondes depuis l'epoch

### Example

~~~
ros2 run cyclosafe gps

ros2 topic echo /gps
~~~

## camera_pi.py

Hérite de ACamera.

Utilise **picamera2** pour capturer les images.

Utilise **opencv2** pour compresser les images en *JPEG*.

Noeud permettant de capturer et publier des images sous forme de *sensor_msgs/msg/CompressedImage* sur le topic **/images/compressed**.

La caméra est configurée en mode vidéo avec la configuration donnée en paramètre. Le format utilisé est RGB888.

> **resolution** : [int, int]
> - définit la résolution *[largeur, hauteur]* des images capturées.
> - **défaut** : *[800, 600]*
> - **unité** : px

> **interval** : float
> - interval auquel les images sont prises
> - **défaut** : *0.5*
> - **unité** : secondes

> **compression** : int
> - définit l'indice de qualité de la compression JPEG : 100 correspondant à la meilleure qualité.
> - **défaut** : *95*
> - **unité** : indice de 0 à 100

> **preview** : boolean
> - détermine si une preview de la caméra doit être activé au démarrage. Fonctionne seulement avec la console physique du raspberry et pas avec les pseudo-ttys (ssh, screen command, etc...).
> - **défaut** : False

> **start_time** : float
> - peut-être précisée dans le cadre d'une launch description pour référencer tous les noeuds sur un même départ. Utilisé par la fonction save_files de ACamera pour nommer les images sur un temps relatif au début de l'enregistrement.
> - **défaut** : *0.0*
> - **unité** : secondes depuis l'epoch

## camera_webcam.py (obsolete)

Hérite de ACamera.

Utilise **opencv2** pour capturer les images.

Utilise **opencv2** pour compresser les images en *JPEG*.

Noeud permettant de capturer des images sur une webcam traditionnelle (d'un laptop) et publier des images sous forme de *sensor_msgs/msg/CompressedImage* sur le topic **/images/compressed**.

L'origine de ce noeud était de faciliter les tests initiaux en testant la classe ACamera directement depuis l'host. 

Obsolete car :
- le **core** du projet n'est plus destiné à être installé sur l'host. 
- pas testé depuis un certain nombre de modifs sur la classe ACamera

> **resolution** : [int, int]
> - définit la résolution *[largeur, hauteur]* des images capturées.
> - **défaut** : *[800, 600]*
> - **unité** : px

> **interval** : float
> - interval auquel les images sont prises
> - **défaut** : *0.5*
> - **unité** : secondes

> **compression** : int
> - définit l'indice de qualité de la compression JPEG : 100 correspondant à la meilleure qualité.
> - **défaut** : *95*
> - **unité** : indice de 0 à 100

> **period** : float
> - interval auquel sont lues et parsées les données disponibles.
> - Seule la **dernière** donnée valide est prise en compte. Exemple : je lis des données envoyées à 10Hz sur un interval de 5Hz, j'aurais 5 données/secondes (et non pas 10 données réparties sur 5 lectures) et la distance lue correspondra toujours à **la distance la plus récente**.
> - **défaut** : *0.05*
> - **unité** : secondes

> **preview** : boolean
> - détermine si une preview de la caméra doit être activé au démarrage. Fonctionne seulement avec la console physique du raspberry et pas avec les pseudo-ttys (ssh, screen command, etc...).
> - **défaut** : False

> **start_time** : float
> - peut-être précisé dans le cadre d'une launch description pour référencer tous les noeuds sur un même départ. Utilisé par la fonction save_files de ACamera pour nommer les images sur un temps relatif au début de l'enregistrement.
> - **défaut** : *0.0*
> - **unité** : secondes depuis l'epoch

# Classes

## ASerialSensor

Fournit une base commune à tous les noeuds ayant pour fonctionnement de parser des données envoyées via une interface sériale.

### Méthodes abstraites

> **publish(self, data: Any)**
> - appelée lorsqu'une donnée complète a été parsée
> - doit construire et publier le message sur le topic correspondant
> - peut générer des exceptions

> **parse(self, data: Any) -> Any | None**
> - parse le contenu de self.buffer (qui contient la totalité des données sérielles lues jusqu'ici) afin d'en extraire une donnée pertinente.
> - retourne la donnée en question si elle est complète (self.buffer sera alors réinitialisé)
> - retourne None si aucune donnée n'a pu être parsée (self.buffer sera inchangé)
> - peut générer des exceptions

### Paramètres

- **port**
- **baud**
- **period**
- **start_time**
- **unit**

### Gestion des erreurs au runtime

Gère automatiquement les erreurs de parsing et/ou d'interface sériales.

Lorsque l'interface sériale n'est plus saine, la période de lecture est temporairement réglée sur 10s jusqu'à ce que la connexion soit rétablie.

Lors d'erreur lié au parsing, la période de lecture est temporairement réglée sur 3s jusqu'à la prochaine extraction de donnée complète.

Les logs du noeud peuvent être consultées afin de détecter les sources d'erreur.

## ACamera

Fournit une base commune à des noeuds caméras utilisant des librairies différentes pour capturer les images.

### Méthodes abstraites

> **init_camera(self)**
> - appelée à l'initialisation de la classe
> - générer des exceptions en cas d'erreur

> **capture(self) -> tuple[numpy.ndarray, rclpy.time.Time]**
> - prend une photo et la retourne sous forme d'un numpy array qui peut-être donné en paramètre à *cv2.imencode()*
> - pour les images en niveaux de gris, retourne un tableau 2D
> - pour les images en couleur, retourne un tableau 3D au format BGR
> - retourne également l'heure de capture de l'image, utilisée dans *header.stamp*. **camera_pi** la calcule à partir du *SensorTimestamp* fourni par la caméra
> - retourne *None* à la place de l'image en cas d'échec

### Paramètres

- **resolution**
- **interval**
- **compression**
- **preview**
- **start-time**

# Launch description

C'est le script responsable de la déclaration de l'ensemble des noeuds à lancer et de leur paramètres.

Voir la documentation associée aux launch descriptions sur ROS2 :

https://docs.ros.org/en/foxy/Tutorials/Intermediate/Launch/Creating-Launch-Files.html

Ou : https://roboticsbackend.com/ros2-launch-file-example/

## Usage

~~~
ros2 launch cyclosafe cyclosafe.launch.py record:=true encrypt:=false
~~~

## Paramètres

> **config** : str
> - défaut: **"""**
> - précise un chemin vers une config personnalisée à lancer
> - par défaut, utilise le fichier **config.py** situé dans le même dossier que la launch description.

> **record** : str
> - défaut: **"false""**
> - si **true**, le programme **rosbag record** sera lancé et l'ensemble des messages publiés par les noeuds seront enregistrés dans un rosbag compressé. Si `encrypt:=true`, la compression est faite à l'intérieur des fichiers `.mcap` (preset `zstd_fast`) : une fois déchiffrés, ils sont directement lisibles.

> **encrypt** : str
> - défaut: **"false"**
> - si **true**, les bags seront chiffrés par [**cyclosafe-encryptor.service**](../../setup/systemd/README.md#cyclosafe-encryptorservice), qui doit être actif. L'enregistrement doit se trouver dans **$CYCLOSAFE_RECORD**.
> - si **false**, un fichier `.no_encryption` est créé dans le dossier de l'enregistrement pour qu'il reste en clair.

> **out_path** : str
> - défaut: **""**
> - indique le répertoire d'enregistrement du dossier
> - si **""**,  le répertoire utilisé correspond à la variable d'environnement **$CYCLOSAFE_RECORD**
> - le nom du dossier contenant les enregistrement sera: ***out_path/YYYYMMDD-HHMMSS***

> **log_level** : str
> - défaut: **"info""**
> - permet d'indiquer le niveau de log pour l'ensemble des noeuds ROS. Peut-être surchargé par l'argument **log_level** de la classe Sensor
> - **Valeurs possibles**:
> 	- debug
> 	- info
> 	- warning
> 	- error
> 	- fatal

## Spécificités

La structure de [**cyclosafe.launch.py**](launch/cyclosafe.launch.py) n'est pas tout à fait standard dans la mesure où :
- Elle repose lourdement sur la déclaration préalable d'une liste globale de [**Sensor**](../cyclosafe_config/README.md#classe-sensor) importée depuis un fichier extérieur ([**config.py**](launch/config.py)).
  
  L'avantage est de centraliser tout ce qui peut varier d'un test à l'autre sur un seul fichier. On peut par exemple avoir un fichier **config1.py** et **config2.py** qui correspond à un certain prototype avec des capteurs spécifiques ou des paramètres différents.
  
  Si on veut ensuite visualiser les données prises par la **config1** et celle par la **config2**, on peut le faire simplement en précisant à **cyclosafe_viewer** la config adéquate.

- Elle utilise une **fonction opaque** pour résoudre la description au runtime.

  En effet l'essentiel de la description dépend des paramètres donnés ou du contenu du fichier [**config.py**](launch/config.py). Or une launch description correspondant en quelque sorte à une recette de lancement qui n'est pas paramètrable directement.

  L'utilisation de **OpaqueFunction()** permet de déclarer une fonction qui sera executé avec le contexte du runtime avant de de renvoyer la description définitive.

### Résumé des étapes de lancement

1. **Execution de la fonction opaque launch_setup()** avec le contexte (cad. les arguments transmis avec la commande **ros2 launch cyclosafe cyclosafe.launch.py [...args])**
2. **Résolution des arguments**
3. **Prise du start_time**, valeur qui sera transmise en paramètre à chacun des noeuds lancés
4. **Optionnel si l'argument record** est à **true** : 
      - lancement de l'enregistrement du rosbag avec `ros2 bag record`.
      - si `encrypt:=false` : création du fichier `.no_encryption`, pour que l'enregistrement ne soit pas chiffré.
5. **Lancement de chaque noeud** à partir de la liste des capteurs importée depuis **config.py**
   - les noeuds avec **enable=false** sont ignorés
   - **start_time** est transmis à chaque noeud
   - un délai est éventuellement ajouté en fonction de l'agument **delay**
   - le **log_level** associé au noeud est ajusté sur celui spécifique au noeud, ou à défaut celui de la config
6. La description finale est renvoyée pour être lancée





