---
titre: Place occupée
rubrique: Installation et mises à jour
ordre: 22
public: admin
resume: Voir la place que prennent J-ed, ses sauvegardes, la traduction hors ligne et l'IA locale, sans rien modifier.
---
Dans l'**assistant J-ed** (fenêtre sous Windows, menu sous Linux) : **Opérations de maintenance**, puis **Place
occupée** (choix `10` du menu sous Linux). L'assistant compte la place de **toutes les installations de sa liste**.
**Rien n'est modifié** : c'est seulement une lecture.

Pour chaque installation, il montre :

- le **dossier en service** (le dossier de l'installation, avec son fichier `.env`) ;
- les **anciens dossiers** gardés après une mise à jour (ils servent à revenir en arrière ; on pourra les envoyer à
  la Corbeille avec « Faire du ménage », dans une prochaine version) ;
- ce que l'installation garde **dans Docker** : les **données** (base, fichiers, sauvegardes internes), la
  **traduction hors ligne** (Argos) et l'**IA locale** (modèles), seulement pour ce qui a été activé ;
- le **dossier des sauvegardes** (ligne `DOSSIER_SAUVEGARDES` du fichier `.env`), avec les sauvegardes
  **automatiques** et **manuelles** comptées à part. Celles faites avant la 2.0.5 sont « sans indication ».

Puis, pour tout l'ordinateur : les **images de J-ed** (dont celles gardées avant une mise à jour), le **cache de
construction** de Docker et la **place libre** sur le disque.

## Lire les nombres

- Les tailles sont comptées comme le fait Docker : 1 Go = 1 000 Mo.
- Plusieurs images de J-ed partagent des parties communes : Docker compte ces parties pour chacune, et le total
  réel peut être plus petit.
- Si Docker ne répond pas (par exemple **juste après l'allumage de l'ordinateur** : Docker peut mettre plusieurs
  minutes à démarrer), les tailles dans Docker sont « inconnues ». Le dossier des sauvegardes est quand même compté.
  Recommencez un peu plus tard.

## Le dossier des sauvegardes grossit

J-ed y copie **chaque** sauvegarde et **n'y efface jamais rien**. Avec une sauvegarde automatique par jour, il grossit
régulièrement. Vous pouvez y faire le tri vous-même : gardez au moins les plus récentes et celles faites avant une
mise à jour. Une règle pour effacer automatiquement les plus anciennes copies est prévue plus tard, avec votre accord.

Voir aussi [Sauvegardes et restauration](aide:sauvegardes) et [L'assistant J-ed](aide:assistant-j-ed).
