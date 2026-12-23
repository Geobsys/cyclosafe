# Services systemd

Ce dossier contient des templates de configuration pour les différents services utilisés par cyclosafe.

**Important**: pour une installation vierge, préférez l'utilisation du script setup_services.sh qui ajuste plus finement les paramètres en fonction des varaibles d'environnement configurées. Les fichiers de configuration seront automatiquement créés et installés.

Ces services utilisent à chaque démarrage le fichier d'environnement .env du workspace de cyclosafe.

> Une fois configurés, chacun peut-être personnalisé au chemin suivant: ***/etc/systemd/system/[nom_du_service.service]***
> 
> Pour prendre en compte une modification:
> 
> sudo systemctl daemon-reload
>
> sudo systemctl restart [nom_du_service.service]

## cyclosafed.service

C'est le service responsable de lancer la launch description principale de cyclosafe. Voir [**cyclosafe.launch.py**](../../src/cyclosafe/README.md#launch-description)

S'il est activé (**sudo systemctl enable cyclosafed.service**), les mesures sont prises dès le démarrage du raspberry.

Il lance le script [`launch_wrapper.sh`](../../scripts/launch_wrapper.sh). Il s'agit d'un wrapper pour sourcer l'environnement ROS et executer la commande `ros2 launch cyclosafe cyclosafe.launch.py record:=true`.

> **Note** : ce service est dépendant du bon fonctionnement de [**gpiod.service**](#gpiodservice). Il démarre après [**gpsd.service et chrony.service**](#synchronisation-de-lheure-gpsd--chrony) et attend jusqu'à ~2 min (`chronyc waitsync`) que l'heure soit synchronisée par le GPS avant de lancer les mesures. Sans fix GPS dans ce délai, les mesures démarrent quand même.

> Si l'enregistrement (`ros2 bag record`) ou l'encryptor s'arrête, le service est relancé, sans limite du nombre d'essais. Un capteur en panne est relancé seul, sans interrompre les autres.

### Fermeture : SIGINT

Le signal utilisé pour la fermeture (**SIGINT**) est primordiale car il définit la façon dont la prise de mesure s'arrête.

En cas d'enregistrement des données (**record:=true**), il est essentiel que le programme rosbag puisse terminer de vider son cache et d'écrire le fichier ***metadata.yaml***.

Lors d'une fermeture brutale causée par un timeout de la procédure d'arrêt (délai ***TimeoutStopSec=6*** atteint) ou d'une coupure d'alimentation, il faut s'attendre à :
- le dernier fichier .mcap (celui en cours d'écritureau moment de l'arrêt) ne sera pas compressé (.mcap au lieu .mcap.zstd)
- une corruption possible du fichier .mcap en cours d'écriture (vérifiable avec **ros2 bag info ***chemin_du_dossier_bag*****)
- une absence du fichier **metadata.yaml** contenant les métadonnées sur le bag et référencant l'ensemble des différentes fichiers .mcap (compressés ou non). Après avoir décompresser l'ensemble des bags en .zstd, celui-ci peut-être reconstruit à l'aide de **ros2 bag reindex ***chemin_du_dossier_bag*****.

> Note: Le [**script d'import des enregistrements**](../../../scripts/README.md#réparation-des-corruptions) inclue une fonction permettant de réparer automatiquement les corruptions listées ci-dessus.

### Valeurs paramètrables

**SHUTDOWN_DELAY** : ajuste le temps imparti à l'arrêt normal du service avant de lui envoyer un **SIGTERM** ou un **SIGKILL** (causant une probable corruption de données). ***TimeoutStopSec*** étant défini à **SHUTDOWN_DELAY + 1**.

**CYCLOSAFE_RECORD** : définit le répertoire où les enregistrements sont sauvegardés

## gpiod.service

Service démarrant le script [**gpio.sh**](../../scripts/README#gpiosh).

Il est crucial que ce service démarre correctement car le script est responsable :

- du monitoring du bouton d'extinction
- de l'affichage sur l'écran OLED
- du monitoring de la tension de la batterie
- du monitoring de l'espace restant sur la carte SD
- de l'arrêt propre de cyclosafed.service

## Watchdog matériel

Si le système est complètement figé (noyau ou systemd), le bouton d'extinction ne peut plus fonctionner. Le watchdog matériel du raspberry redémarre alors la carte au bout de 15s. Configuration dans ***/etc/systemd/system.conf.d/90-cyclosafe-watchdog.conf*** (copie de [**cyclosafe-watchdog.conf**](cyclosafe-watchdog.conf)), installée par `setup_services.sh`.

> Il s'agit d'un redémarrage et non d'une extinction. Les mesures reprennent ensuite si **cyclosafed.service** est activé au démarrage. Le fichier .mcap en cours d'écriture peut être corrompu.

Vérifier que le watchdog est actif :

~~~
systemctl show -p RuntimeWatchdogUSec   # doit afficher 15s
sudo wdctl                              # état du watchdog matériel
~~~

## Synchronisation de l'heure (gpsd + chrony)

Le raspberry n'ayant pas de RTC, l'heure système au démarrage est celle du dernier arrêt (`fake-hwclock`). Elle est corrigée à partir du GPS par deux services système (paquets Debian), configurés par `setup_services.sh` :

- **gpsd.service** : seul processus lisant le port série du GPS (`GPS_SERIAL_PORT`, `GPS_BAUDRATE`). Configuration dans ***/etc/default/gpsd*** (`-n` : lecture sans attendre de client, `-b` : lecture seule, la configuration du module GPS n'est jamais modifiée). Il transmet l'heure à chrony et les positions au [**noeud gps**](../../src/cyclosafe/README.md#gpspy).
- **chrony.service** : discipline l'horloge système. Configuration dans ***/etc/chrony/conf.d/cyclosafe-gps.conf*** (copie de [**chrony/cyclosafe-gps.conf**](../chrony/cyclosafe-gps.conf)) :
	- **NMEA** : heure transmise par gpsd, donne la seconde exacte
	- **PPS** : impulsion du GPS sur la GPIO18 (`/dev/pps0`), donne le début exact de chaque seconde (précision de l'ordre de la microseconde)
	- `makestep 1 -1` dans ***/etc/chrony/chrony.conf*** : l'heure est corrigée d'un coup dès que l'écart dépasse 1s, y compris si le fix GPS arrive après le début d'un enregistrement (un saut d'horloge est alors présent dans le bag).

Vérifier l'état de la synchronisation :

~~~
chronyc sources -v   # PPS doit être marqué '*' une fois synchronisé
chronyc tracking
gpsmon               # ou cgps, pour visualiser les données reçues par gpsd
ppstest /dev/pps0    # vérifie la réception des impulsions PPS
~~~
