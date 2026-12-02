"""2.0.4 (lot 1) : quelle clé de chiffrement sait relire les clés d'API de cette installation ?

Utilisé par l'assistant et le menu après une restauration : les clés AI_KEYS_ENCRYPTION_KEY des autres
installations de l'ordinateur arrivent **par l'entrée standard** (une par ligne), jamais en argument ni dans un
fichier. Pour chacune, une ligne « JED-CLE-CANDIDATE <rang> <lisibles> <total> » ; aucune clé n'est affichée.
Rien n'est modifié.
"""
import sys

from django.core.management.base import BaseCommand


class Command(BaseCommand):
    help = "Essaie des clés de chiffrement (entrée standard, une par ligne) sur les clés d'API enregistrées."

    def handle(self, *args, **options):
        from apps.ai import cles

        candidates = [ligne.strip() for ligne in sys.stdin.read().splitlines() if ligne.strip()]
        resultats, total = cles.essayer_cles(candidates)
        for rang, lisibles in enumerate(resultats):
            self.stdout.write(f"JED-CLE-CANDIDATE {rang} {lisibles} {total}")
