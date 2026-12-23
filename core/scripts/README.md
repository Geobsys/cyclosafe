# Core scripts

Contient les scripts destinés à tourner sur le raspberry.

Les services systemd les cherchent dans **$CYCLOSAFE_WORKSPACE/scripts**.

## gpio.py

Script ayant plusieurs fonctions :

- affichage sur l'écran OLED 128x32 (SSD1306, I2C `0x3C`, via la librairie **luma.oled**) :
	- `BAT` : pourcentage de batterie donné par la jauge, suivi de `LOW` s'il est inférieur à `LOW_BATTERY_PERCENT`
	- `SD` : taux d'occupation de la carte SD et espace libre, ou `FULL` si l'espace libre est inférieur à `LOW_STORAGE_TRESHOLD`
	- `REC` : `ON` si un processus `ros2 bag record` est en cours, `OFF` sinon
	- un point clignotant en haut à droite indique que le script tourne
	- lors d'un arrêt (bouton, batterie vide ou commande), un message est affiché jusqu'à la coupure de l'alimentation
- monitoring de la batterie : mesure la tension et l'état de charge toutes les 10s. Retourne 254 (-2) si la tension est inférieure à la tension minimale.
- monitoring de l'espace de stockage restant (toutes les 30s) : un espace insuffisant est signalé sur l'écran mais ne provoque pas l'arrêt de raspberry

### Valeurs par défaut (paramètrables dans gpio.py)

- **GAUGE_I2C_BUS=6** : bus I2C de la jauge de batterie, activé dans [**config.txt**](../setup/README.md#configtxt)
- **OLED_I2C_BUS=6** / **OLED_I2C_ADDRESS=0x3C** : bus et adresse I2C de l'écran
- **BATTERY_SHUTDOWN=254** : valeur de retour (alias code d'erreur) pour une batterie faible (voltage trop faible). **NE PAS MODIFIER (à moins de corriger le script gpio.sh en conséquence)**
- **NBR_CELLS=2** : nombre d'accus dans la batterie
- **CHARGE_VOLTAGE=4.2** : tension de charge d'un accu, cette valeur * le nombre d'accus définit la tension maximale de la batterie (lorsqu'elle est à 100%)
- **MIN_VOLTAGE=3** : tension minimale d'un accu.

**Ex:** Avec nbr_cells=2 et min_voltage=3, la tension de seuil à partir de laquelle le raspberry est éteint est de 2*3=6V

## gpio.sh

Script lancé au démarrage par [**gpiod.service**](../setup/systemd/README#gpiodservice).

Service ayant plusieurs fonctions :

- log des heures de démarrage du raspberry et des extinctions causées par la batterie dans ***$CYCLOSAFE_LOGS/cyclosafe.log***
- lance le script python (**gpio.py**) et le relance indéfiniment s'il s'arrête de façon inattendue, sans interrompre l'enregistrement
- teste la valeur de retour du script et déclenche l'arrêt du raspbbery ssi le code d'erreur correspond à un voltage trop faible sur la batterie.
- éteint le raspberry avec ***shutdown -h now***. systemd arrête alors proprement **cyclosafed.service** (30s au maximum, voir `TimeoutStopSec`), puis attend le chiffrement du dernier bag. Le raspberry passe ensuite en mode halt (extinction du bus d'alimentation, du bus USB, et consommation minimale de 23mA environ).

### Variables d'environnement liées

> **CYCLOSAFE_LOGS** : définit le répertoire où on_off.log est enregistré

## bq34z100.py

Implémente un driver python minimal de la jauge de batterie **TI BQ34Z100-G1** (I2C, adresse `0x55`) permettant de lire la tension du pack, le courant instantané/moyen, l'état de charge (SOC), la capacité restante et la température. Utilisé par **gpio.py** :
- la tension du pack sert à déclencher l'arrêt du raspberry (seuil `NBR_CELLS * MIN_VOLTAGE`)
- l'état de charge calculé par la jauge est comparé à `LOW_BATTERY_PERCENT` pour signaler une batterie faible

> La tension et le SOC renvoyés ne sont fiables que si la jauge a été configurée (chimie, capacité, nombre de cellules) et calibrée (Voltage Divider, courant) au préalable via les outils TI (bqStudio).

## battery_monitor.py

Utilitaire affichant en continu les mesures de la jauge (tension, courant, puissance, état de charge, capacité, température) à l'aide de **bq34z100.py** : ***python3 ./battery_monitor.py***

## encryptor.py

Chiffre les bags terminés. Lancé par [**cyclosafe-encryptor.service**](../setup/systemd/README.md#cyclosafe-encryptorservice).

## launch_wrapper.sh

Script lancé au démarrage par [**cyclosafed.service**](../setup/systemd/README#cyclosafedservice).

Service ayant plusieurs fonctions :

- sourcer l'environnement ROS puis lancer la [**launch  description principale**](../src/cyclosafe/README.md#launch-description)
  - si l'espace restant sur la carte SD est inférieur à `LOW_STORAGE_TRESHOLD`, les données mesurées ne seront pas enregistrées.
- monitoring de la launch description de la [**launch  description principale**] : si l'enregistrement s'arrête, l'ensemble des noeuds est relancé. Les noeuds des capteurs sont relancés individuellement par la launch description (`respawn`) ; s'il en manque, un avertissement est ajouté au log.
- log du démarrage/arrêt des mesures dans ***$CYCLOSAFE_LOGS/cyclosafe.log***

### Variables d'environnement liées

> **LOW_STORAGE_TRESHOLD** : espace de stockage (en MO) disponible en dessous duquel l'enregistrement n'est pas lancé.

> **CYCLOSAFE_LOGS** : définit le répertoire où on_off.log est enregistré

## readonly.sh

Rend la partition système accessible en lecture seule ou en écriture, à partir du redémarrage suivant : `sudo ./readonly.sh enable`, `disable` ou `status`. Lancé à chaque démarrage par [**cyclosafe-readonly.service**](../setup/systemd/README.md#cyclosafe-readonlyservice).

## count_sensors.py

Affiche le nombre de capteurs activés dans une config (par défaut le **config.py** du package **cyclosafe**). Utilisé par **launch_wrapper.sh** pour savoir combien de noeuds doivent tourner (un par capteur activé, plus l'enregistrement) et signaler ceux qui manquent dans le log.
