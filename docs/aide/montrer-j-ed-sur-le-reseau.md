---
titre: Montrer J-ed depuis un autre PC
rubrique: Installation et mises à jour
ordre: 25
public: admin
resume: Ouvrir J-ed depuis les autres ordinateurs de la maison ou du bureau, en HTTPS, puis revenir au mode local.
---
Par défaut, J-ed n'est joignable que depuis l'ordinateur où il est installé (**mode local**). Le **mode réseau local**
le montre aux autres ordinateurs du même réseau (même box, même Wi-Fi) : chacun l'ouvre dans son navigateur, en
**HTTPS**, par le port **8443**. Rien n'est ouvert vers Internet : J-ed refuse toute adresse qui n'est pas celle d'un
réseau local.

- **Plusieurs ordinateurs** peuvent ouvrir J-ed en même temps.
- **Une personne, un compte** : chaque personne se connecte avec son propre compte J-ed (créé par l'administrateur,
  voir [Comptes et rôles](aide:comptes-et-roles)). Ne partagez pas un compte : ses clés d'API, sa bibliothèque et
  son historique sont personnels, et un compte n'est connecté qu'à un seul endroit à la fois (voir
  [Mes sessions ouvertes](aide:sessions-ouvertes)). Depuis un autre ordinateur, la session se ferme après
  30 minutes sans activité.
- **Un seul port réseau** pour l'ordinateur : une seule installation peut être montrée à la fois. Si une autre l'est
  déjà, l'assistant propose de la remettre d'abord en mode local.

## Montrer J-ed sur le réseau local

Sur l'ordinateur où J-ed est installé, dans l'assistant J-ed : choisissez l'installation dans la liste, puis
**Opérations de maintenance → Montrer J-ed sur le réseau local** (sous Linux : menu 10, puis 7).

1. Choisissez l'**adresse IP** de l'ordinateur à donner aux autres, s'il en a plusieurs (Wi-Fi et câble, par
   exemple). Les adresses par le **nom de l'ordinateur** sont toujours proposées en plus.
2. Cliquez sur **Montrer sur le réseau**. J-ed redémarre (une à deux minutes) avec son relais HTTPS.
3. **Pare-feu de Windows** : la première fois, l'assistant crée la règle « J-ed – réseau local (port 8443) »,
   réservée aux réseaux **privés**. Windows demande votre accord : répondez **Oui**.
4. La fenêtre finale donne les **adresses** à taper sur les autres ordinateurs (bouton **Copier l'adresse**). Sur le
   **Bureau**, l'assistant a posé le **certificat** (`J-ed-certificat-reseau-….crt`) et son **mode d'emploi**
   (`J-ed-reseau-LISEZ-MOI-….html`). Sous Ubuntu, les deux fichiers sont aussi dans **Fichiers → Dossier
   personnel → J-ed** : c'est de là qu'ils se copient le plus facilement vers un autre ordinateur ou une clé USB
   (un fichier du Bureau d'Ubuntu ne se copie pas toujours directement).

Un rappel orange (une ligne jaune sous Linux) reste affiché à l'accueil de l'assistant tant que J-ed est montré sur
le réseau.

## Sur chaque autre ordinateur

1. Copiez-y le certificat et le mode d'emploi (clé USB, dossier partagé…).
2. Ouvrez le mode d'emploi et suivez-le : il explique comment **importer le certificat**, une seule fois, pour
   Windows (Edge, Chrome), Firefox et Ubuntu. Sans ce certificat, le navigateur affiche « Votre connexion n'est pas
   privée ». Le mode d'emploi donne aussi l'**empreinte** du certificat, pour vérifier que c'est le bon.
3. Tapez l'une des adresses (par exemple `https://nom-du-pc.local:8443`), puis connectez-vous avec **votre** compte.

Le certificat ne change pas tant que l'installation existe : il reste valable après une mise à jour de J-ed, après
un retour au mode local et si vous montrez J-ed de nouveau plus tard.

## Revenir au mode local

**Opérations de maintenance → Revenir au mode local** (le même bouton change de nom quand J-ed est montré). Les
autres ordinateurs ne peuvent plus ouvrir J-ed ; sur l'ordinateur de J-ed, rien ne change. Rien n'est effacé. La
règle du pare-feu est gardée : plus rien n'écoute sur ce port. Comme à l'ouverture, l'écran montre un résumé et le
détail va dans le journal `reseau-local-….log` du dossier de l'installation (2.0.5).

## Si l'adresse IP change

Une box redémarrée peut donner une autre adresse IP à l'ordinateur. Les adresses par le nom de l'ordinateur marchent
encore ; pour l'adresse en chiffres : **Opérations de maintenance → Revenir au mode local → Mettre à jour les
adresses**. J-ed reste montré sur le réseau, avec la nouvelle adresse. **Vérifier** (et le rappel de l'accueil)
signalent ce changement.

## Ce que dit « Vérifier »

[Vérifier l'installation](aide:verifier-l-installation) ajoute des lignes au chapitre « Docker et conteneurs » :

| Ligne | Ce qu'elle veut dire |
| --- | --- |
| Réseau local : mode local | J-ed n'est joignable que depuis cet ordinateur (normal) |
| Réseau local : ouvert aux autres ordinateurs | Le relais HTTPS répond ; les adresses sont rappelées |
| Réseau local : relais arrêté | Les autres ordinateurs ne joignent pas J-ed : démarrez J-ed (`docker compose up -d`) |
| Adresse IP | L'ordinateur n'a plus l'adresse donnée aux autres : mettez à jour les adresses |
| Pare-feu de Windows | La règle « J-ed – réseau local (port 8443) » manque : mettez à jour les adresses, elle est recréée |
| Type de réseau | Le réseau est « public » dans Windows : son pare-feu bloque J-ed (voir ci-dessous) |

## Réseau « public » ou « privé »

Windows classe chaque réseau en **public** (café, gare, hôtel : l'ordinateur s'y cache) ou **privé** (maison,
bureau). Sur un réseau public, le pare-feu bloque J-ed, et c'est voulu. Si c'est votre réseau de la maison ou du
bureau : **Paramètres → Réseau et Internet**, choisissez le réseau (Wi-Fi ou Ethernet), puis **Type de profil
réseau : Privé**. L'assistant ne change jamais ce réglage lui-même. Sur un réseau d'entreprise, demandez au service
informatique d'autoriser le port 8443.

Sous Ubuntu, si le pare-feu ufw est actif, autorisez le port : `sudo ufw allow 8443/tcp`.

## Si l'autre ordinateur passe par un proxy

Sur un réseau d'entreprise ou d'école, le navigateur passe souvent par un **proxy**, qui ne sait pas joindre les
ordinateurs de votre réseau : l'autre ordinateur affiche alors une page d'erreur du proxy, ou attend sans fin, alors
que « Vérifier » ne signale rien. Sur **l'autre ordinateur**, ajoutez l'adresse de J-ed aux exceptions du proxy, par
exemple `192.168.1.20;*.local` (l'adresse en chiffres, puis les noms en `.local`) :

- **Windows** : Paramètres → Réseau et Internet → Proxy → « Configuration manuelle du proxy » (bouton Configurer ou
  Modifier, selon la version de Windows) ; zone des adresses pour lesquelles le proxy n'est pas utilisé (entrées
  séparées par des points-virgules) ; Enregistrer.
- **Ubuntu** : Paramètres → Réseau → Proxy réseau → « Hôtes à ignorer » (entrées séparées par des virgules).
- **Firefox réglé à part** : Paramètres → Général → Paramètres réseau → « Paramètres… » → « Pas de proxy pour ».

Fermez puis rouvrez le navigateur. Le mode d'emploi posé sur le Bureau le rappelle (« Si ça ne marche pas »).
