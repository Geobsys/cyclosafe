# Services systemd

Ce dossier contient les fichiers des différents services utilisés par cyclosafe.

**Important** : ne pas copier ces fichiers à la main. Ils contiennent des marqueurs (`@USERNAME@`, `@ENV_FILE@`, `@CYCLOSAFE_RECORD@`), remplacés par `setup_services.sh` avec les valeurs du fichier .env lors de l'installation dans ***/etc/systemd/system/***.

Ces services utilisent à chaque démarrage le fichier d'environnement .env du workspace de cyclosafe.

> Après une modification d'un de ces fichiers ou de `CYCLOSAFE_RECORD`, relancer `./setup_services.sh` puis redémarrer le raspberry.
>
> `setup_services.sh` remplace les services installés : ne pas les modifier directement. Pour personnaliser un service sur un seul raspberry, utiliser une surcharge, qui est conservée :
>
> sudo systemctl edit [nom_du_service.service]
>
> sudo systemctl restart [nom_du_service.service]

## cyclosafed.service

C'est le service responsable de lancer la launch description principale de cyclosafe. Voir [**cyclosafe.launch.py**](../../src/cyclosafe/README.md#launch-description)

S'il est activé (**sudo systemctl enable cyclosafed.service**), les mesures sont prises dès le démarrage du raspberry.

Il lance le script [`launch_wrapper.sh`](../../scripts/launch_wrapper.sh). Il s'agit d'un wrapper pour sourcer l'environnement ROS et executer la commande `ros2 launch cyclosafe cyclosafe.launch.py record:=true`.

> **Note** : ce service lance aussi [**cyclosafe-battery.service**](#cyclosafe-batteryservice), mais continue de fonctionner si celui-ci s'arrête. Il démarre après [**gpsd.service et chrony.service**](#synchronisation-de-lheure-gpsd--chrony) et attend jusqu'à ~2 min (`chronyc waitsync`) que l'heure soit synchronisée par le GPS avant de lancer les mesures. Sans fix GPS dans ce délai, les mesures démarrent quand même.

> Si l'enregistrement (`ros2 bag record`) s'arrête, le service est relancé, sans limite du nombre d'essais. Un capteur en panne est relancé seul, sans interrompre les autres.

### Fermeture : SIGINT

Le signal utilisé pour la fermeture (**SIGINT**) est primordiale car il définit la façon dont la prise de mesure s'arrête.

En cas d'enregistrement des données (**record:=true**), il est essentiel que le programme rosbag puisse terminer de vider son cache et d'écrire le fichier ***metadata.yaml***.

Lors d'une fermeture brutale causée par un timeout de la procédure d'arrêt (délai ***TimeoutStopSec=30*** atteint) ou d'une coupure d'alimentation, il faut s'attendre à :
- le dernier fichier .mcap (celui en cours d'écritureau moment de l'arrêt) ne sera pas compressé (.mcap au lieu .mcap.zstd)
- une corruption possible du fichier .mcap en cours d'écriture (vérifiable avec **ros2 bag info ***chemin_du_dossier_bag*****)
- une absence du fichier **metadata.yaml** contenant les métadonnées sur le bag et référencant l'ensemble des différentes fichiers .mcap (compressés ou non). Après avoir décompresser l'ensemble des bags en .zstd, celui-ci peut-être reconstruit à l'aide de **ros2 bag reindex ***chemin_du_dossier_bag*****.

> Note: Le [**script d'import des enregistrements**](../../../scripts/README.md#réparation-des-corruptions) inclue une fonction permettant de réparer automatiquement les corruptions listées ci-dessus.

### Valeurs paramètrables

**CYCLOSAFE_RECORD** : définit le répertoire où les enregistrements sont sauvegardés. S'il se trouve sur une partition déclarée dans ***/etc/fstab***, **cyclosafed.service** et **cyclosafe-encryptor.service** ne démarrent pas tant qu'elle n'est pas montée (`RequiresMountsFor`). Le chemin est écrit dans les services à leur installation : relancer `setup_services.sh` s'il change.

## cyclosafe-battery.service

Service démarrant le script [**battery.sh**](../../scripts/README#batterysh).

Il est crucial que ce service démarre correctement car le script est responsable :

- du monitoring de la tension de la batterie
- de l'extinction du raspberry lorsque la batterie est vide, pendant laquelle systemd arrête proprement cyclosafed.service

## cyclosafe-encryptor.service

Lance le script [**encryptor.py**](../../scripts/encryptor.py), qui chiffre les bags avec [**age**](https://age-encryption.org) (`sudo apt install age`). Il est indépendant de ROS et de **cyclosafed.service** : s'il s'arrête, l'enregistrement continue et le service est relancé.

- parcourt tous les enregistrements de `CYCLOSAFE_RECORD` toutes les 5s. Un `.mcap` laissé en clair par une coupure d'alimentation est donc chiffré au démarrage suivant.
- un fichier est chiffré dès que plus aucun programme ne l'utilise : `bag_0.mcap` est remplacé par `bag_0.mcap.age`. L'original n'est supprimé qu'une fois le fichier chiffré écrit sur le disque.
- ignore les enregistrements contenant un fichier `.no_encryption` (créé avec `encrypt:=false`).
- à l'extinction, il est arrêté après **cyclosafed.service** et chiffre le dernier bag (60s au maximum).
- ne fait rien si `ENCRYPTION` est différent de `1`.

Les erreurs sont écrites dans ***$CYCLOSAFE_LOGS/cyclosafe.log***. **En cas d'erreur (age absent, clé invalide, disque plein), les bags restent en clair.**

> Les bags sont écrits en clair sur la carte SD avant d'être chiffrés. Le contenu des fichiers supprimés peut potentiellement être récupéré sur la carte.

### Clés

[**recipients.txt**](../recipients.txt) contient les clés publiques, une par ligne. N'importe laquelle des clés privées correspondantes permet de déchiffrer. Il contient par défaut la clé RSA du projet.

Pour ajouter une clé, par exemple de secours, sur un PC et **jamais sur le raspberry** :

~~~
age-keygen -o private_key.txt             # affiche la clé publique (age1...) à ajouter dans recipients.txt
age -p -o private_key.age private_key.txt # protège la clé privée par une passphrase
rm private_key.txt
~~~

Une clé ajoutée ne permet de lire que les enregistrements chiffrés après son ajout. **Si toutes les clés privées sont perdues, les enregistrements le sont aussi.**

## cyclosafe-display.service

Lance [**display.py**](../../scripts/README.md#displaypy), qui gère l'écran OLED. Il est séparé de **cyclosafe-battery.service** : une panne de l'écran n'empêche pas l'arrêt quand la batterie est vide.

## cyclosafe-button.service

Lance [**button.py**](../../scripts/README.md#buttonpy) : arrêt avec un appui de 1s, Wi-Fi avec 3 appuis courts. Il est séparé de **cyclosafe-battery.service** : une panne de l'écran ou de la jauge ne bloque pas le bouton.

Si ce service ne fonctionne plus, un appui de 5s éteint quand même proprement le raspberry, avec **systemd-logind**. Cette durée n'est pas réglable. Configuration dans ***/etc/systemd/logind.conf.d/90-cyclosafe.conf*** (copie de [**cyclosafe-logind.conf**](cyclosafe-logind.conf)).

## cyclosafe-wifi-boot.service

Coupe le Wi-Fi à chaque démarrage, avant NetworkManager, sauf si `WIFI_AT_BOOT=1`. Il s'allume ensuite avec le bouton, voir [**wifi.sh**](../../scripts/README.md#wifish).

## cyclosafe-firstboot.service

Installé uniquement dans une image SD (voir [**install.sh --image**](../README.md#préparer-une-image-sd--installsh---image)). Crée les clés SSH au premier démarrage, pour qu'elles soient différentes sur chaque carte. Ne fait rien si elles existent déjà.

## cyclosafe-data-partition.service

Installé uniquement dans une image SD. Au premier démarrage, lance [**data_partition.sh**](../../scripts/data_partition.sh) avant les autres services :

- agrandit la partition du système à 12 Go
- crée avec le reste de la carte SD une partition ext4 nommée `cyclosafe-data`, montée sur `CYCLOSAFE_RECORD` par ***/etc/fstab***

Remplir la carte avec des enregistrements ne peut ainsi pas bloquer le système. S'il reste moins de 2 Go pour les enregistrements (carte de moins de 16 Go), toute la carte est donnée au système, sans partition séparée.

En cas de coupure d'alimentation, l'opération est reprise au démarrage suivant. Le script ne touche jamais à une partition existante qu'il n'a pas créée.

> Pour lire les enregistrements en branchant la carte SD sur un PC, ouvrir la partition `cyclosafe-data` et non `rootfs`.

> Une carte déjà installée n'est pas modifiée : la flasher avec une nouvelle image, après avoir importé ses enregistrements.

## cyclosafe-hostname.service

Installé uniquement dans une image SD. Donne à chaque raspberry son propre nom, d'après les 6 derniers caractères du numéro de série du CM4 (par exemple `cyclosafe-cd3f2a`), avec [**set_hostname.sh**](../../scripts/set_hostname.sh). Le nom suit le CM4 et non la carte SD. Un nom choisi à la main dans ***/etc/hostname*** est conservé.

## cyclosafe-readonly.service

Installé uniquement dans une image SD. À la fin du premier démarrage, active la lecture seule de la partition système avec [**readonly.sh**](../../scripts/readonly.sh). **Elle prend effet au deuxième démarrage.** Une coupure d'alimentation ne peut alors plus abîmer le système.

Le système fonctionne normalement, mais ses modifications sont gardées en mémoire (`overlayroot`) et **perdues à l'extinction**. ***/boot/firmware*** est aussi en lecture seule. Seule la partition `cyclosafe-data` reste accessible en écriture. Elle contient les enregistrements, les logs et, dans le dossier caché ***.system***, le journal de systemd et l'heure du dernier arrêt.

Pour modifier le système (***.env***, code, réseau, mot de passe, mise à jour, EEPROM, ...) :

~~~
cd ~/cyclosafe/core/scripts
sudo ./readonly.sh disable && sudo reboot
# faire les modifications, puis :
sudo ./readonly.sh enable && sudo reboot
./readonly.sh status
~~~

> **Ne pas utiliser l'option "Overlay File System" de raspi-config** : elle garderait aussi les enregistrements en mémoire, et ils seraient perdus à l'extinction.

> Si la carte SD est trop petite pour la partition `cyclosafe-data`, le système reste accessible en écriture.

> Si le raspberry n'est plus joignable, brancher la carte SD sur un PC et ajouter ` overlayroot=disabled` à la fin de la ligne de ***cmdline.txt*** (partition `bootfs`). À retirer ensuite.

## cyclosafe-clock.service

Installé uniquement dans une image SD. Charge l'heure du dernier arrêt (`fake-hwclock`) une fois la partition des enregistrements montée, et l'y enregistre à l'extinction.

Remplace `fake-hwclock-load.service` et `fake-hwclock-save.service`, désactivés car ils s'exécutent quand cette partition n'est pas montée. `fake-hwclock-save.timer` reste actif et enregistre l'heure toutes les heures, au même endroit.

## Watchdog matériel

Si le système est complètement figé (noyau ou systemd), le bouton d'extinction ne peut plus fonctionner. Le watchdog matériel du raspberry redémarre alors la carte au bout de 15s. Configuration dans ***/etc/systemd/system.conf.d/90-cyclosafe-watchdog.conf*** (copie de [**cyclosafe-watchdog.conf**](cyclosafe-watchdog.conf)), installée par `setup_services.sh`.

> Il s'agit d'un redémarrage et non d'une extinction. Les mesures reprennent ensuite si **cyclosafed.service** est activé au démarrage. Le fichier .mcap en cours d'écriture peut être corrompu.

Vérifier que le watchdog est actif :

~~~
systemctl show -p RuntimeWatchdogUSec   # doit afficher 15s
sudo wdctl                              # état du watchdog matériel
~~~

## Logs système

Le journal de systemd est conservé après un redémarrage, dans la limite de 30 Mo. Configuration dans ***/etc/systemd/journald.conf.d/90-cyclosafe.conf*** (copie de [**cyclosafe-journald.conf**](cyclosafe-journald.conf)), installée par `setup_services.sh`.

~~~
journalctl --list-boots        # démarrages conservés
journalctl -b -1               # logs du démarrage précédent, par exemple après un plantage
journalctl -b -1 -u cyclosafed # idem, pour un seul service
journalctl --disk-usage        # espace utilisé
~~~

> En cas de coupure d'alimentation, les 30 dernières secondes peuvent manquer.

## Synchronisation de l'heure (gpsd + chrony)

Le raspberry n'ayant pas de RTC, l'heure système au démarrage est celle du dernier arrêt (`fake-hwclock`, installé par `setup_services.sh`). Elle est corrigée à partir du GPS par deux services système (paquets Debian), configurés par `setup_services.sh` :

- **gpsd.service** : seul processus lisant le port série du GPS (`/dev/ttyAMA4`). Port, baudrate et options sont définis dans [**gpsd.default**](../gpsd/gpsd.default), copié dans ***/etc/default/gpsd*** par `setup_services.sh` (`-n` : lecture sans attendre de client, `-b` : lecture seule, la configuration du module GPS n'est jamais modifiée). Il transmet l'heure à chrony et les positions au [**noeud gps**](../../src/cyclosafe/README.md#gpspy).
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
