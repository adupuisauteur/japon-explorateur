"""2.0.4 (lot 2 bis) : sessions ouvertes (décisions D9 à D12).

- Chaque connexion a sa ligne (``SessionOuverte``) : navigateur, « sur cet ordinateur » ou « depuis le réseau local »,
  dates. La page « Mes sessions ouvertes » les montre ; on peut fermer les autres.
- **Une seule session par compte** par défaut (D10) : une nouvelle connexion ferme les autres sessions du compte. Le
  navigateur précédent revient à la page de connexion, qui dit pourquoi.
- **Déconnexion après un temps sans activité** (D12), **seulement depuis le réseau local** : jamais sur l'ordinateur
  où J-ed est installé (précision de l'utilisateur du 02/12). Avertissement 5 minutes avant, dans la fenêtre de
  notification, sans rien enregistrer dans la liste des notifications.
- Seuls les clics, saisies et changements de page comptent comme de l'activité : les actualisations automatiques
  (notifications, suivi d'une tâche) portent l'en-tête ``X-Jed-Auto`` (posé par ``static/js/app.js``) et ne comptent
  pas. La page des fenêtres de notification ne compte jamais, même sans cet en-tête.
"""
import re
from datetime import timedelta

from django.conf import settings
from django.contrib import messages
from django.contrib.auth import logout
from django.contrib.sessions.models import Session
from django.http import HttpResponse
from django.shortcuts import redirect
from django.urls import reverse
from django.utils import timezone

from .models import ReglageSession, SessionOuverte

#: La dernière activité est écrite au plus une fois par minute (une écriture par clic serait inutile).
PAS_ACTIVITE = timedelta(seconds=60)
#: Avertissement avant la déconnexion (D12, demande de l'utilisateur du 27/11).
AVERTIR_AVANT = timedelta(minutes=5)
#: Une session fermée par J-ed garde sa ligne ce temps-là, pour que la page de connexion dise pourquoi.
GARDER_FERMEES = timedelta(hours=12)
CHOIX_INACTIVITE = [(0, "Jamais"), (15, "15 minutes"), (30, "30 minutes"), (60, "1 heure"), (120, "2 heures"),
                    (240, "4 heures")]

_NAVIGATEURS = (("Edg/", "Edge"), ("OPR/", "Opera"), ("Firefox/", "Firefox"), ("Chromium/", "Chromium"),
                ("Chrome/", "Chrome"), ("Safari/", "Safari"))
_SYSTEMES = (("Windows", "Windows"), ("Android", "Android"), ("iPhone", "iOS"), ("iPad", "iPadOS"),
             ("Mac OS X", "macOS"), ("CrOS", "ChromeOS"), ("Ubuntu", "Ubuntu"), ("Linux", "Linux"))

MESSAGES_FERMETURE = {
    SessionOuverte.RAISON_AILLEURS: "Votre session a été fermée : ce compte s'est connecté ailleurs.",
    SessionOuverte.RAISON_PAR_VOUS: "Votre session a été fermée depuis une autre session de votre compte.",
    SessionOuverte.RAISON_ADMIN: "Votre session a été fermée par l'administrateur.",
}


def decrire_navigateur(agent):
    """« Firefox sous Windows », d'après l'en-tête User-Agent (sans rien garder d'autre)."""
    agent = agent or ""
    nom = next((n for motif, n in _NAVIGATEURS if motif in agent), "Navigateur inconnu")
    systeme = next((s for motif, s in _SYSTEMES if motif in agent), "")
    texte = f"{nom} sous {systeme}" if systeme else nom
    return re.sub(r"\s+", " ", texte)[:120]


def texte_duree(minutes):
    return dict(CHOIX_INACTIVITE).get(minutes, f"{minutes} minutes")


def regle(user):
    """Règle effective d'un compte : (plusieurs sessions permises ?, minutes sans activité depuis le réseau)."""
    from apps.core.models import AppSettings

    reglages = AppSettings.get()
    multiples, minutes = reglages.sessions_multiples, reglages.inactivite_reseau_minutes
    particulier = ReglageSession.objects.filter(user=user).first()
    if particulier:
        if particulier.sessions:
            multiples = particulier.sessions == "plusieurs"
        if particulier.inactivite_reseau is not None:
            minutes = particulier.inactivite_reseau
    return multiples, minutes


def est_automatique(request):
    if request.META.get("HTTP_X_JED_AUTO") == "1":
        return True
    return request.path == reverse("notifications:popups")


def _infos(request):
    reseau = bool(getattr(request, "jed_reseau", False))
    return {"navigateur": decrire_navigateur(request.META.get("HTTP_USER_AGENT", "")), "reseau": reseau,
            "adresse": (getattr(request, "jed_adresse_reseau", "") or "")[:64] if reseau else ""}


def enregistrer(request, user):
    """Ligne de la session en cours (création si elle manque : session ouverte avant la 2.0.4, ou restauration)."""
    cle = request.session.session_key
    if not cle:
        request.session.save()
        cle = request.session.session_key
    maintenant = timezone.now()
    ligne, _ = SessionOuverte.objects.update_or_create(
        session_key=cle, defaults={"user": user, "connexion": maintenant, "derniere_activite": maintenant,
                                   "fermee": None, "raison": "", **_infos(request)})
    return ligne


def fermer(ligne, raison, minutes=0):
    """Ferme une session : elle est retirée de la table des sessions de Django (le navigateur revient à la page de
    connexion) ; sa ligne est gardée quelques heures avec la raison."""
    Session.objects.filter(session_key=ligne.session_key).delete()
    ligne.fermee = timezone.now()
    ligne.raison = raison
    ligne.inactivite_minutes = minutes
    ligne.save(update_fields=["fermee", "raison", "inactivite_minutes"])


def fermer_toutes(user, raison, sauf=None):
    """Ferme toutes les sessions ouvertes d'un compte, sauf la clé ``sauf``. Renvoie leur nombre."""
    lignes = SessionOuverte.objects.filter(user=user, fermee__isnull=True)
    if sauf:
        lignes = lignes.exclude(session_key=sauf)
    n = 0
    for ligne in lignes:
        fermer(ligne, raison)
        n += 1
    return n


def a_la_connexion(sender, request, user, **kwargs):
    """Signal ``user_logged_in`` : ligne de la nouvelle session ; avec « une seule session », les autres sont
    fermées (D10)."""
    if request is None or not hasattr(request, "session"):
        return
    ligne = enregistrer(request, user)
    if not regle(user)[0]:
        fermer_toutes(user, SessionOuverte.RAISON_AILLEURS, sauf=ligne.session_key)


def a_la_deconnexion(sender, request, user, **kwargs):
    """Signal ``user_logged_out`` : la ligne disparaît (déconnexion voulue, rien à expliquer)."""
    cle = getattr(getattr(request, "session", None), "session_key", None)
    if cle:
        SessionOuverte.objects.filter(session_key=cle, fermee__isnull=True).delete()


def temps_restant(request, ligne=None):
    """Temps avant la déconnexion pour inactivité, ou None (sur l'ordinateur de J-ed, ou réglage « Jamais »)."""
    if not getattr(request, "jed_reseau", False) or not request.user.is_authenticated:
        return None
    minutes = regle(request.user)[1]
    if not minutes:
        return None
    ligne = ligne or SessionOuverte.objects.filter(session_key=request.session.session_key).first()
    if ligne is None:
        return None
    return ligne.derniere_activite + timedelta(minutes=minutes) - timezone.now()


def liste(user):
    """Sessions ouvertes d'un compte, après un petit ménage (sessions expirées ou disparues, lignes anciennes)."""
    maintenant = timezone.now()
    SessionOuverte.objects.filter(fermee__lt=maintenant - GARDER_FERMEES).delete()
    lignes = list(SessionOuverte.objects.filter(user=user, fermee__isnull=True))
    vivantes = set(Session.objects.filter(session_key__in=[s.session_key for s in lignes],
                                          expire_date__gt=maintenant).values_list("session_key", flat=True))
    mortes = [s.pk for s in lignes if s.session_key not in vivantes]
    if mortes:
        SessionOuverte.objects.filter(pk__in=mortes).delete()
    return [s for s in lignes if s.session_key in vivantes]


def _vers_connexion(request):
    url = reverse("accounts:login")
    if request.headers.get("HX-Request"):
        suite = request.headers.get("HX-Current-URL", "")
        reponse = HttpResponse(status=204)
        reponse["HX-Redirect"] = url + (f"?next={_chemin(suite)}" if _chemin(suite) else "")
        return reponse
    if request.method == "GET":
        return redirect(f"{url}?next={request.get_full_path()}")
    return redirect(url)


def _chemin(adresse):
    m = re.match(r"^https?://[^/]+(/[^\s]*)$", adresse or "")
    return m.group(1) if m else ""


class SessionsMiddleware:
    """Suivi des sessions ouvertes (après l'authentification et les messages)."""

    EXEMPTES = ("/static/", "/sante/", "/sw.js", "/manifest.webmanifest")

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        if not request.path.startswith(self.EXEMPTES):
            reponse = self.suivre(request)
            if reponse is not None:
                return reponse
        return self.get_response(request)

    def suivre(self, request):
        user = getattr(request, "user", None)
        if user is None:
            return None
        if not user.is_authenticated:
            return self.session_disparue(request)
        cle = request.session.session_key
        ligne = SessionOuverte.objects.filter(session_key=cle).first() if cle else None
        if ligne is None or ligne.fermee:
            ligne = enregistrer(request, user)
        maintenant = timezone.now()
        restant = temps_restant(request, ligne)
        if restant is not None and restant <= timedelta(0):
            minutes = regle(user)[1]
            fermer(ligne, SessionOuverte.RAISON_INACTIVITE, minutes)
            SessionOuverte.objects.filter(pk=ligne.pk).delete()
            logout(request)
            messages.warning(request, f"Session fermée après {texte_duree(minutes)} sans activité : "
                                      "reconnectez-vous.")
            return _vers_connexion(request)
        if not est_automatique(request):
            infos = _infos(request)
            if (maintenant - ligne.derniere_activite >= PAS_ACTIVITE or ligne.reseau != infos["reseau"]
                    or ligne.navigateur != infos["navigateur"]):
                SessionOuverte.objects.filter(pk=ligne.pk).update(derniere_activite=maintenant, **infos)
        return None

    def session_disparue(self, request):
        """Navigateur dont la session a été fermée : la page de connexion dit pourquoi (une seule fois)."""
        cle = request.COOKIES.get(settings.SESSION_COOKIE_NAME)
        if not cle or request.session.session_key == cle:
            return None
        ligne = SessionOuverte.objects.filter(session_key=cle).first()
        if ligne is None:
            return None
        texte = MESSAGES_FERMETURE.get(ligne.raison) if ligne.fermee else ""
        ligne.delete()
        if not texte:
            return None
        messages.warning(request, texte)
        if request.path == reverse("accounts:login"):
            return None
        return _vers_connexion(request)
