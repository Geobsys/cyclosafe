# Core scripts

Contient les scripts destinés à tourner sur le raspberry.

Les services systemd les cherchent dans **$CYCLOSAFE_WORKSPACE/scripts**.

## display.py

Seul script à écrire sur l'écran OLED 128x32 (SSD1306, I2C `0x3C`, via la librairie **luma.oled**). Lancé au démarrage par [**cyclosafe-display.service**](../setup/systemd/README.md#cyclosafe-displayservice).

- `BAT` : pourcentage de batterie donné par la jauge, suivi de `LOW` s'il est inférieur à `LOW_BATTERY_PERCENT`, ou `--` si **battery.py** ne donne plus de mesure
- `SD` : taux d'occupation de la carte SD et espace libre, ou `FULL` si l'espace libre est inférieur à `LOW_STORAGE_TRESHOLD` (mesuré toutes les 30s, ne provoque pas l'arrêt du raspberry)
- `REC` : `ON` si un processus `ros2 bag record` est en cours, `OFF` sinon
- un point clignotant en haut à droite indique que le script tourne
- quand le Wi-Fi est allumé, son état s'affiche en alternance avec le reste (voir [**wifi.sh**](#wifish))
- lors d'un arrêt (bouton, batterie vide ou commande), un message est affiché jusqu'à la coupure de l'alimentation

Pour afficher une information, un autre script l'écrit dans un fichier de ***/run***, lu chaque seconde :

| Fichier | Écrit par |
|---|---|
| ***/run/cyclosafe-battery*** | **battery.py** |
| ***/run/cyclosafe-wifi*** | **wifi.sh** |

Le bus et l'adresse de l'écran sont définis par **OLED_I2C_BUS=6** et **OLED_I2C_ADDRESS=0x3C**.

## battery.py

Surveille la batterie : mesure la tension et l'état de charge toutes les 10s, et les transmet à [**display.py**](#displaypy). Retourne 254 (-2) si la tension est inférieure à la tension minimale.

### Valeurs par défaut (paramètrables dans battery.py)

- **GAUGE_I2C_BUS=6** : bus I2C de la jauge de batterie, activé dans [**config.txt**](../setup/README.md#configtxt)
- **BATTERY_SHUTDOWN=254** : valeur de retour (alias code d'erreur) pour une batterie faible (voltage trop faible). **NE PAS MODIFIER (à moins de corriger le script battery.sh en conséquence)**
- **NBR_CELLS=2** : nombre d'accus dans la batterie
- **CHARGE_VOLTAGE=4.2** : tension de charge d'un accu, cette valeur * le nombre d'accus définit la tension maximale de la batterie (lorsqu'elle est à 100%)
- **MIN_VOLTAGE=3** : tension minimale d'un accu.

**Ex:** Avec nbr_cells=2 et min_voltage=3, la tension de seuil à partir de laquelle le raspberry est éteint est de 2*3=6V

## battery.sh

Script lancé au démarrage par [**cyclosafe-battery.service**](../setup/systemd/README#cyclosafe-batteryservice).

Service ayant plusieurs fonctions :

- log des heures de démarrage du raspberry et des extinctions causées par la batterie dans ***$CYCLOSAFE_LOGS/cyclosafe.log***
- lance le script python (**battery.py**) et le relance indéfiniment s'il s'arrête de façon inattendue, sans interrompre l'enregistrement
- teste la valeur de retour du script et déclenche l'arrêt du raspbbery ssi le code d'erreur correspond à un voltage trop faible sur la batterie.
- éteint le raspberry avec ***shutdown -h now***. systemd arrête alors proprement **cyclosafed.service** (30s au maximum, voir `TimeoutStopSec`), puis attend le chiffrement du dernier bag. Le raspberry passe ensuite en mode halt (extinction du bus d'alimentation, du bus USB, et consommation minimale de 23mA environ).

### Variables d'environnement liées

> **CYCLOSAFE_LOGS** : définit le répertoire où on_off.log est enregistré

## bq34z100.py

Implémente un driver python minimal de la jauge de batterie **TI BQ34Z100-G1** (I2C, adresse `0x55`) permettant de lire la tension du pack, le courant instantané/moyen, l'état de charge (SOC), la capacité restante et la température. Utilisé par **battery.py** :
- la tension du pack sert à déclencher l'arrêt du raspberry (seuil `NBR_CELLS * MIN_VOLTAGE`)
- l'état de charge calculé par la jauge est comparé à `LOW_BATTERY_PERCENT` pour signaler une batterie faible

> La tension et le SOC renvoyés ne sont fiables que si la jauge a été configurée et calibrée avec [**gauge_setup.py**](#gauge_setuppy).

## battery_monitor.py

Utilitaire affichant en continu les mesures de la jauge (tension, courant, puissance, état de charge, capacité, température) à l'aide de **bq34z100.py** : ***python3 ./battery_monitor.py***

## gauge_setup.py

Configure et calibre la jauge de batterie, sans outil TI. À faire **une fois par carte** : les réglages sont enregistrés dans la mémoire flash de la jauge, ils ne dépendent pas de la carte SD. Chaque commande qui modifie les réglages les sauvegarde d'abord dans `$CYCLOSAFE_RECORD/gauge_backup_<date>.json`.

Valeurs prévues pour 2 accus 21700 **Keeppower P2153C** (5300 mAh) en série. Pour un autre accu Li-ion 4,2 V : `configure --capacity <mAh>`.

### 1. Configuration et calibration

```bash
cd ~/cyclosafe/core/scripts
sudo systemctl stop cyclosafe-battery.service            # sinon une tension fausse peut éteindre le raspberry
python3 ./gauge_setup.py configure
python3 ./gauge_setup.py calibrate-voltage 7.85   # tension du pack au multimètre, en V
sudo systemctl start cyclosafe-battery.service
```

> Tant que **cyclosafe-battery.service** est arrêté, le raspberry ne s'éteint pas quand la batterie est vide.

`calibrate-current <mA>` corrige le courant à partir d'un ampèremètre en série avec la batterie (valeur négative en décharge). Facultatif : le shunt de 10 mΩ de la carte correspond au réglage d'usine.

### 2. Cycle d'apprentissage

La jauge y apprend la capacité et la résistance réelles de la batterie. Sans lui, le pourcentage est approximatif.

> Pas le temps de faire le cycle : ***python3 ./gauge_setup.py learn --now*** active la jauge quelle que soit la charge, avec un pourcentage approximatif. Le cycle peut être fait plus tard, sans relancer `learn` à l'étape 2.

1. Laisser tourner le système sur batterie jusqu'à ce qu'il s'éteigne seul, puis attendre 5h, chargeur débranché.
2. Allumer, lancer ***python3 ./gauge_setup.py learn***, puis brancher aussitôt le chargeur, jusqu'à la charge complète.
3. Débrancher le chargeur. Le raspberry redémarre : l'éteindre aussitôt avec le bouton, puis attendre 2h.
4. Allumer et laisser tourner tous les capteurs, sans interruption, jusqu'à ce que le système s'éteigne seul. La décharge doit être d'environ 1 A, et d'au moins 0,55 A (voir **battery_monitor.py**).
5. Attendre 5h, chargeur débranché, puis allumer et lancer ***python3 ./gauge_setup.py status*** : `Learning` doit valoir `0x06`.

`0x04` à la fin de l'étape 3 (après les 2h) : la charge complète n'a pas été détectée. `0x05` à la fin : la décharge a été interrompue, ou son courant était trop faible.

### Autres commandes

- `status` : réglages et avancement de l'apprentissage
- `backup [fichier]` / `restore <fichier>` : sauvegarde et restauration des réglages. La calibration est propre à chaque carte.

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

## button.py

Gère le bouton. Lancé au démarrage par [**cyclosafe-button.service**](../setup/systemd/README.md#cyclosafe-buttonservice).

| Appui | Effet |
|---|---|
| 1s | éteint proprement le raspberry |
| 3 appuis courts en moins de 3s | allume ou coupe le Wi-Fi, voir [**wifi.sh**](#wifish) |
| 5s | arrêt de secours par **systemd-logind**, si ce script ne fonctionne pas |

Le noyau transmet les appuis comme ceux d'une touche de clavier, voir `gpio-shutdown` dans [**config.txt**](../setup/README.md#configtxt).

## wifi.sh

Le Wi-Fi est coupé à chaque démarrage. **3 appuis courts sur le bouton en moins de 3s** créent un point d'accès. Ne pas maintenir le bouton : un appui de 1s éteint le raspberry.

1. L'écran affiche le nom du réseau (celui du raspberry), son mot de passe et l'adresse `10.42.0.1`.
2. Connecter le PC à ce réseau, puis `ssh cyclosafe@10.42.0.1`. Le PC n'a pas accès à internet par ce réseau.
3. Le Wi-Fi se coupe avec 3 nouveaux appuis, après 15 min sans appareil connecté, ou au redémarrage.

Pour connecter le raspberry à un réseau existant (accès à internet), depuis le point d'accès :

~~~
sudo ./wifi.sh sta "NOM_DU_RESEAU"   # demande le mot de passe
sudo ./wifi.sh sta                   # réseau configuré dans l'image, s'il y en a un
~~~

La connexion au point d'accès est coupée, et la nouvelle adresse s'affiche sur l'écran. En cas d'échec, le point d'accès revient après environ 1 min. Le réseau et son mot de passe sont oubliés au redémarrage.

Autres commandes : `ap`, `off` et `status`.

> Les 3 appuis ne sont pas une protection : ce sont les mots de passe du Wi-Fi et de SSH qui protègent l'accès. Celui du point d'accès est aléatoire, différent sur chaque raspberry et enregistré dans ***$CYCLOSAFE_RECORD/.system/wifi_ap_password***.

## readonly.sh

Rend la partition système accessible en lecture seule ou en écriture, à partir du redémarrage suivant : `sudo ./readonly.sh enable`, `disable` ou `status`. Lancé à chaque démarrage par [**cyclosafe-readonly.service**](../setup/systemd/README.md#cyclosafe-readonlyservice).

## count_sensors.py

Affiche le nombre de capteurs activés dans une config (par défaut le **config.py** du package **cyclosafe**). Utilisé par **launch_wrapper.sh** pour savoir combien de noeuds doivent tourner (un par capteur activé, plus l'enregistrement) et signaler ceux qui manquent dans le log.
