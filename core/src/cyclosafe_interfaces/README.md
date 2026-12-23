# cyclosafe_interfaces

Définit les interfaces ROS 2 propres au projet Cyclosafe, à savoir :
- ***cyclosafe_interfaces/srv/SaveImages***

# srv/SaveImages

Service permettant l'interaction entre un précédent noeud hub (devenu obsolete avec l'utilisation de ROS bag) et le [**noeud caméra**](../cyclosafe/README.md#acamera). Demande au noeud caméra d'enregistrer les images prises sur les X dernières millisecondes (`time`) au `path` .demandé

 ~~~
 $ ros2 interface show cyclosafe_interfaces/srv/SaveImages
 ~~~~

<ins>**Résultat</ins>** :

 ~~~
 uint32 time # milliseconds
string path # folder where to save images
---

uint8 SUCCESS = 0 # time constraint were respected
uint8 PARTIAL_SUCCESS = 1 # time constraint partially respected (some images were missing)
uint8 FAILURE = 2 # an error occured or invalid argument

uint8 result
~~~

Voir le [**noeud caméra**](../cyclosafe/README.md#acamera) pour un exemple d'utilisation.
