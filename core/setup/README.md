# Scripts d'installation et de configuration de l'environnement

Ce dossier contient :

- les scripts d'installation de l'environnement de travail :
	- [**ros_install.sh**](#ros_installsh)
	- [**install.sh**](#installsh)
	- [**systemd/setup_services.sh**](#systemdsetup_servicessh)
	- [**configure_eeprom.sh**](#configure_eepromsh)
	- [**ip_config.sh**](#ip_configsh)
- le fichier [**.env**](#env) définissant les variables d'environnement nécessaires au projet.
- les fichiers [**config.txt**](#configtxt) et [**cmdline.txt**](#cmdlinetxt) indiquant les modifications à faire sur la partition boot pour activer/désactiver les différentes interfaces hardware
- le fichier [**.bashrc**](#bahrc) permettant de sourcer l'environnement cyclosafe

# Usage

Dans la plupart des cas vous pouvez simplement lancer le script **install.sh**.

~~~
chmod +x ./install.sh
./install.sh
~~~

Si vous souhaitez seuelement installer ROS, lancez le script **ros_install.sh**.

~~~
./ros_install.sh
~~~

Si vous souhaitez seulement mettre en place les services systemd, lancez le script **systemd/setup_services.sh**

~~~
./systemd/setup_services.sh
~~~

## Scripts d'installation

L'objectif de ces différents scripts est de faciliter et d'automatiser l'installation de toutes les dépendances et l'environnement nécessaires.

### install.sh

Peut-être lancé à partir d'une installation vierge ou partielle.

- si besoin, modifie les fichiers /boot/firmware/config.txt et /boot/firmware/cmdline.txt afin d'activer les overlays nécessaires au projet et de désactiver l'ipv6.
- si besoin, règle l'EEPROM avec [**configure_eeprom.sh**](#configure_eepromsh)
- lance ros_install.sh si ROS n'est pas installé
- installe les dépendances des packages présents dans le workspace de cyclosafe
- build les packages présents dans le workspace de cyclosafe
- configure et activent les services systemd s'ils ne sont pas déjà activés

L'installation se fait en une seule fois. Si les fichiers de boot ont été modifiés, un redémarrage est demandé à la fin et les services ne démarrent qu'à ce moment là.

#### Préparer une image SD : `install.sh --image`

L'installation est séparée en trois étapes :

| Étape | Quand | Script |
|---|---|---|
| Préparation de l'image | une fois par version, dans un chroot | `install.sh --image` |
| Premier démarrage | une fois par carte SD, automatiquement | [**cyclosafe-firstboot.service**](systemd/README.md#cyclosafe-firstbootservice) |
| Atelier | une fois par raspberry, avant expédition | [**configure_eeprom.sh**](#configure_eepromsh) |

Avec `--image`, le script n'accède pas au matériel, ne démarre aucun service et ne pose aucune question. Par rapport à une installation normale :

- la moindre dépendance manquante ou erreur de compilation arrête le script avec un code d'erreur
- **cyclosafed.service** est activé : les mesures commencent dès le premier démarrage
- le `machine-id` et les clés SSH sont effacés, pour être recréés sur chaque carte
- chaque raspberry prend son propre nom, par exemple `cyclosafe-cd3f2a` (voir [**cyclosafe-hostname.service**](systemd/README.md#cyclosafe-hostnameservice))
- une partition séparée est créée pour les enregistrements au premier démarrage de chaque carte (voir [**cyclosafe-data-partition.service**](systemd/README.md#cyclosafe-data-partitionservice))
- le système est en lecture seule à partir du deuxième démarrage : pour le modifier, voir [**cyclosafe-readonly.service**](systemd/README.md#cyclosafe-readonlyservice)

À lancer dans un système Raspberry Pi OS Trixie 64 bits (chroot arm64), avec l'utilisateur `cyclosafe`, qui doit pouvoir utiliser `sudo` sans mot de passe. Le repo doit se trouver dans ***/home/cyclosafe/cyclosafe***, comme indiqué dans [**.env**](#env).

~~~
sudo -u cyclosafe /home/cyclosafe/cyclosafe/core/setup/install.sh --image
~~~

### ros_install.sh

Basé sur ce repo : https://github.com/Ar-Ray-code/rpi-bullseye-ros2

- Installe ROS2-jazzy pour debian trixie, depuis le dépôt apt [rospian](https://rospian.github.io/rospian-repo).
	> La variante **ros-base** est installée par défaut, sans les outils graphiques (RViz, rqt), qui sont utilisés sur le PC. Pour les avoir aussi sur le raspberry : `ROS_VARIANT=desktop ./ros_install.sh`
- Rétrograde **empy** à la version *3.3.4* afin d'éviter une erreur de compabilité avec des dépendances de ROS.
- Installe des dépendances manquantes au paquet .deb
- Initialise et mets à jour la base de données rosdep permettant de référencer des dépendances spécifiques à ROS
- Installe un ensemble d'autres dépendances (voir le script pour les détails)

### systemd/setup_services.sh

Installe les services cyclosafe à partir des fichiers du dossier **systemd**, en remplaçant ceux déjà installés, puis les active (sauf cyclosafed, à activer manuellement). Configure également gpsd et chrony pour la synchronisation de l'heure par GPS (voir [**la page dédiée aux services**](systemd/README.md#synchronisation-de-lheure-gpsd--chrony)).

Voir [**la page dédiée aux services**](systemd/README) pour plus d'info.

### configure_eeprom.sh

Règle l'EEPROM (`POWER_OFF_ON_HALT=1` et `WAKE_ON_GPIO=0`) pour que le signal `RUN_PG`, qui commande l'alimentation des lidars et de la caméra, se coupe bien à l'extinction. Ne pas modifier ces valeurs. Pris en compte au redémarrage.

L'EEPROM se trouve sur le raspberry et non sur la carte SD : changer de carte ne la modifie pas.

~~~
./configure_eeprom.sh          # règle l'EEPROM si besoin
./configure_eeprom.sh --check  # vérifie seulement, retourne une erreur si elle n'est pas réglée
~~~

#### Sur un CM4

Chaque CM4 doit être réglé une seule fois, sur le raspberry démarré :

1. `./configure_eeprom.sh --write-cm4` prépare la mise à jour, sans rien écrire dans l'EEPROM
2. `sudo reboot` : l'EEPROM est écrite pendant le redémarrage. **Ne pas couper l'alimentation ni toucher au bouton** avant le retour du système
3. `./configure_eeprom.sh` doit afficher *EEPROM already configured*. Il efface aussi la mise à jour de la carte SD, qui sinon s'appliquerait à tout autre CM4 démarré avec cette carte

> Commencer par un seul CM4, et vérifier qu'il démarre, s'éteint et se rallume avant de faire les autres. Si l'alimentation est coupée pendant l'écriture, le CM4 peut ne plus démarrer : il faut alors le réparer avec rpiboot.

Si le script indique que le CM4 ne peut pas se mettre à jour seul (version antérieure à avril 2022 ou mises à jour désactivées), utiliser [**usbboot**](https://github.com/raspberrypi/usbboot) depuis un PC. La broche `nRPIBOOT` n'étant pas câblée sur la carte Cyclosafe, le CM4 doit être placé sur une autre carte, comme la *CM4 IO Board* :
1. noter la configuration actuelle, qui sera remplacée : `sudo rpi-eeprom-config`
2. dans ***recovery/boot.conf***, mettre `POWER_OFF_ON_HALT=1` et `WAKE_ON_GPIO=0`, puis lancer `./update-pieeprom.sh` depuis ce dossier
3. démarrer le CM4 en mode `nRPIBOOT`, relié en USB au PC, et lancer `sudo ./rpiboot -d recovery`

### ip_config.sh

Créer et active un profil réseau permettant de se connecter au raspberry depuis l'hôte.

Il s'agit d'un condensé de la configuration réseau à effectuer sur le raspberry.

Voir les [**instruction complètes**](../../network.md) pour plus de détails

## cmdline.txt

S'ajoute au fichier de configuration ***/boot/firmware/cmdline.txt*** (ce qui est fait automatiquement avec le script **install.sh**).

> **ipv6.disable=1** : Désactive ipv6 pour éviter des problèmes DNS lors du téléchargement de certains paquets (notamment en passant par le réseau de l'IGN)

> ***Note*** : si jamais le raspberry s'éteint tout seul à chaque démarrage et devient inaccessible, ouvrir la carte SD sur un ordinateur :
> - bouton d'extinction : supprimer la ligne `dtoverlay=gpio-shutdown,...` de ***config.txt***
> - batterie détectée comme vide : ajouter `systemd.mask=cyclosafe-battery.service` à la fin de la ligne de ***cmdline.txt***

## config.txt

S'ajoute au fichier de configuration ***/boot/firmware/config.txt*** (ce qui est fait automatiquement avec le script **install.sh**).

> **dtoverlay=i2c6,pins_0_1** : active le bus I2C 6 sur GPIO0 et GPIO1, utilisé par la jauge de batterie, le chargeur et l'écran OLED. Le bus 0, possible sur les mêmes broches, partage son contrôleur avec la caméra.

> **dtoverlay=pps-gpio,gpiopin=18** : expose l'impulsion PPS du GPS (GPIO18) sur `/dev/pps0`, utilisée par chrony

> **dtoverlay=uartN** : active les interfaces uart utilisées par cyclosafe (voir [**le câblage**](#câblage-des-capteurs))

> **dtoverlay=gpio-shutdown,gpio_pin=20,...** : bouton d'extinction. Le noyau transmet les appuis (`debounce=50` : filtre les rebonds, en ms) à [**button.py**](../scripts/README.md#buttonpy).

> **camera_auto_detect=0** et **dtoverlay=imx477** : déclare la caméra (HQ Camera, IMX477), non détectée automatiquement sur la carte CM4. Pour un autre capteur, remplacer `imx477` (`imx708`, `imx219`, `ov5647`, ...) et adapter la résolution dans [**config.py**](../src/cyclosafe/launch/config.py). Sur un raspberry déjà installé, ces lignes sont à ajouter à la main dans ***/boot/firmware/config.txt***.


### Câblage des capteurs

Ports série utilisés sur la carte actuelle (CM4) :

| Capteur | Activé dans **config.txt** | Broches (TX, RX) | Port | Port défini dans |
|---|---|---|---|---|
| Lidar 1 (`lidar360_1`) | `uart3` | GPIO4, GPIO5 | `/dev/ttyAMA3` | [**config.py**](../src/cyclosafe/launch/config.py) |
| GPS | `uart4` | GPIO8, GPIO9 | `/dev/ttyAMA4` | [**gpsd.default**](gpsd/gpsd.default) |
| Lidar 2 (`lidar360_2`) | `uart5` | GPIO12, GPIO13 | `/dev/ttyAMA5` | [**config.py**](../src/cyclosafe/launch/config.py) |

Le port du GPS n'est pas dans **config.py** car il est lu par gpsd, qui fournit aussi l'heure au système et doit fonctionner sans ROS.

Si le câblage change :
1. activer le port dans ***/boot/firmware/config.txt***, et dans [**config.txt**](config.txt) pour les prochaines installations
2. modifier le fichier de la dernière colonne (pour les lidars, `port` et `serial_port`)
3. pour le GPS, relancer **systemd/setup_services.sh**
4. redémarrer le raspberry

## .bashrc

Permet de sourcer dans un terminal l'environnement de cyclosafe, c'est à dire :
- ROS2 et ses utilitaires
- les noeuds ROS2 de cyclosafe
- le fichier **.env** contenant les variables d'environnement propres à cyclosafe
- des alias utiles :
	- **cy_core_build** : compile l'ensemble des packages (en respectant le repertoire d'installation) et source automatiquement les ajouts
		> `alias cy_core_build="cd $CYCLOSAFE_WORKSPACE; colcon build --symlink-install --parallel-workers=2; source ./setup/.bashrc; cd -"`
	- **cy_core_clean** : nettoie le workspace ROS de cyclosafe en repartant sur une installation vierge
		> `alias cy_core_clean="cd $CYCLOSAFE_WORKSPACE; rm -rf build/ install/ log/; source ./setup/.bashrc; cd -;"`

**Usage**:
`source ./.bashrc`

**Pour sourcer automatiquement l'environnement à l'ouverture d'un terminal** :
`echo "source ~/cyclosafe/core/setup/.bashrc" >> ~/.bashrc`

## .env

Définit l'ensemble des variables d'environnement utilisées par cyclosafe.

Ce fichier est propre à chaque raspberry et n'est pas suivi par git. Il est créé par **install.sh** ou **setup_services.sh** à partir de [**.env.template**](.env.template), qui contient les valeurs par défaut. S'il existe déjà, ses valeurs sont conservées et seules les variables manquantes sont ajoutées : après une mise à jour du repo, relancer **setup_services.sh**.

Pour le modifier avant l'installation : `cp .env.template .env`

Les modifications sont prises en compte au redémarrage du raspberry, sauf pour **CYCLOSAFE_RECORD**.

Les valeurs doivent être écrites en entier : systemd ne remplace pas les variables (`$HOME`, ...).

> **CYCLOSAFE_WORKSPACE** : répertoire où se trouve les dossiers principaux de cyclosafe (cad le sous-dossier **core** du repo)

> **CYCLOSAFE_RECORD** : répertoire où sauvegarder les enregistrement de données. Après l'avoir modifié, relancer **setup_services.sh**.

> **CYCLOSAFE_LOGS** : répertoire où sauvegarder les logs des différents scripts ([**battery.sh**](../scripts/README#batterysh) et [**launch_wrapper.sh**](../scripts/README#launch_wrappersh))

> **LOW_BATTERY_PERCENT** : pourcentage de batterie (valuer flottante de 0 à 1) en dessous duquel `LOW` est affiché à côté de la batterie sur l'écran

> **LOW_STORAGE_TRESHOLD** : espace de stockage (en MO) disponible en dessous duquel `FULL` est affiché sur l'écran et l'enregistrement n'est pas lancé.

> **ENCRYPTION** : `1` pour activer le chiffrement des bags par [**cyclosafe-encryptor.service**](systemd/README.md#cyclosafe-encryptorservice).

> **PUBLIC_KEY_PATH** : chemin vers le fichier des clés publiques utilisées pour chiffrer les bags ([**recipients.txt**](recipients.txt)).

> **CYCLOSAFE_CONFIG** : chemin absolu vers un fichier de configuration des capteurs, utilisé par **cyclosafed.service** à la place de [**config.py**](../src/cyclosafe/launch/config.py). Vide par défaut. Si le fichier n'existe pas, une erreur est ajoutée au log et **rien n'est enregistré**.

> **WIFI_AT_BOOT** : `0` (par défaut) coupe le Wi-Fi à chaque démarrage, il s'allume alors avec le bouton (voir [**wifi.sh**](../scripts/README.md#wifish)). `1` le laisse allumé.

> **WIFI_COUNTRY** : pays d'utilisation du Wi-Fi (`FR` par défaut), pris en compte par `setup_services.sh` s'il n'est pas déjà réglé.