"""2.0.4 (lot 1) : clés d'API lisibles ou « à ressaisir » sur cette installation.

Critère (note de version 2.0.4, § 4) : « cette installation sait-elle relire la clé ? », et non « même machine ».

- Une clé chiffrée avec une autre clé de chiffrement (sauvegarde restaurée sur une autre installation) est marquée
  « à ressaisir ». Elle n'est **jamais effacée** : si la ligne AI_KEYS_ENCRYPTION_KEY de l'ancienne installation est
  recopiée dans le .env, le contrôle suivant (au démarrage de J-ed) la rend de nouveau utilisable (« non testée »).
  Attention : « docker compose restart » ne relit pas le .env ; il faut « Arrêter » puis « Démarrer »
  (« docker compose up -d »), qui recrée les conteneurs avec la nouvelle valeur.
- Les clés appartiennent à chaque utilisateur : seul leur titulaire peut les ressaisir. Chacun est donc prévenu par
  une notification, une seule fois par passage à « à ressaisir ».
- Aucune clé n'est jamais affichée, renvoyée ni journalisée ici : seuls des nombres et des noms de services sortent.

Les requêtes ne lisent que quelques colonnes présentes depuis la 2.0.0 (identifiant, compte, service, clé chiffrée,
état) et les changements passent par ``update()`` : le contrôle reste possible juste après la restauration d'une
sauvegarde plus ancienne, avant la mise à niveau de la base au redémarrage.
"""
import hashlib
import logging
from dataclasses import dataclass, field

from cryptography.fernet import Fernet, InvalidToken
from django.conf import settings
from django.utils import timezone

logger = logging.getLogger(__name__)

A_RESSAISIR = "a_ressaisir"
#: rappel donné à chaque enregistrement d'une clé d'API (demande de l'utilisateur du 02/12)
GARDER_CLE = ("Gardez-en une copie en lieu sûr : J-ed ne pourra jamais vous la réafficher, et vous pourriez avoir à la "
              "ressaisir après une restauration sur une autre installation ou un changement d'ordinateur.")
#: état donné à une clé « à ressaisir » redevenue lisible : à tester de nouveau, utilisable
RETABLIE = "untested"


@dataclass
class Cle:
    table: str          # "ia" ou "moteur"
    pk: int
    user_id: int
    service: str        # libellé du service (OpenAI, DeepL…)
    status: str
    lisible: bool


@dataclass
class Bilan:
    cles: list = field(default_factory=list)
    cle_absente: bool = False   # AI_KEYS_ENCRYPTION_KEY absente ou invalide : rien n'est évalué

    @property
    def total(self):
        return len(self.cles)

    @property
    def lisibles(self):
        return sum(1 for c in self.cles if c.lisible)

    @property
    def illisibles(self):
        return [c for c in self.cles if not c.lisible]


@dataclass
class Resultat:
    bilan: Bilan
    marquees: list = field(default_factory=list)
    retablies: list = field(default_factory=list)
    notifies: int = 0
    ia_locale_reparee: int = 0   # 2.0.4-rc2 : accès à l'IA locale remis en service (voir SANS_CLE)
    avertissements_retires: int = 0   # 2.0.4-rc5 (R25) : faux « IA locale à ressaisir » de la rc1 marqués lus


def _fernet_de(cle):
    """Fernet d'une clé de chiffrement donnée, ou None si elle est absente ou invalide."""
    if not cle:
        return None
    try:
        return Fernet(cle.encode("ascii") if isinstance(cle, str) else cle)
    except (ValueError, TypeError, UnicodeEncodeError):
        return None


def _lisible(fernet, jeton):
    try:
        fernet.decrypt(jeton.encode("ascii"))
        return True
    except (InvalidToken, ValueError, TypeError, UnicodeEncodeError):
        return False


def _libelles():
    from apps.ai.models import PROVIDERS
    from apps.translation.models import SETTING_ENGINES

    return dict(PROVIDERS), dict(SETTING_ENGINES)


#: 2.0.4-rc2 (recette du 07/12) : l'IA locale (Ollama) n'a pas de clé ; J-ed range à la place un marqueur en clair
#: (apps.ai.local.NO_KEY), qui n'est pas un texte chiffré. Le compter comme une clé le faisait passer « à ressaisir »
#: à chaque contrôle, et l'IA locale devenait inutilisable (fournisseur « non configuré »).
SANS_CLE = "ollama"

#: Regroupement des notifications « clés à ressaisir » (une seule non lue par compte, remise à jour : R25).
GROUPE_A_RESSAISIR = "cles-api-a-ressaisir"


def _lignes():
    """(table, pk, compte, code du service, clé chiffrée, état) de chaque clé enregistrée (non effacée).

    L'IA locale (Ollama) n'en fait pas partie : elle n'a pas de clé."""
    from apps.ai.models import AIProviderCredential
    from apps.translation.models import EngineSetting

    for pk, user_id, code, jeton, status in (AIProviderCredential.objects.exclude(encrypted_key="")
                                             .exclude(provider=SANS_CLE)
                                             .values_list("pk", "user_id", "provider", "encrypted_key", "status")
                                             .order_by("pk")):
        yield "ia", pk, user_id, code, jeton, status
    for pk, user_id, code, jeton, status in (EngineSetting.objects.exclude(encrypted_key="")
                                             .values_list("pk", "user_id", "engine", "encrypted_key", "status")
                                             .order_by("pk")):
        yield "moteur", pk, user_id, code, jeton, status


def analyser():
    """Bilan en lecture seule : chaque clé enregistrée est-elle lisible avec la clé de chiffrement locale ?"""
    fernet = _fernet_de(settings.AI_KEYS_ENCRYPTION_KEY)
    ia, moteurs = _libelles()
    bilan = Bilan(cle_absente=fernet is None)
    for table, pk, user_id, code, jeton, status in _lignes():
        if status == "revoked":
            continue
        service = (ia if table == "ia" else moteurs).get(code, code)
        lisible = bool(fernet) and _lisible(fernet, jeton)
        bilan.cles.append(Cle(table, pk, user_id, service, status, lisible))
    return bilan


def verifier_et_marquer(*, notifier=True):
    """Marque « à ressaisir » les clés illisibles ici, rétablit celles redevenues lisibles, prévient les titulaires.

    Sans clé de chiffrement locale valide, rien n'est modifié (on ne saurait pas distinguer une clé d'une autre
    installation d'une installation mal configurée) : le bilan le signale.
    """
    from apps.ai.models import AIProviderCredential
    from apps.translation.models import EngineSetting

    bilan = analyser()
    resultat = Resultat(bilan=bilan)
    # 2.0.4-rc2 : réparer l'accès à l'IA locale marqué « à ressaisir » par la 2.0.4-rc1 (il n'a pas de clé).
    # Sans aucune notification : il n'y a rien à ressaisir.
    resultat.ia_locale_reparee = AIProviderCredential.objects.filter(
        provider=SANS_CLE, status=A_RESSAISIR).update(status="ok")
    resultat.avertissements_retires = retirer_avertissement_ia_locale()
    if bilan.cle_absente:
        return resultat
    modeles = {"ia": AIProviderCredential, "moteur": EngineSetting}
    resultat.marquees = [c for c in bilan.cles if not c.lisible and c.status != A_RESSAISIR]
    resultat.retablies = [c for c in bilan.cles if c.lisible and c.status == A_RESSAISIR]
    for table, modele in modeles.items():
        a_marquer = [c.pk for c in resultat.marquees if c.table == table]
        if a_marquer:
            modele.objects.filter(pk__in=a_marquer).update(status=A_RESSAISIR)
        a_retablir = [c.pk for c in resultat.retablies if c.table == table]
        if a_retablir:
            modele.objects.filter(pk__in=a_retablir, status=A_RESSAISIR).update(status=RETABLIE)
    for c in resultat.marquees:
        c.status = A_RESSAISIR
    for c in resultat.retablies:
        c.status = RETABLIE
    if notifier and resultat.marquees:
        resultat.notifies = prevenir_titulaires(resultat.marquees)
    return resultat


def prevenir_titulaires(cles):
    """Une notification par titulaire, qui nomme ses services (jamais la clé). Renvoie le nombre envoyé."""
    from django.contrib.auth import get_user_model
    from django.urls import reverse

    from apps.notifications.models import Notification
    from apps.notifications.services import notify

    par_compte = {}
    for c in cles:
        par_compte.setdefault(c.user_id, []).append(c)
    comptes = get_user_model().objects.in_bulk(list(par_compte))
    envoyes = 0
    for user_id, siennes in par_compte.items():
        user = comptes.get(user_id)
        if user is None:
            continue
        services = sorted({c.service for c in siennes})
        if len(services) == 1:
            titre = f"Votre clé d'API {services[0]} est à ressaisir"
        else:
            titre = "Vos clés d'API sont à ressaisir : " + ", ".join(services)
        lien = reverse("ai:providers") if any(c.table == "ia" for c in siennes) else reverse("translation:engines")
        corps = ("Cette installation de J-ed a été restaurée à partir d'une sauvegarde faite ailleurs : "
                 "ces clés ne peuvent pas être relues ici. Elles n'ont pas été effacées. "
                 "Ressaisissez-les dans vos réglages (IA → Fournisseurs, ou Traduction → Moteurs). "
                 "J-ed ne réaffiche jamais une clé : reprenez-la là où vous l'avez gardée, ou créez-en une "
                 "nouvelle sur le site du service (certains ne montrent une clé qu'une seule fois). "
                 "Si l'administrateur recopie l'ancienne clé de chiffrement, elles redeviendront utilisables "
                 "sans rien faire.")
        # 2.0.4-rc5 (R25, recette du 08/12) : une notification « à ressaisir » non lue (venue, par exemple, avec la
        # sauvegarde restaurée) empêchait la nouvelle. Elle est désormais remise à jour : services, texte, date, et
        # de nouveau montrée dans la fenêtre de notification.
        ancienne = Notification.objects.filter(recipient=user, group_key=GROUPE_A_RESSAISIR,
                                               read_at__isnull=True).order_by("-created_at").first()
        if ancienne is not None:
            Notification.objects.filter(pk=ancienne.pk).update(
                title=titre[:200], body=corps[:1000], link=lien, severity="warning", created_at=timezone.now(),
                popup_shown_at=None)
            envoyes += 1
        elif notify(user, "api_keys", titre, body=corps, link=lien, severity="warning",
                    group_key=GROUPE_A_RESSAISIR) is not None:
            envoyes += 1
    return envoyes


def retirer_avertissement_ia_locale():
    """2.0.4-rc5 (R25) : la 2.0.4-rc1 a envoyé à tort « Votre clé d'API IA locale … est à ressaisir » (R1 ; l'IA
    locale n'a pas de clé). Encore non lu, cet avertissement faux reste en tête des notifications et suit les
    sauvegardes : il est marqué comme lu (jamais effacé ; les notifications lues partent après 90 jours).
    Renvoie le nombre de notifications marquées."""
    from apps.notifications.models import Notification

    titre = f"Votre clé d'API {_libelles()[0].get(SANS_CLE, SANS_CLE)} est à ressaisir"
    return Notification.objects.filter(group_key=GROUPE_A_RESSAISIR, title=titre,
                                       read_at__isnull=True).update(read_at=timezone.now())


def comptes_avec_cles():
    """2.0.4 (lot 3) : {compte : [services]} des comptes actifs qui ont au moins une clé d'API enregistrée."""
    from django.contrib.auth import get_user_model

    ia, moteurs = _libelles()
    par_compte = {}
    for table, _pk, user_id, code, _jeton, status in _lignes():
        if status == "revoked":
            continue
        par_compte.setdefault(user_id, set()).add((table, (ia if table == "ia" else moteurs).get(code, code)))
    comptes = get_user_model().objects.filter(pk__in=list(par_compte), is_active=True)
    return {u: sorted(par_compte[u.pk], key=lambda c: c[1]) for u in comptes}


def prevenir_migration(date_prevue="", bilan=None):
    """2.0.4 (lot 3, décision c du 02/12) : avant un changement d'ordinateur, chaque titulaire de clés d'API est
    prévenu (notification « Clés d'API ») de garder une copie de ses clés. Renvoie le nombre de comptes prévenus.
    Aucune clé n'est lue ni montrée.

    2.0.4-rc3 (R9, recette du 07/12) : un compte dont la notification précédente n'est pas encore lue n'en reçoit pas
    une seconde ; il est compté à part dans bilan["deja"] (dictionnaire fourni par l'appelant), pour que la page le
    dise au lieu d'un « 0 compte prévenu » trompeur."""
    from django.urls import reverse

    from apps.notifications.models import Notification

    from apps.notifications.services import notify

    quand = f" (le {date_prevue})" if date_prevue else ""
    envoyes = deja = 0
    for user, cles in comptes_avec_cles().items():
        if Notification.objects.filter(recipient=user, group_key="cles-api-migration", read_at__isnull=True).exists():
            deja += 1
            continue
        services = [service for _table, service in cles]
        if len(services) == 1:
            titre = f"J-ed va changer d'ordinateur{quand} : gardez une copie de votre clé {services[0]}"
        else:
            titre = f"J-ed va changer d'ordinateur{quand} : gardez une copie de vos clés d'API"
        corps = (f"L'administrateur prépare le passage de J-ed sur un autre ordinateur{quand}. Vos clés d'API "
                 f"({', '.join(services)}) devraient suivre ; par précaution, vérifiez que vous en avez une copie "
                 "en lieu sûr (gestionnaire de mots de passe, site du service). J-ed ne réaffiche jamais une clé : "
                 "si elle était à ressaisir sur le nouvel ordinateur, vous la reprendriez là.")
        lien = reverse("ai:providers") if any(t == "ia" for t, _s in cles) else reverse("translation:engines")
        if notify(user, "api_keys", titre, body=corps, link=lien, severity="info",
                  group_key="cles-api-migration") is not None:
            envoyes += 1
    if bilan is not None:
        bilan["deja"] = deja
    return envoyes


def texte_prevenus(envoyes, deja):
    """2.0.4-rc3 (R9) : phrase du résultat de « Prévenir », pour la page des sauvegardes et la commande."""
    if envoyes == 0 and deja == 0:
        return "Aucun compte n'a de clé d'API : personne à prévenir."
    morceaux = []
    if envoyes or not deja:
        morceaux.append(f"{envoyes} compte(s) prévenu(s).")
    if deja:
        morceaux.append(f"{deja} compte(s) déjà prévenu(s) : leur notification n'est pas encore lue, elle n'est pas "
                        "envoyée une seconde fois.")
    return " ".join(morceaux)


def essayer_cles(candidates):
    """Pour chaque clé de chiffrement proposée : nombre de clés d'API enregistrées qu'elle sait relire.

    Sert à l'assistant et au menu pour retrouver, parmi les installations de l'ordinateur, celle d'où vient une
    sauvegarde. Les clés proposées arrivent par l'entrée standard ; elles ne sont ni gardées ni affichées.
    """
    jetons = [jeton for _t, _pk, _u, _c, jeton, status in _lignes() if status != "revoked"]
    resultats = []
    for candidate in candidates:
        fernet = _fernet_de(candidate.strip())
        resultats.append(sum(1 for j in jetons if _lisible(fernet, j)) if fernet else 0)
    return resultats, len(jetons)


def empreinte(cle=None):
    """Empreinte courte (SHA-256, 16 caractères) de la clé de chiffrement, notée dans le manifeste des sauvegardes.

    Elle permet de reconnaître la clé, jamais de la retrouver. Chaîne vide si aucune clé n'est configurée.
    """
    cle = settings.AI_KEYS_ENCRYPTION_KEY if cle is None else cle
    if not cle:
        return ""
    return hashlib.sha256(cle.strip().encode("utf-8")).hexdigest()[:16]


def phrases_restauration(bilan, *, marquees):
    """Lignes de fin de restauration (commande, page des sauvegardes, assistant et menu)."""
    if bilan.cle_absente:
        if bilan.total:
            return ["Clés d'API : AI_KEYS_ENCRYPTION_KEY est absente du fichier .env : les clés de la sauvegarde ne "
                    "peuvent pas être relues. Recopiez la ligne AI_KEYS_ENCRYPTION_KEY de l'ancienne installation, "
                    "puis arrêtez et démarrez de nouveau J-ed (« Arrêter » puis « Démarrer »)."]
        return []
    if not bilan.total:
        return []
    n = len(bilan.illisibles)
    if not n:
        return [f"Clés d'API : {bilan.total} clé(s), toutes lisibles ici ; rien à ressaisir."]
    suite = ("elles sont marquées « à ressaisir » et chaque utilisateur concerné est prévenu."
             if marquees else
             "sinon, elles seront marquées « à ressaisir » au redémarrage de J-ed, et chaque utilisateur "
             "concerné sera prévenu.")
    return [f"Clés d'API : {n} clé(s) sur {bilan.total} ne sont pas lisibles ici (sauvegarde faite sur une autre "
            "installation). Pour les garder sans les ressaisir : recopiez la ligne AI_KEYS_ENCRYPTION_KEY de "
            "l'ancienne installation dans le fichier .env, puis arrêtez et démarrez de nouveau J-ed "
            f"(« Arrêter » puis « Démarrer ») ; {suite}"]
