"""2.0.4 (lot 3) : prévenir les titulaires de clés d'API avant un changement d'ordinateur.

Utilisée par « Exporter l'installation » (assistant et menu). Dernière ligne lisible par un programme :
« JED-PREVENUS n=3 deja=1 » (deja : comptes dont la notification précédente n'est pas encore lue,
2.0.4-rc3). Aucune clé n'est lue ni affichée.
"""
from django.core.management.base import BaseCommand

from apps.ai.cles import comptes_avec_cles, prevenir_migration, texte_prevenus


class Command(BaseCommand):
    help = "Prévient chaque compte qui a des clés d'API d'un prochain changement d'ordinateur."

    def add_arguments(self, parser):
        parser.add_argument("--date", default="", help="date prévue, par exemple 10/12/2026 (facultatif)")
        parser.add_argument("--compter", action="store_true", help="compter seulement, sans rien envoyer")

    def handle(self, *args, **options):
        if options["compter"]:
            n = len(comptes_avec_cles())
            self.stdout.write(f"{n} compte(s) ont des clés d'API.")
            self.stdout.write(f"JED-PREVENUS n={n}")
        else:
            bilan = {}
            n = prevenir_migration(options["date"].strip()[:40], bilan)
            self.stdout.write(texte_prevenus(n, bilan.get("deja", 0)))
            self.stdout.write(f"JED-PREVENUS n={n} deja={bilan.get('deja', 0)}")
