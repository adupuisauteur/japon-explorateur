---
titre: Démarrer J-ed avec l'ordinateur
rubrique: Installation et mises à jour
ordre: 24
public: admin
resume: Retrouver J-ed prêt après l'allumage de l'ordinateur, et savoir pourquoi il faut parfois patienter quelques minutes.
---
J-ed fonctionne dans **Docker**. Quand Docker démarre avec l'ordinateur, J-ed redémarre **tout seul** avec lui :
il n'y a rien d'autre à régler. Une seule exception : une installation arrêtée avec **Arrêter** reste arrêtée
jusqu'à ce que vous choisissiez **Démarrer**.

L'**assistant J-ed** dit, dans les **prérequis**, si c'est déjà réglé (ligne « Démarrage avec Windows » ou
« Démarrage avec l'ordinateur »). Il ne change pas ce réglage lui-même : c'est à vous de décider.

## Sous Windows

Dans **Docker Desktop** : la roue dentée (**Settings**), puis **General**, cochez **Start Docker Desktop when you
sign in to your computer**, puis **Apply**. Docker Desktop démarre alors à chaque ouverture de votre session
Windows, et J-ed avec lui.

Si l'assistant écrit « Inconnu », il n'a pas trouvé le fichier de réglages de Docker Desktop (son emplacement
dépend de la version) : regardez directement la case dans Docker Desktop.

## Sous Ubuntu

Docker Engine démarre en général avec l'ordinateur dès son installation. Pour le vérifier :

```
systemctl is-enabled docker
```

[Attendu : `enabled`]

Si la réponse est `disabled`, cette commande le fait démarrer avec l'ordinateur (mot de passe de votre compte
demandé) :

```
sudo systemctl enable docker
```

[Attendu : une ligne « Created symlink… », ou rien]

## Après l'allumage : patienter quelques minutes

Juste après l'allumage, Docker puis J-ed peuvent mettre **plusieurs minutes** à être prêts (davantage sur un
ordinateur modeste) : la page de J-ed ne répond pas encore, c'est normal. Attendez, puis rechargez la page.

Si l'assistant est ouvert pendant ce temps, il affiche **« Docker démarre… »** et attend (jusqu'à cinq minutes)
au lieu de signaler une panne. Les sauvegardes automatiques attendent aussi que J-ed soit démarré depuis un moment
avant de rattraper une sauvegarde manquée.

Voir aussi [L'assistant J-ed](aide:assistant-j-ed) et [Sauvegardes et restauration](aide:sauvegardes).
