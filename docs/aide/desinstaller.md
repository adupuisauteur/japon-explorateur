---
titre: Désinstaller J-ed
rubrique: Installation et mises à jour
ordre: 25
public: admin
resume: Retirer une installation de J-ed de l'ordinateur, après une dernière sauvegarde, en gardant ses données ou en effaçant tout.
---
Dans l'**assistant J-ed** (fenêtre sous Windows, menu sous Linux) : choisissez l'installation, puis **Opérations de
maintenance → Désinstaller…** (choix `13` du menu sous Linux). L'installation doit être **en marche** : la dernière
sauvegarde se fait avec J-ed démarré.

## D'abord : la dernière sauvegarde

Rien n'est désinstallé sans une **dernière sauvegarde vérifiée**, copiée hors de Docker, dans le dossier que vous
choisissez (clé USB, disque externe, dossier des sauvegardes…). Ce dossier ne peut pas être dans l'installation qui
part. Deux choix :

- **Dossier de migration** (conseillé) : la sauvegarde **et les deux clés secrètes** de l'installation, protégées par
  un mot de passe si vous en donnez un, avec un mode d'emploi. C'est le même dossier que « Exporter l'installation » :
  il permet de réinstaller J-ed ailleurs avec tout, clés d'API comprises (voir
  [Passer J-ed sur un autre ordinateur](aide:changer-d-ordinateur)).
- **Copie de la sauvegarde seulement** : la base et les fichiers ; restaurée ailleurs, les clés d'API des
  utilisateurs seront à saisir de nouveau.

## Ensuite : deux façons de désinstaller

L'assistant montre d'abord un **récapitulatif** de tout ce qui sera fait. Dans les deux cas :

- J-ed est arrêté, ses conteneurs sont retirés ;
- s'il était montré sur le réseau local, il revient d'abord au mode local ;
- son dossier, et ses anciens dossiers gardés après des mises à jour, vont à la **Corbeille** (récupérables) ; un
  dossier qui contient une sauvegarde est gardé ;
- ses raccourcis « J-ed - … » sont retirés ; le raccourci « Assistant J-ed » aussi, s'il lançait cette installation ;
- l'installation sort de la liste de l'assistant ;
- les images Docker de ses versions sont enlevées si plus rien ne s'en sert.

**(a) En gardant les données** (conseillé) : les données de J-ed restent dans Docker. Vous pouvez **revenir en
arrière** : remettez le dossier depuis la Corbeille, puis « Ajouter une installation… » et « Démarrer » : J-ed
repart avec ses données. Tant que ces données existent, une **nouvelle** installation du même nom est refusée.

**(b) Tout effacer** : en plus, les données de **cette installation seulement** sont effacées **pour de bon** (base,
fichiers, paquets de traduction, modèles d'IA locale). Il faut taper le mot `SUPPRIMER` ; toute autre réponse annule.
Les autres installations ne sont jamais touchées.

Pour l'**installation protégée** (celle de vos données réelles), il faut aussi taper **son nom**.

## Ce qui n'est jamais touché

- le **dossier des sauvegardes** et la dernière sauvegarde ;
- les **autres installations** et leurs données ;
- Docker lui-même (Docker Desktop ou Docker Engine) : il se désinstalle à part, si vous le souhaitez.

Un journal `desinstallation-….log` est écrit à côté des installations. Si un élément n'a pas pu être retiré (par
exemple un dossier sans Corbeille, sur une clé USB), l'assistant le dit et le garde.

Voir aussi [L'assistant J-ed](aide:assistant-j-ed), [Faire du ménage](aide:faire-du-menage) et
[Sauvegardes et restauration](aide:sauvegardes).
