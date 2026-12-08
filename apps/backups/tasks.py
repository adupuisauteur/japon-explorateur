import time

from celery import shared_task

#: 2.0.5 (D1, remarque D5) : moment où le worker a chargé ce module, c'est-à-dire son démarrage. Les processus
#: enfants du worker en héritent (fork) ; time.monotonic() ne dépend pas de l'heure de l'ordinateur.
DEMARRAGE = time.monotonic()
#: Pas de rattrapage pendant les premières minutes : J-ed (et souvent Docker) vient de démarrer.
DELAI_APRES_DEMARRAGE = 10 * 60


@shared_task
def scheduled_backup():
    """Sauvegarde automatique de la nuit (2 h 23, `CELERY_BEAT_SCHEDULE`).

    2.0.5 : elle ne double pas une sauvegarde complète réussie depuis moins de 6 heures (par exemple un rattrapage
    fait en fin de soirée) ; elle porte « auto » dans son nom (D2a).
    """
    from apps.core.models import AppSettings

    from .services import NUIT_SAUF_SI_MOINS_DE, create_backup, sauvegarde_a_faire

    if not AppSettings.get().backup_enabled:
        return "désactivée"
    if not sauvegarde_a_faire(NUIT_SAUF_SI_MOINS_DE):
        return "déjà faite"
    create_backup("full", scheduled=True)
    return "faite"


@shared_task
def catch_up_backup():
    """2.0.5 (décision D1 du 08/12) : rattrapage de la sauvegarde automatique, essayé chaque heure.

    Sur un ordinateur éteint ou en veille la nuit, la sauvegarde de 2 h 23 n'a jamais lieu. Si aucune sauvegarde
    complète n'a réussi depuis 24 heures, J-ed en fait une, automatique. Jamais pendant les premières minutes après
    le démarrage, jamais pendant une autre sauvegarde, et pas si la sauvegarde automatique est désactivée.
    """
    from apps.core.models import AppSettings

    from .services import RATTRAPAGE_APRES, create_backup, sauvegarde_a_faire

    if time.monotonic() - DEMARRAGE < DELAI_APRES_DEMARRAGE:
        return "démarrage"
    if not AppSettings.get().backup_enabled:
        return "désactivée"
    if not sauvegarde_a_faire(RATTRAPAGE_APRES):
        return "à jour"
    create_backup("full", scheduled=True)
    return "faite"


@shared_task
def run_backup(kind, user_id=None):
    from django.contrib.auth import get_user_model

    from .services import create_backup

    user = get_user_model().objects.filter(pk=user_id).first()
    create_backup(kind, user=user)
