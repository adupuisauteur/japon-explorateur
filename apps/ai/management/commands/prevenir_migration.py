"""2.0.4 (lot 3) : prévenir les titulaires de clés d'API avant un changement d'ordinateur.

Utilisée par « Exporter l'installation » (assistant et menu). Dernière ligne lisible par un programme :
« JED-PREVENUS n=3 ». Aucune clé n'est lue ni affichée.
"""
from django.core.management.base import BaseCommand

from apps.ai.cles import comptes_avec_cles, prevenir_migration


class Command(BaseCommand):
    help = "Prévient chaque compte qui a des clés d'API d'un prochain changement d'ordinateur."

    def add_arguments(self, parser):
        parser.add_argument("--date", default="", help="date prévue, par exemple 10/12/2026 (facultatif)")
        parser.add_argument("--compter", action="store_true", help="compter seulement, sans rien envoyer")

    def handle(self, *args, **options):
        if options["compter"]:
            n = len(comptes_avec_cles())
            self.stdout.write(f"{n} compte(s) ont des clés d'API.")
        else:
            n = prevenir_migration(options["date"].strip()[:40])
            self.stdout.write(f"{n} compte(s) prévenu(s).")
        self.stdout.write(f"JED-PREVENUS n={n}")
