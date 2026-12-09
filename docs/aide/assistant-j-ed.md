---
titre: L'assistant J-ed
rubrique: Installation et mises à jour
ordre: 5
public: admin
resume: Installer, mettre à jour, vérifier, sauvegarder et restaurer J-ed sous Windows (fenêtre) ou sous Linux (menu dans le Terminal).
---
L'**assistant J-ed** est une fenêtre Windows qui fait à votre place les opérations d'installation et d'entretien :
plus besoin d'ouvrir PowerShell ni de taper des commandes. Il lance les mêmes scripts que la ligne de commande,
avec les mêmes garde-fous (sauvegarde vérifiée, empreinte de l'archive, confirmation, jamais d'effacement des
données sans votre accord).

## L'ouvrir

Double-cliquez sur **`J-ed.cmd`**, dans le dossier de J-ed (ou sur le raccourci « Assistant J-ed » du Bureau, s'il
a été créé). La première fois, Windows peut afficher « Windows a protégé votre ordinateur » : cliquez sur
**Informations complémentaires**, puis **Exécuter quand même**.

Une fenêtre noire s'ouvre une seconde, puis se referme : c'est normal. L'assistant apparaît ensuite **au bout de
quelques secondes** (jusqu'à une demi-minute la première fois) : patientez, sans double-cliquer une seconde fois.

Pour une première installation, suivez d'abord le guide **Avant de commencer** (fichier `AVANT-DE-COMMENCER.html`
de l'archive) : il explique comment installer WSL et Docker Desktop.

## L'écran d'accueil

- **Mettre à jour une installation** et **Nouvelle installation**, en haut.
- **Vos installations** : nom, version, port, état (en marche ou arrêtée), date de la dernière sauvegarde (la ligne
  se colore au-delà de 7 jours) et dossier. L'assistant retrouve les installations que Docker connaît, et celles
  qu'il a déjà vues. Une installation arrêtée avec « docker compose down » n'est plus visible pour Docker :
  ajoutez-la avec **Ajouter une installation…** (choisissez son dossier, celui qui contient `.env`).
- Après une mise à jour, l'ancien dossier est gardé : il apparaît en gris, avec l'état **« ancien dossier »**. Il
  utilise les mêmes données que la version en service : n'agissez pas dessus (l'assistant le rappelle). Quand la
  nouvelle version vous convient, vous pouvez le supprimer.
- Si Docker Desktop n'est pas encore démarré, l'état des installations est inconnu (« ? (Docker arrêté) ») ; la liste
  est relue dès que les prérequis sont de nouveau vérifiés. Juste après l'allumage, Docker peut mettre plusieurs
  minutes à démarrer : l'assistant affiche alors **« Docker démarre… »** et attend (voir
  [Démarrer J-ed avec l'ordinateur](aide:demarrer-avec-l-ordinateur)).
- **« Dossiers mélangés »** (2.0.5) : des conteneurs d'une installation viennent d'un ancien dossier (un
  `docker compose up -d` lancé depuis lui). La liste garde une seule ligne « en marche », celle du dossier en
  service ; quand vous la choisissez, l'assistant propose de **remettre en ordre** (conteneurs recréés depuis le
  dossier en service, données intactes, journal `remise-en-ordre-….log`).
- Pour l'installation choisie : **Démarrer**, **Arrêter** (les données restent intactes), **Ouvrir J-ed**,
  **Vérifier** (avec ou sans tests et sources ; un rapport est écrit), **Créer les raccourcis**.
- **Prérequis** : vérifiés au démarrage (Windows, mémoire, virtualisation, WSL, Docker Desktop, place libre, et
  depuis la 2.0.5 : Docker Desktop démarre-t-il avec la session Windows ?). Ce qui manque s'affiche en rouge, avec
  un bouton **Comment faire ?**.

## Mettre à jour

1. Choisissez l'installation dans la liste, puis **Mettre à jour une installation**.
2. Choisissez l'archive de la nouvelle version (**Choisir…**), ou cliquez sur **Télécharger la dernière version
   (GitHub)** : l'assistant télécharge l'archive et son empreinte dans `Téléchargements\J-ed`.
3. L'assistant contrôle l'empreinte : le bouton **Lancer la mise à jour** ne s'active que si elle est conforme.
4. Pendant la mise à jour, la fenêtre montre chaque étape. Quand la nouvelle version est prête, une question vous
   demande de confirmer l'arrêt de l'ancienne : répondez **Oui**.
5. À la fin, un message dit ce qui s'est passé (les codes sont expliqués dans
   [Mettre à jour J-ed](aide:mettre-a-jour)) ; **Ouvrir le journal** montre le détail.
6. Si la mise à jour n'a pas abouti, le message indique le **dossier de la nouvelle version à supprimer** avant de
   recommencer : il ne contient aucune de vos données. L'assistant ne le supprime pas lui-même.

## Nouvelle installation

**Nouvelle installation** installe J-ed dans un nouveau dossier, même si une installation existe déjà : vous
pouvez ainsi avoir une **deuxième instance** (par exemple un essai), sur un autre port. L'assistant propose un nom
et un port libres et les vérifie pendant que vous tapez ; il refuse un nom déjà pris, même par d'anciennes données
encore présentes dans Docker. Chaque installation reçoit ses propres secrets : rien n'est copié d'une autre.

Aucune clé ni aucun mot de passe technique à inventer : l'assistant crée lui-même les clés secrètes de
l'installation et les écrit dans le fichier `.env` de son dossier. **Gardez une copie de ce fichier en lieu sûr**
(clé USB rangée, gestionnaire de mots de passe) : elle sera nécessaire pour passer J-ed sur un autre ordinateur, et
elle ne figure pas dans les sauvegardes de J-ed. Ne l'envoyez à personne.

La première installation prend 10 à 30 minutes (en fonction de la vitesse de téléchargement). Pendant
l'installation, le titre de la fenêtre indique depuis combien de minutes l'étape en cours dure : la
construction peut rester longtemps sans nouvelle ligne. Si l'installation n'aboutit pas, la fenêtre suivante reprend
les choix de la tentative précédente.

À la fin, l'assistant propose de **créer le compte administrateur**, de **créer les raccourcis** et de **charger le
jeu d'essai** (notices fictives ; voir [Essayer J-ed](aide:essayer-j-ed)).

## Opérations de maintenance

- **Créer une sauvegarde** : sauvegarde vérifiée, copiée dans le dossier des sauvegardes.
- **Restaurer une sauvegarde** : de préférence **dans une nouvelle installation** (rien d'existant n'est touché ;
  c'est la façon sûre d'essayer une sauvegarde). Dans une installation existante, sa base est remplacée : il faut
  taper `RESTAURER`, et J-ed fait d'abord une sauvegarde de sécurité. Si la sauvegarde vient d'une **autre
  installation de cet ordinateur**, l'assistant le reconnaît et propose de **reprendre sa clé de chiffrement**
  (Oui conseillé) : les clés d'API des utilisateurs restent alors utilisables, personne n'a rien à ressaisir. Une
  copie de l'ancien fichier `.env` est gardée à côté de lui. Voir [Sauvegardes et restauration](aide:sauvegardes).
- **Mot de passe oublié** : choisissez le compte, tapez deux fois le nouveau mot de passe (10 caractères au moins).
  Il n'est écrit nulle part. Si le compte était bloqué par trop d'essais, attendez 15 minutes.
- **Vérifier la migration** : après un passage sur un autre ordinateur.
- **Réinitialiser l'essai** : seulement pour une installation d'essai ; il faut taper `REINITIALISER`. Deux options,
  que l'on peut cocher toutes les deux : **faire d'abord une sauvegarde** (conseillé) et **réinitialisation
  complète** (efface aussi les paquets de langues Argos de l'essai, et ses images si aucune autre installation ne
  s'en sert ; l'essai reste alors arrêté : **Démarrer** le reconstruit).
- **Montrer J-ed sur le réseau local** (ou **Revenir au mode local**, quand c'est déjà fait) : les autres
  ordinateurs de la maison ou du bureau ouvrent J-ed en HTTPS, chacun avec son propre compte. Voir
  [Montrer J-ed depuis un autre PC](aide:montrer-j-ed-sur-le-reseau).
- **Exporter l'installation** et **Importer une installation** : passer J-ed sur un autre ordinateur (dossier de
  migration, mot de passe conseillé). Voir [Passer J-ed sur un autre ordinateur](aide:changer-d-ordinateur).
- **Place occupée** (2.0.5) : la place que prennent les installations de la liste, leurs sauvegardes, la
  traduction hors ligne, l'IA locale et les images de Docker. Rien n'est modifié. Voir [Place occupée](aide:place-occupee).
- **Faire du ménage** (2.0.5) : anciens dossiers à la Corbeille, images inutilisées, cache de Docker ; une liste à
  cocher, rien n'est fait sans votre accord. Voir [Faire du ménage](aide:faire-du-menage).
- **IA locale : ajouter ou retirer** (2.0.5) : seule la ligne `COMPOSE_PROFILES` du `.env` change (copie gardée),
  J-ed est relancé depuis son dossier en service, un journal `ia-locale-….log` est écrit ; retirer l'IA locale garde
  ses modèles. Voir [Argos et IA locale](aide:moteurs-locaux).
- **Désinstaller…** (2.0.5) : toujours une dernière sauvegarde d'abord (dossier de migration ou copie), puis « en
  gardant les données » ou « tout effacer » (taper `SUPPRIMER`). Voir [Désinstaller J-ed](aide:desinstaller).

## Derrière un proxy

Sur un réseau qui passe par un proxy, il faut **deux réglages**, qui ont chacun leur rôle :

1. **Docker Desktop** (à faire avant la première installation) : Settings → Resources → Proxies, « System proxy » ;
   si Docker ne joint toujours pas Internet, « Manual proxy configuration » avec l'adresse du proxy pour HTTP et
   HTTPS. Ce réglage sert à télécharger les images de base (Python, PostgreSQL…).
2. **La case de l'assistant** « Mon réseau passe par un proxy : utiliser celui de Windows » (cochée d'avance quand un
   proxy est détecté) : l'adresse est écrite dans le fichier `.env` de l'installation (une copie de l'ancien fichier
   est gardée). J-ed s'en sert pendant la construction (ses bibliothèques) et pendant son fonctionnement (sources en
   ligne, paquets de traduction).

Le bouton **Docker joint-il Internet ?**, dans « Nouvelle installation » comme dans « Mettre à jour », vérifie le
premier réglage. Sur un réseau **sans** proxy, décochez la case (ou videz les lignes `HTTP_PROXY` et `HTTPS_PROXY`
du `.env` d'une installation existante). Un proxy avec identifiant et mot de passe se règle à la main.

## Ça ne marche pas

Le bouton **Ça ne marche pas** enregistre sur le Bureau un compte rendu (`compte-rendu-j-ed-….zip`) à envoyer à la
personne qui vous aide : état de l'ordinateur, de Docker et de l'installation choisie, dernières lignes des
journaux, dernier journal de mise à jour. Il ne contient **ni mot de passe, ni clé, ni adresse électronique**, et
jamais le fichier `.env`.

Si l'assistant lui-même ne s'ouvre pas, ouvrez un Terminal dans le dossier de J-ed et tapez la commande suivante :
le message affiché dit pourquoi.

```
powershell -ExecutionPolicy Bypass -File .\assistant\assistant-j-ed.ps1
```

## Sous Linux

Sous Linux (Ubuntu), l'assistant est un **menu dans le Terminal**, avec les mêmes fonctions, les mêmes noms et le
même ordre que la fenêtre de Windows : il lance les mêmes scripts, avec les mêmes garde-fous. Pour une première
installation, suivez le guide **Avant de commencer (Linux)** (fichier `AVANT-DE-COMMENCER-LINUX.html` de
l'archive) : Terminal, proxy, Docker Engine, groupe `docker`, PowerShell 7.

Pour l'ouvrir : raccourci **Assistant J-ed** du Bureau ou du menu Applications ; ou, dans l'application Fichiers,
clic droit sur `j-ed.sh` → **Exécuter comme un programme** ; ou, dans le Terminal (en remplaçant le dossier par celui
de votre installation) :

```
bash ~/J-ed/jed-2.0.3/j-ed.sh
```

- Tapez le **numéro** d'un choix, puis Entrée. Une valeur entre crochets, par exemple `[8001]`, est proposée :
  Entrée seule la garde. `(O/n)` : Entrée vaut oui ; `(o/N)` : Entrée vaut non.
- À « Appuyez sur Entrée pour revenir au menu », vous pouvez aussi taper directement le numéro du choix suivant.
- Pour indiquer un fichier (une archive `.zip`, par exemple), faites-le glisser depuis l'application Fichiers dans le
  Terminal : son chemin s'écrit tout seul.
- Ne le lancez jamais avec `sudo` : il refuse (les fichiers de J-ed appartiendraient à l'administrateur).
- Les installations sont rangées dans `~/J-ed` (par exemple `~/J-ed/jed-2.0.3`), leurs sauvegardes à côté (par
  exemple `~/J-ed/sauvegardes-jed`).
- **Mettre à jour** : la question avant l'arrêt de l'ancienne version se répond par **o** (oui).
- **Mettre à jour une installation** : la nouvelle version va dans un nouveau dossier nommé d'après l'installation et
  la version (par exemple `~/J-ed/jed-2.0.4`, avec `-2` si ce nom est déjà pris) ; l'ancien dossier est gardé. Il
  apparaît dans la liste comme « ancien dossier » : choisissez toujours l'autre numéro (l'assistant vous prévient).
- **Choisir une installation** : l'assistant rappelle les installations, avec leur numéro, juste avant de demander
  laquelle. Ouvert depuis le dossier d'une installation (par exemple par le raccourci « Assistant J-ed »), il propose
  celle-ci entre crochets : Entrée suffit.
- **Mot de passe oublié** : le mot de passe ne s'affiche pas pendant la saisie ; s'il est trop court (moins de
  10 caractères), l'assistant le dit tout de suite et le redemande.
- **Créer les raccourcis** : deux raccourcis (« J-ed - » suivi du nom de l'installation, qui ouvre J-ed dans le
  navigateur, et « Assistant J-ed »), dans le menu Applications et sur le Bureau. Si une icône du Bureau ne s'ouvre
  pas d'un double-clic : clic droit sur l'icône → **Autoriser l'exécution**.
- **Ça ne marche pas** : le compte rendu est enregistré sur le Bureau.
- **Proxy** : l'assistant propose celui des réglages d'Ubuntu (Paramètres → Réseau → Proxy réseau) ; le service
  Docker a son propre réglage (`/etc/docker/daemon.json`, voir le guide).
- Si J-ed ne peut pas écrire dans le dossier des sauvegardes (compte qui n'est pas le premier de l'ordinateur),
  l'assistant affiche la commande qui le permet, par exemple `chmod o+rwx ~/J-ed/sauvegardes-jed`.
