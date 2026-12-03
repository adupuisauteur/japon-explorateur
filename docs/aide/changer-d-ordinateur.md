---
titre: Passer J-ed sur un autre ordinateur
rubrique: Installation et mises à jour
ordre: 27
public: admin
resume: Déménager J-ed (données, comptes, clés d'API) sur un nouvel ordinateur, Windows ou Linux, sans rien perdre.
---
Cette page explique comment passer J-ed d'un ordinateur à un autre : de Windows à Windows, de Windows à Linux, ou
l'inverse. On ne copie pas les dossiers de Docker : on fait une **sauvegarde** sur l'ancien ordinateur, puis on la
**restaure** dans une **nouvelle installation** sur le nouveau. L'ancien ordinateur n'est jamais modifié : gardez-le
tel quel tant que tout n'est pas vérifié sur le nouveau.

**Ce qui suit la sauvegarde** : les notices, la bibliothèque, les dossiers, les traductions, les comptes et leurs
réglages, les fichiers importés et les exports.

**Ce qui ne la suit pas** :
- les **deux clés secrètes** du fichier `.env` (`DJANGO_SECRET_KEY` et `AI_KEYS_ENCRYPTION_KEY`) : l'étape 5 les
  recopie ;
- les **paquets de traduction Argos** et les **modèles d'IA locale** : ils se retéléchargent sur le nouvel ordinateur
  (Traduction → Moteurs → Moteurs locaux).

## 1. Prévenir les utilisateurs

**Administration → Sauvegardes → Prévenir avant un changement d'ordinateur** (date facultative). Chaque compte qui a
des clés d'API (IA, DeepL, Google) reçoit une notification : garder une copie de ses clés, au cas où il faudrait les
ressaisir. Les clés ne sont jamais montrées.

## 2. Faire une sauvegarde sur l'ancien ordinateur

Dans l'assistant J-ed : choisissez l'installation, puis **Opérations de maintenance → Créer une sauvegarde** (sous
Linux, dans le menu : 10, puis 1).
Le nom du fichier dit d'où il vient, par exemple `sauvegarde-20261203-061000-full-2.0.4-windows.tar` : date, version
de J-ed, système.

## 3. Copier la sauvegarde sur le nouvel ordinateur

Clé USB, disque externe ou dossier partagé. Copiez **un seul fichier**, le `.tar` de l'étape 2.

## 4. Installer J-ed sur le nouvel ordinateur

Suivez le guide « Avant de commencer » (Windows ou Linux), puis faites une **nouvelle installation** avec l'assistant
ou le menu. Prenez la même version de J-ed que l'ancien ordinateur, ou une plus récente : une sauvegarde d'une version
plus ancienne est mise à niveau au démarrage, jamais l'inverse.

À la fin de l'installation, **ne créez pas de compte** dans J-ed : la sauvegarde apporte vos comptes. Fermez
simplement la fenêtre de fin d'installation.

## 5. Recopier les deux clés secrètes

À faire **avant** la restauration : les clés d'API restent alors lisibles et personne n'a rien à ressaisir.

1. Sur l'ancien ordinateur, ouvrez le fichier `.env` du dossier de l'installation (sous Windows : clic droit →
   Ouvrir avec → Bloc-notes ; sous Linux : l'éditeur de texte, en affichant les fichiers cachés).
2. Recopiez les deux lignes `DJANGO_SECRET_KEY=…` et `AI_KEYS_ENCRYPTION_KEY=…` (dans un fichier texte sur la clé
   USB, par exemple ; effacez-le ensuite : ce sont des secrets).
3. Sur le nouvel ordinateur, ouvrez le `.env` de la nouvelle installation et **remplacez** ces deux lignes par
   celles de l'ancien. Ne touchez à aucune autre ligne (en particulier `POSTGRES_PASSWORD` et
   `COMPOSE_PROJECT_NAME`).
4. Dans l'assistant ou le menu : **Arrêter**, puis **Démarrer** (un simple redémarrage ne relit pas le `.env`).

## 6. Restaurer la sauvegarde

**Opérations de maintenance → Restaurer une sauvegarde** (menu Linux : 10, puis 3), choisissez le fichier, puis
**dans l'installation choisie** : la nouvelle installation de l'étape 4 (sa base, encore vide, est remplacée).
L'assistant affiche l'origine de la sauvegarde (version de J-ed, système, installation, date), puis demande de taper
`RESTAURER`. Connectez-vous ensuite avec votre compte habituel.

## 7. Vérifier

- **Opérations de maintenance → Vérifier la migration** (menu Linux : 10, puis 5) : nombre de notices, d'entrées de la bibliothèque, de
  dossiers, de comptes. Comparez avec l'ancien ordinateur.
- **Vérifier** : chaque fonction est essayée ; la ligne « Clés d'API » doit être sans clé à ressaisir.
- Réinstallez les paquets Argos dont vous avez besoin (Traduction → Moteurs → Moteurs locaux).

Gardez l'ancien ordinateur et sa sauvegarde jusqu'à ce que tout soit vérifié.

## Et si l'étape 5 a été oubliée ?

Rien n'est perdu. Les clés d'API, illisibles avec une autre clé de chiffrement, sont marquées **« à ressaisir »** :
J-ed ne les propose plus et prévient chaque titulaire. Deux solutions :
- recopier la ligne `AI_KEYS_ENCRYPTION_KEY` de l'ancien ordinateur dans le `.env`, puis **Arrêter** et
  **Démarrer** : les clés redeviennent utilisables toutes seules ;
- ou chaque utilisateur ressaisit ses clés dans ses réglages (IA → Fournisseurs, Traduction → Moteurs).

Sans la ligne `DJANGO_SECRET_KEY`, il suffit de se reconnecter.

## Windows vers Linux, et l'inverse

Le format de la sauvegarde est le même sous les deux systèmes : elle est faite dans le conteneur de J-ed, qui tourne
toujours sous Linux. Les essais de la recette 2.0.3 ont réussi dans les deux sens. Deux précautions :
- en recopiant les deux lignes, ne recopiez pas d'espace ni de guillemet en trop ;
- sous Linux, le fichier `.env` est réservé à votre compte : ouvrez-le avec votre compte, jamais en `sudo`.

Voir aussi [Sauvegardes](aide:sauvegardes) et [L'assistant J-ed](aide:assistant-j-ed).
