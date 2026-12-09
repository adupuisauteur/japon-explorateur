---
titre: Faire du ménage
rubrique: Installation et mises à jour
ordre: 23
public: admin
resume: Envoyer à la Corbeille les anciens dossiers de J-ed et enlever les images Docker inutilisées, sans jamais toucher aux sauvegardes ni aux données.
---
Après plusieurs mises à jour, l'ordinateur garde des **anciens dossiers** de J-ed (gardés exprès, pour pouvoir
revenir en arrière), parfois le dossier d'une **mise à jour ratée**, et des **images Docker** qui ne servent plus.
L'**assistant J-ed** les cherche pour vous : **Opérations de maintenance**, puis **Faire du ménage** (choix `11` du
menu sous Linux). Voyez d'abord la place qu'ils prennent avec [Place occupée](aide:place-occupee).

## Comment ça se passe

1. L'assistant cherche ce qui peut être enlevé. **Rien n'est modifié** pendant la recherche.
2. Il montre une **liste à cocher**, avec la place gagnée pour chaque ligne et au total.
3. Vous cochez ou décochez (sous Linux : tapez les numéros des lignes, par exemple `2 4`, puis Entrée).
4. Vous confirmez. L'assistant fait le ménage et écrit un journal (par exemple `menage-20261209-101500.log`) à côté de vos installations.

Ce qui peut être proposé :

- **Dossiers non utilisés** d'une installation : anciennes versions, mises à jour ratées. Ils vont à la
  **Corbeille** : vous pouvez les récupérer tant que la Corbeille n'est pas vidée.
- **Dossiers d'une installation qui n'a jamais démarré** (aucune donnée dans Docker), à la Corbeille.
- **Images de J-ed** que plus aucun conteneur n'utilise, en particulier celles gardées avant une mise à jour.
- **Cache de construction** de Docker : proposé **non coché** ; le vider fait gagner de la place, mais la prochaine
  mise à jour sera plus longue.
- **Modèles d'IA locale** d'une installation qui **n'utilise plus** l'IA locale (2.0.5) : proposés **non cochés**.
  C'est la seule ligne qui efface des données de Docker : un volume ne va pas à la Corbeille, les modèles sont
  effacés **pour de bon** (ils se téléchargent de nouveau si vous remettez l'IA locale). L'assistant le rappelle avant
  de commencer. Voir [Argos et IA locale](aide:moteurs-locaux).

## Ce qui n'est jamais touché

- les **sauvegardes** (ni dans Docker, ni dans le dossier des sauvegardes) ;
- les **données de J-ed dans Docker** (base, fichiers, traduction hors ligne) ; les modèles d'IA locale seulement
  si vous cochez leur ligne ;
- le **dossier en service** de chaque installation : c'est **Docker** qui le désigne (le dossier d'où ses conteneurs
  ont été lancés), jamais une supposition d'après les numéros de version ;
- un dossier qui contient une sauvegarde ou le dossier des sauvegardes d'une installation.

## Pourquoi un dossier n'est pas proposé

- **Les conteneurs d'une installation viennent de plusieurs dossiers** (« dossiers mélangés ») : choisissez cette
  installation dans la liste, l'assistant propose de la **remettre en ordre** ; puis recommencez le ménage.
- **L'installation n'a plus de conteneurs, mais des données dans Docker** : démarrez-la une fois, puis recommencez.
- **Le disque n'a pas de Corbeille** (clé USB, disque réseau) : le dossier serait effacé pour de bon, il n'est donc
  pas proposé. Sous Ubuntu, la Corbeille passe par la commande `gio` ; si elle manque :

```
sudo apt install libglib2.0-bin
```

[la commande s'installe ; recommencez le ménage]

- **Docker ne répond pas** (par exemple juste après l'allumage : Docker peut mettre plusieurs minutes à démarrer) :
  rien n'est proposé. Recommencez un peu plus tard.

Les anciens dossiers d'une **installation protégée** (celle de vos données réelles) sont montrés **non cochés**, avec
un avertissement : cochez-les seulement si vous êtes sûr. Même alors, seuls les dossiers vont à la Corbeille ; les
données dans Docker ne sont pas touchées.

Voir aussi [L'assistant J-ed](aide:assistant-j-ed) et [Sauvegardes et restauration](aide:sauvegardes).
