---
titre: Sauvegardes et restauration
rubrique: Administration
ordre: 30
public: admin
ecrans: backups:list
resume: Sauvegarder, vérifier, copier hors de Docker, restaurer.
---
Administration → **Sauvegardes**. Une sauvegarde contient la base complète, les fichiers d'import, les archives, les
exports et un manifeste d'empreintes.

- **Créer une sauvegarde**, ou laisser faire la sauvegarde automatique (Paramètres).
- **Sauvegarde automatique** (2.0.5) : chaque nuit à 2 h 23. Si J-ed ne tournait pas à cette heure-là (ordinateur
  éteint ou en veille), elle est **rattrapée** : dans l'heure qui suit le démarrage de J-ed, s'il n'a fait aucune
  sauvegarde complète depuis 24 heures, il en fait une. Jamais pendant les premières minutes après le démarrage
  (Docker et J-ed peuvent être longs à démarrer), ni pendant une autre sauvegarde.
- **Automatique ou manuelle** (2.0.5) : la liste l'indique pour chaque sauvegarde, et le nom des sauvegardes
  automatiques contient `auto`, par exemple `sauvegarde-20261209-022300-full-auto-2.0.5-windows.tar`.
- **Combien sont gardées** (2.0.5) : J-ed garde les **14 dernières sauvegardes automatiques** (réglable dans les
  Paramètres) et efface les plus anciennes. Il **n'efface jamais une sauvegarde manuelle** : celles que vous créez,
  et celles faites avant une mise à jour ou une restauration.
- **Vérifier** : contrôle l'intégrité. Une sauvegarde non vérifiée n'est pas considérée comme fiable.
- **Copie hors de Docker** : avec `DOSSIER_SAUVEGARDES=C:\chemin\vers\sauvegardes` dans `.env`, chaque sauvegarde est
  copiée dans ce dossier de Windows. Le script de mise à jour le règle pour vous.
- J-ed ne supprime **jamais** ces copies : faites le ménage vous-même si la place manque. L'assistant montre la
  place qu'elles prennent : [Place occupée](aide:place-occupee).
- **Nom des fichiers** (2.0.4) : date, type, version de J-ed et système, par exemple
  `sauvegarde-20261203-061000-full-2.0.4-windows.tar`. Le système apparaît après la mise à jour en 2.0.4. Les
  anciennes sauvegardes gardent leur nom ; l'assistant lit leur origine dans leur contenu.
- **Changer d'ordinateur** : le cadre « Prévenir avant un changement d'ordinateur » demande aux titulaires de clés d'API d'en garder une
  copie. Toute la démarche est dans [Passer J-ed sur un autre ordinateur](aide:changer-d-ordinateur).

## Restaurer

**Restaurer…** remplace la base actuelle par celle de la sauvegarde. Les fichiers de la sauvegarde sont ajoutés ou
remplacés ; les plus récents sont conservés. J-ed crée d'abord une **sauvegarde de sécurité**, puis demande de taper
`RESTAURER`. Tout ce qui a été saisi après la sauvegarde restaurée est perdu.

**Une sauvegarde d'une version plus ancienne** de J-ed (par exemple faite par la 2.0.2) se restaure dans une version
plus récente : toute la base est remplacée par celle de la sauvegarde, puis J-ed la met à niveau, comme lors d'une
mise à jour (les tables ajoutées depuis sont créées vides, les nouveaux réglages prennent leur valeur par défaut).
Depuis la 2.0.5 seulement : avec la 2.0.4, une sauvegarde de la 2.0.2 ou de la 2.0.3 était refusée, sans dommage
(« base inchangée »). L'inverse est refusé : une sauvegarde faite par une version **plus récente** que
l'installation ; mettez d'abord l'installation à jour.

Le **guide d'installation** décrit aussi la restauration en ligne de commande, quand J-ed ne démarre plus.

## Clés d'API après une restauration

Les clés d'API (IA, DeepL, Google) sont chiffrées avec la clé `AI_KEYS_ENCRYPTION_KEY` du fichier `.env`, qui n'est
**jamais** dans la sauvegarde. Chaque sauvegarde en note seulement une **empreinte**, qui permet de la reconnaître
sans la révéler.

| Situation | Clés d'API |
| --- | --- |
| Mise à jour (assistant, menu ou script) | Gardées : le `.env` est repris |
| Restauration dans la même installation | Gardées : même clé de chiffrement |
| Restauration dans une autre installation du même ordinateur | Gardées si vous acceptez la reprise de la clé proposée par l'assistant ou le menu |
| Restauration sur un autre ordinateur | « À ressaisir », sauf si vous recopiez la ligne `AI_KEYS_ENCRYPTION_KEY` de l'ancienne installation |

Une clé illisible ici n'est **jamais effacée** : elle est marquée **« À ressaisir »** au démarrage de J-ed, n'est
plus proposée, et **son titulaire est prévenu** par une notification. Pour la rendre de nouveau utilisable sans
rien ressaisir :

1. ouvrez le fichier `.env` de l'ancienne installation et copiez la ligne qui commence par `AI_KEYS_ENCRYPTION_KEY=` ;
2. dans le fichier `.env` de cette installation, remplacez la ligne qui commence de la même façon ;
3. dans l'assistant ou le menu, choisissez **Arrêter** puis **Démarrer** (un simple redémarrage ne relit pas le
   fichier `.env`).

Au démarrage, J-ed relit les clés : celles qui redeviennent lisibles sont de nouveau utilisables (« Non testée »).
La page [État de l'installation](aide:etat-de-l-installation) et « Vérifier » comptent les clés à ressaisir.
