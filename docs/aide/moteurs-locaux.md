---
titre: Argos et IA locale
rubrique: Traduire et résumer
ordre: 110
public: editeur
ecrans: translation:local_engines
resume: Les deux moteurs gratuits qui travaillent sur votre ordinateur.
---
Traduction → **Moteurs locaux**. Les installations sont faites par l'administrateur ; chacun peut consulter l'état.

## Argos Translate (traduction)

Argos fait partie de l'installation standard. Il traduit sans Internet, gratuitement.

### Une traduction en deux temps, par l'anglais

Argos ne traduit **pas directement** du japonais au français. Il fait deux traductions à la suite :

1. du **japonais vers l'anglais** (paquet ja → en) ;
2. puis de **l'anglais vers le français** (paquet en → fr).

Vous ne voyez que le résultat français. Les conséquences :

- **les erreurs s'additionnent** : une ambiguïté mal résolue en anglais est reprise, parfois aggravée, en français ;
- **les noms propres et les titres anciens** sont souvent pris pour des mots ordinaires, puis traduits. Exemple
  constaté : le titre 今様源氏小倉百人一首 devient « M. Yuichi Kokura » ; un nom de collection (九曜文庫) devient un
  nombre ; un nom de lieu devient un mot courant ;
- Argos **n'utilise pas les glossaires**.

À retenir : lisez toujours l'original à côté ; rejetez les propositions manifestement fausses (bouton
**Rejeter**) ; pour un titre, un nom ou un texte important, préférez DeepL ou une IA quand vous êtes en ligne. Si
vous lisez l'anglais, l'étape anglaise est souvent plus fidèle que le français final : une traduction vers
l'anglais seul est envisagée dans une prochaine version.

- **Installer la traduction japonais → français** : récupère les paquets de langues (environ 200 Mo, une seule
  fois), après confirmation.
- **Traduction d'essai Argos** (page « État de l'installation ») : vérifie qu'Argos répond. Elle est aussi faite
  automatiquement deux minutes après une installation ou une mise à jour.
- Qualité : un bon premier jet, à relire. Conseillé pour la file de nuit et les projets confidentiels.

## IA locale (Ollama) : facultative

Une IA qui tourne sur votre ordinateur : gratuite, et rien ne quitte l'ordinateur. Elle fait les **résumés IA**
et, si vous la choisissez, des traductions par IA. Plus lente qu'une IA en ligne, et de qualité moindre.

**Activer l'IA locale** (administrateur, une seule fois par installation). Une installation **importée** d'un
autre ordinateur où l'IA locale servait l'a déjà : passez à « Choisir un modèle ».

Le plus simple (2.0.5) : dans l'**assistant J-ed**, choisissez l'installation, puis **Opérations de maintenance →
IA locale : ajouter ou retirer** (sous Linux : choix `10`, puis `12`). L'assistant garde une copie du fichier
`.env`, ajoute `ollama` à sa ligne `COMPOSE_PROFILES` (rien d'autre ne change), relance J-ed **depuis son dossier
en service** et écrit un journal (`ia-locale-….log`) dans ce dossier. En cas d'échec, il remet le fichier comme
avant. La première fois, Docker télécharge l'image d'Ollama (plus d'un Go : plusieurs minutes).

**Retirer l'IA locale** se fait par le même bouton. Ses **modèles sont gardés** (l'assistant dit la place qu'ils
prennent) : si vous la remettez plus tard, elle les retrouve. Pour libérer cette place,
[Faire du ménage](aide:faire-du-menage) propose une ligne « Modèles d'IA locale », **non cochée** : il faut la cocher
vous-même, et les modèles sont alors effacés pour de bon.

**Le dossier en service.** Après une mise à jour, l'ordinateur garde l'ancien dossier (`jed-2.0.4` à côté de
`jed-2.0.5`, par exemple, ou un dossier terminé par `-2`, `-3`…). Seul le **dossier en service** compte : c'est
celui d'où Docker a lancé J-ed. L'assistant le trouve tout seul ; dans sa liste, c'est la ligne **« en marche »**,
les autres sont marquées **« ancien dossier »**. Si vous faites le réglage à la main, faites-le dans ce dossier-là :
un `docker compose up -d` lancé depuis un ancien dossier y rattache des conteneurs de J-ed. L'assistant le
signale alors (**« dossiers mélangés »**) et propose de **remettre en ordre** : les conteneurs sont recréés depuis le
dossier en service, sans toucher aux données. Pour voir, dans un terminal, d'où viennent les conteneurs (la liste
est longue : cherchez `working_dir`) :

```
docker ps --format "{{.Names}}  {{.Labels}}"
```

[Attendu : une ligne par conteneur ; pour ceux de J-ed, `com.docker.compose.project.working_dir=` est suivi du
même dossier, le dossier en service]

**À la main** (si vous préférez, ou sans l'assistant). Le principe : dans le fichier `.env` du dossier en service,
la ligne `COMPOSE_PROFILES` doit contenir `ollama`, par exemple :

```
COMPOSE_PROFILES=argos,ollama
```

Une seule ligne `COMPOSE_PROFILES` dans tout le fichier : s'il y en a deux, seule la dernière compte (la
vérification le signale). Les lignes qui commencent par `#` sont des commentaires : elles ne comptent pas. Ensuite,
J-ed est relancé avec `docker compose up -d`, **depuis le dossier en service**. Les mises à jour gardent ce
réglage.

**Sous Windows**, pas à pas :

1. Ouvrez le dossier en service dans l'Explorateur : celui qui contient `docker-compose.yml` et `.env`.
2. Faites une copie du fichier `.env` (copier, coller : `.env - Copie`) : elle permet de revenir en arrière.
3. Clic droit sur `.env` → Ouvrir avec → Bloc-notes. Ajoutez `,ollama` au bout de la ligne
   `COMPOSE_PROFILES=…` (sans espace), enregistrez, fermez.
4. Dans la barre d'adresse de l'Explorateur, tapez `powershell` puis Entrée : une fenêtre s'ouvre dans ce dossier.
   Tapez `docker compose up -d`. À la fin, une ligne `…-ollama-1  Started` apparaît.

**Sous Linux**, dans un terminal, une commande à la fois (remplacez `jed-2.0.5` par le dossier en service, dans
`~/J-ed`) :

1. Aller dans le dossier en service (rien ne s'affiche) :
   ```
   cd ~/J-ed/jed-2.0.5
   ```
2. Garder une copie du fichier (rien ne s'affiche) :
   ```
   cp .env .env.avant-ollama
   ```
3. Ajouter `,ollama` au bout de la ligne, **une seule fois** (rien ne s'affiche) :
   ```
   sed -i 's/^COMPOSE_PROFILES=\([^\r]*\)/COMPOSE_PROFILES=\1,ollama/' .env
   ```
4. Vérifier : une seule ligne, qui se termine par `,ollama` (par exemple `COMPOSE_PROFILES=argos,ollama`) :
   ```
   grep '^COMPOSE_PROFILES' .env
   ```
5. Relancer J-ed. À la fin, une ligne `…-ollama-1  Started` apparaît :
   ```
   docker compose up -d
   ```

On peut aussi ouvrir `.env` avec l'éditeur de texte (dans Fichiers, Ctrl+H affiche les fichiers cachés), jamais en
`sudo`. En cas de doute, remettez la copie à la place du fichier et relancez `docker compose up -d`.

Enfin, **Vérifier** (assistant J-ed ou menu Linux, 6) : la ligne « IA locale » doit dire « service Ollama démarré ».

**Choisir un modèle** : section « IA locale », la liste indique la taille de chaque modèle et la mémoire nécessaire.
Cochez « télécharger … depuis Internet », puis **Installer**. Le téléchargement est suivi (pourcentage) et reprend
s'il est coupé. À la fin, un **résumé d'essai** vérifie que tout marche.

Ensuite : Traduction → Moteurs → **Résumés IA** → « IA locale » et le modèle installé.

**Traduire avec l'IA locale** : Traduction → Moteurs, choisissez les trois réglages ensemble, puis Enregistrer :

1. Moteur (par défaut, ou deuxième moteur) : **Intelligence artificielle** ;
2. Fournisseur IA : **IA locale (Ollama, sur cet ordinateur)** ;
3. Modèle IA : le modèle installé.

Le fournisseur et le modèle ne servent qu'avec le moteur « Intelligence artificielle » : avec un autre moteur,
J-ed ne les garde pas, et le dit. Avec l'IA locale, ce moteur fonctionne sans Internet : rien ne quitte
l'ordinateur.

## Argos ou IA ?

- **Argos** : rapide, même sur un ordinateur modeste, et sans invention. Quand il se trompe, le français est
  maladroit et l'erreur se voit. C'est le bon choix pour comprendre vite de quoi parle une notice, et pour traduire
  en quantité (file de nuit).
- **Une IA** (locale ou en ligne) traduit directement du japonais au français et tient mieux compte du contexte ;
  elle sait aussi résumer. Mais elle peut écrire une phrase fluide et **fausse**, ou ajouter un détail absent du
  texte : relisez toujours une traduction par IA en la comparant au texte japonais. L'IA locale est lente sans carte
  graphique (souvent plusieurs dizaines de secondes par notice) et un petit modèle reste inégal en japonais,
  surtout ancien.
- En pratique : Argos par défaut ; une IA pour les quelques textes importants, en vérifiant le résultat. Pour juger
  sur vos propres données, traduisez la même notice avec les deux et comparez.

**Mémoire** : un modèle moyen occupe environ 4 Go pendant un résumé, puis quitte la mémoire après 5 minutes sans
demande. Argos et l'IA locale ne tiennent pas toujours ensemble en mémoire : J-ed évite de les faire travailler en
même temps la nuit.
