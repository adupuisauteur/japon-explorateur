---
titre: Historique des versions
rubrique: Référence
ordre: 20
public: admin
resume: Évolutions et améliorations de J-ed, version par version.
---
## Version 2.0.5 (version candidate, 9 décembre 2026)

Entretenir J-ed sans connaissance technique. Vos données sont gardées : la mise à jour ne change rien à la base.

- **Sauvegarde automatique, même si l'ordinateur dort la nuit** : si J-ed n'a fait aucune sauvegarde complète depuis
  24 heures, il en fait une dans l'heure qui suit son démarrage. Les sauvegardes automatiques portent « auto » dans
  leur nom ; J-ed n'efface jamais une sauvegarde que vous avez faite vous-même (il garde les 14 dernières
  automatiques).
- **Restaurer une sauvegarde d'une version plus ancienne** (par exemple de la 2.0.2 ou de la 2.0.3) fonctionne de
  nouveau : J-ed remplace toute la base par celle de la sauvegarde, puis la met à niveau.
- Dans l'**assistant J-ed** (Opérations de maintenance) :
  - **Place occupée** : ce que prennent les installations, les sauvegardes et Docker, sans rien modifier ;
  - **Faire du ménage** : anciens dossiers à la Corbeille, images inutilisées ; une liste à cocher, rien n'est fait
    sans votre accord ;
  - **IA locale : ajouter ou retirer**, sans toucher au fichier `.env` ; retirée, elle garde ses modèles ;
  - **Désinstaller…** : toujours après une dernière sauvegarde ; en gardant les données (retour en arrière possible),
    ou tout effacer (il faut taper `SUPPRIMER`).
- **Démarrer avec l'ordinateur** : l'assistant dit si Docker démarre avec l'ordinateur, et attend « Docker
  démarre… » au lieu de signaler une panne juste après l'allumage (aide « Démarrer J-ed avec l'ordinateur »).
- **Dossiers mélangés** : si des conteneurs viennent d'un ancien dossier, l'assistant le signale et propose de
  remettre en ordre, sans toucher aux données.
- Sous Linux, le menu propose « 0 : retour » à chaque question.

## Version 2.0.4 (8 décembre 2026)

Montrer J-ed aux autres ordinateurs de la maison ou du bureau, le passer sur un autre ordinateur, et savoir où votre
compte est connecté. Vos données sont gardées : la mise à jour ajoute seulement les réglages des sessions.

- **Montrer J-ed sur le réseau local** (assistant J-ed, Opérations de maintenance) : les autres ordinateurs du réseau
  ouvrent J-ed par une adresse comme `https://nom-du-pc.local:8443`, en connexion chiffrée, chaque personne avec son
  propre compte. L'assistant règle le pare-feu de Windows (avec votre accord) et pose sur le Bureau le certificat et
  un mode d'emploi pour les autres ordinateurs ; « Revenir au mode local » referme. Une seule installation ouverte au
  réseau à la fois (aide « Montrer J-ed depuis un autre PC »).
- **Mes sessions ouvertes** (menu à votre nom) : où votre compte est connecté ; fermer une session, ou toutes les
  autres. **Par défaut, une seule session par compte** : se connecter ailleurs ferme la session précédente, qui le
  dit à sa prochaine page.
- **Attention, même sur un seul ordinateur** : ouvrir J-ed avec le même compte dans un **deuxième navigateur** (par
  exemple Firefox après Edge) ferme la session du premier. Si vous travaillez ainsi, l'administrateur peut autoriser
  plusieurs sessions (Paramètres, pour tous, ou dans la fiche d'un compte).
- **Depuis un autre ordinateur du réseau**, une session se ferme après 30 minutes sans activité (réglable dans les
  Paramètres), avec un avertissement 5 minutes avant et un bouton « Rester connecté ». Jamais sur l'ordinateur où
  J-ed est installé.
- **Passer J-ed sur un autre ordinateur** : « Exporter l'installation » prépare un dossier (clé USB, disque externe)
  avec une sauvegarde vérifiée, les deux clés secrètes protégées par un mot de passe et, si vous le voulez, la
  traduction hors ligne et les modèles d'IA locale. Sur l'autre ordinateur, « Importer une installation » contrôle
  chaque fichier et recrée J-ed à l'identique, clés d'API comprises, IA locale aussi si l'ancienne installation s'en
  servait. De Windows vers Linux aussi, et l'inverse (aide « Passer J-ed sur un autre ordinateur »).
- **Prévenir avant un changement d'ordinateur** (Administration → Sauvegardes) : chaque compte qui a des clés d'API
  reçoit une notification l'invitant à en garder une copie.
- **Clés d'API « à ressaisir »** : une clé qui ne peut pas être lue après une restauration (par exemple sur un autre
  ordinateur) n'est jamais effacée ; elle porte l'étiquette « À ressaisir » et son titulaire est prévenu. Sur le même
  ordinateur, l'assistant propose de reprendre la clé de chiffrement de l'installation d'origine : rien à ressaisir.
- **Activer l'IA locale** : l'aide « Moteurs locaux » le montre pas à pas, sous Windows et sous Linux. Sous Linux,
  le fichier de réglages `.env` est maintenant écrit comme les autres fichiers Linux : il se modifie sans surprise
  avec les outils habituels.
- **Plus sûr après un changement d'ordinateur** : l'historique des installations et les vérifications distinguent
  ce qui vient de l'ancien ordinateur ; vous êtes prévenu des bonnes clés d'API à ressaisir ; le navigateur ne
  remplit plus de lui-même les champs de clé avec un mot de passe mémorisé.
- **Nom des sauvegardes** : il dit la version de J-ed et le système (par exemple
  `sauvegarde-20261204-101500-full-2.0.4-windows.tar`) ; avant une restauration, l'assistant affiche d'où vient la
  sauvegarde.

## Version 2.0.3 (2 décembre 2026)

J-ed **sous Linux** (Ubuntu), avec les mêmes garde-fous que sous Windows. Aucun changement de vos données.

- **L'assistant J-ed sous Linux** : un menu dans le Terminal (`j-ed.sh`), jumeau de la fenêtre de Windows (mêmes
  fonctions, même ordre) : installer, mettre à jour (mise à jour sûre, retour automatique), vérifier, sauvegarder,
  restaurer, mot de passe oublié, raccourcis du menu Applications et du Bureau, « Ça ne marche pas » (aide « L'assistant J-ed »).
- **Les mêmes scripts sous Windows et sous Linux** (PowerShell 7 sous Linux) : une seule logique à entretenir.
- **Proxy sous Ubuntu** : l'assistant reprend celui des réglages d'Ubuntu et le donne à Docker pendant la
  construction.
- **Avant de commencer (Linux)** : un guide pas à pas (fichier `AVANT-DE-COMMENCER-LINUX.html` de l'archive) pour
  installer Docker Engine, PowerShell puis J-ed sous Ubuntu, même sans rien connaître à Linux.
- **Plus robuste** : les journaux de Docker ne peuvent plus remplir le disque (taille limitée) ; sous Linux, le
  fichier de réglages `.env`, qui contient les secrets de l'installation, est réservé à votre compte ; quand Docker
  n'est pas installé ou ne répond pas, les scripts le disent clairement, sans message d'erreur en anglais.
- **Sauvegardes d'un système à l'autre** : une sauvegarde faite sous Windows se restaure sous Linux, et inversement
  (essayé dans les deux sens).
- **Plus simple au quotidien** : la traduction hors ligne (Argos) fonctionne aussi derrière un proxy ; les raccourcis
  sont aussi posés sur le Bureau, et celui de l'assistant a sa propre icône ; l'assistant signale tout de suite un
  mot de passe trop court ; une mise à jour range la nouvelle version dans un dossier au nom de l'installation (sous
  Windows aussi) ; l'assistant prévient avant d'agir sur un ancien dossier gardé après une mise à jour.

## Version 2.0.2 (24 novembre 2026)

Une version pour installer et entretenir J-ed **sans ouvrir PowerShell**. Aucun changement de vos données.

- **L'assistant J-ed** : un double-clic sur `J-ed.cmd` ouvre une fenêtre qui vérifie l'ordinateur, installe J-ed
  (même une deuxième fois, sur un autre port), le met à jour (au besoin en téléchargeant la dernière version sur
  GitHub), le vérifie, le sauvegarde et le restaure, et retrouve un **mot de passe oublié** (aide « L'assistant
  J-ed »).
- **Proxy** : l'assistant reprend le proxy de Windows et vérifie que Docker joint Internet.
- **Avant de commencer** : un guide pas à pas (fichier `AVANT-DE-COMMENCER.html` de l'archive) pour installer
  WSL, Docker Desktop puis J-ed, même sans rien connaître à Docker.
- **« Ça ne marche pas »** prépare un compte rendu à envoyer, sans aucun mot de passe.
- **Première configuration** : un double clic sur le bouton de création du compte ne provoque plus d'erreur ; la
  traduction hors ligne n'est plus proposée quand elle n'a pas été installée.

## Version 2.0.1 (23 novembre 2026)

Une petite version, sans changement de vos données : une mise à jour plus sûre et la licence de J-ed.

- **Une mise à jour qui ne laisse plus J-ed arrêté.** Le script prépare la nouvelle version pendant que
  l'ancienne fonctionne encore. Si Docker n'arrive pas à télécharger (pas d'Internet, proxy), il s'arrête sans
  rien avoir arrêté. Si la nouvelle version ne démarre pas, il revient tout seul à l'ancienne (**retour
  automatique**). Chaque mise à jour laisse un **journal** dans le dossier des sauvegardes, et un code qui dit ce
  qui s'est passé (aide « Mettre à jour J-ed »).
- **J-ed est un logiciel libre**, sous la licence **GNU AGPL v3 ou toute version ultérieure** : page « À propos »
  et lien **Code source** en bas de chaque page.
- **Tests automatiques** : à chaque modification publiée, GitHub relance tous les tests de J-ed.

## Version 2.0.0 (19 novembre 2026)

Une version de consolidation : J-ed devient plus sûr, travaille seul la nuit, résume, et s'explique lui-même.

- **Un nouveau nom, J-ed**, et un logo. Une page « À propos » donne la version et l'origine du projet.
  Administration et Dysfonctionnements passent dans le menu à votre nom (administrateur).
- **Trois statuts par notice**, sans confusion possible : notice disponible, document consultable, IIIF. Le
  manifeste IIIF peut être vérifié d'un clic. Les statuts figurent dans les filtres, les tris et les exports.
- **Notifications** : une fenêtre et un compteur vous préviennent quand une tâche se termine, se met en pause ou
  échoue, et l'administrateur quand un dysfonctionnement apparaît.
- **Tâches et file de nuit** : chaque traduction est une tâche que l'on peut lancer tout de suite, programmer, ou
  placer dans la file de nuit ; pause, reprise sans rien renvoyer, compte rendu du matin. « Traduire maintenant »
  sur la fiche et dans la Bibliothèque. Page « Traductions effectuées ».
- **Plafonds** : un plafond atteint met la tâche en pause ; J-ed ne change jamais de moteur de lui-même.
- **Argos installé d'office**, la traduction japonais → français s'installe en un clic, avec une traduction d'essai.
- **Choix du modèle d'IA dans une liste** tirée du fournisseur, avec le tarif estimé quand il est connu.
- **Résumés IA** : résumé court, détaillé ou fiche d'analyse, toujours dans votre langue, depuis la fiche, la
  Bibliothèque ou l'atelier ; enchaînés aux traductions si vous le souhaitez.
- **IA locale** facultative : une IA gratuite qui travaille sur votre ordinateur, pour les résumés.
- **Japonais ancien** : repérage du bungo, du kanbun et du sōrōbun, et moteur choisi pour eux.
- **Documents et nouvelles sources** : **Aozora Bunko** (plus de 17 000 œuvres) dont le texte intégral se lit
  dans J-ed avec ses furigana et s'envoie vers un projet de traduction ; **Waseda** par le catalogue de la NDL ;
  **Kokusho** interrogé dans sa vraie base ; bouton **« Ouvrir le document »** vers la visionneuse de la source ;
  **visionneuse intégrée** facultative ; pour la NDL, J-ed dit si un document numérisé est en accès libre.
- **Jeu d'essai fictif** et procédure « Essayer J-ed », pour découvrir l'application ou vérifier une nouvelle
  version (Administration → Jeu d'essai).
- **Rapidité mesurée** sur l'ordinateur (commande `mesurer_performances`) ; doublons trouvés aussi dans une
  grande base.
- **Aide intégrée** : une page d'aide par écran (bouton **?**), une recherche, un lexique, cet historique, et une
  rubrique « Installation et mises à jour » (mettre à jour, vérifier, dépanner).
- **Installation** : mise à jour en une commande (`mettre-a-jour.ps1`), vérification automatique
  (`verifier-j-ed.ps1`), page « État de l'installation », sauvegardes copiées dans un dossier de Windows, réglage
  automatique selon la puissance de l'ordinateur.

## Version 1.3.0 (14 novembre 2026)

Le module de **traduction**.

- Moteurs : DeepL, Google Traduction, Argos Translate (sur l'ordinateur) et IA en ligne, choisis dans
  Traduction → Moteurs, avec le résumé des conditions de chaque service avant le premier envoi.
- Traduction des notices (titre, description, sujets, lieu), validée avant d'apparaître sur la fiche.
- Projets de traduction : documents découpés en segments, atelier à deux colonnes, versions, validation,
  projets confidentiels.
- Glossaires (import et export CSV, envoi à DeepL) et mémoire de traduction.
- Exports bilingues : texte, Markdown, CSV, Word en tableau.
- Évaluation des moteurs côte à côte et page de consommation.

## Version 1.2.0 (13 novembre 2026)

- Nouvelles sources : CiNii Research, Archives nationales par Japan Search, outil pour trouver une base Japan
  Search.
- Recherche : état clair de chaque source (résultats, aucun résultat, indisponible…), variantes de graphie libres,
  filtre « document numérisé », tri par auteur et par institution.
- Journal des dysfonctionnements : enregistrement automatique, regroupement, suivi, analyse, export.
- Installation d'essai séparée de l'installation principale.

## Version 1.1 (novembre 2026)

La première version complète : recherche dans plusieurs catalogues japonais, Bibliothèque, dossiers partagés,
fiches avec versions et provenance, fonctions IA, exports (Word, PDF, texte, JSON, CSV, site HTML), mises à jour des
sources et imports, comptes et rôles, sauvegardes.
