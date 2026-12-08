---
titre: Mes sessions ouvertes
rubrique: Premiers pas
ordre: 35
public: tous
ecrans: accounts:my_sessions
resume: Voir où votre compte est connecté, fermer les autres sessions, et comprendre les déconnexions automatiques.
---
Menu à votre nom → **Mes sessions ouvertes**. Chaque ligne est un navigateur où votre compte est connecté : le
navigateur et le système, « sur l'ordinateur de J-ed » ou « depuis le réseau local » (avec l'adresse de l'autre
ordinateur), la date de connexion et la dernière activité. La session que vous utilisez porte la mention **cette
session**. Aucun mot de passe ni jeton n'est affiché.

- **Fermer** : ferme une autre session. Le navigateur concerné revient à la page de connexion.
- **Fermer les autres sessions** : ne garde que celle-ci. Si vous voyez un navigateur que vous ne reconnaissez pas,
  fermez-le puis changez votre mot de passe (**Mon compte**) : changer le mot de passe ferme aussi les autres sessions.

## Une seule session à la fois

Par défaut, un compte n'est connecté qu'à **un seul endroit à la fois** : une nouvelle connexion ferme la précédente,
**même dans un autre navigateur du même ordinateur** (Firefox puis Edge, par exemple). Le navigateur précédent
revient à la page de connexion, qui affiche : « Votre session a été fermée : ce compte s'est connecté ailleurs. »

C'est pourquoi **chaque personne a son propre compte** : deux personnes qui partageraient un compte se
déconnecteraient l'une l'autre. L'administrateur peut autoriser plusieurs sessions à la fois, pour toute
l'installation ou pour un compte (voir plus bas).

## Déconnexion sans activité (autres ordinateurs du réseau)

Quand J-ed est montré sur le réseau local (voir [Montrer J-ed depuis un autre PC](aide:montrer-j-ed-sur-le-reseau)),
une session ouverte **depuis un autre ordinateur** se ferme après **30 minutes sans activité** (réglage de
l'administrateur). **Sur l'ordinateur où J-ed est installé, jamais.**

- **5 minutes avant**, une fenêtre apparaît en bas à droite : « Vous serez déconnecté dans 5 minutes sans activité »,
  avec le bouton **Rester connecté**. Elle ne s'ajoute pas à la liste de vos notifications.
- Seuls vos **clics, saisies et changements de page** comptent. Les actualisations automatiques (notifications,
  suivi d'une tâche) ne comptent pas.
- Une tâche longue (traduction, export) continue sur le serveur même si la session se ferme : vous retrouvez son
  résultat en vous reconnectant.
- Après la fermeture, la page de connexion affiche : « Session fermée après 30 minutes sans activité ».

Une session dure au plus **12 heures** après la connexion, même avec de l'activité.

## Réglages de l'administrateur

- **Administration → Paramètres** : « Plusieurs sessions à la fois par compte » (désactivé par défaut) et
  « Déconnexion sans activité (postes du réseau local) » : jamais, 15 min, 30 min (par défaut), 1 h, 2 h ou 4 h.
- **Administration → Comptes**, fiche d'un compte : une règle différente pour ce compte (« Comme l'installation » par
  défaut), et la liste de ses sessions ouvertes, avec un bouton **Fermer** pour chacune.
- Désactiver un compte, supprimer ses données personnelles ou changer son mot de passe depuis l'assistant J-ed ferme
  ses sessions.
