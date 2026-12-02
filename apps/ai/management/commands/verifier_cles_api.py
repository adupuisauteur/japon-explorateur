"""2.0.4 (lot 1) : contrôle des clés d'API au démarrage de J-ed (docker/entrypoint.sh) — voir apps/ai/cles.py.

Sans option : marque « à ressaisir » les clés illisibles ici, rétablit celles redevenues lisibles (l'ancienne clé
de chiffrement a été recopiée dans le .env) et prévient chaque titulaire concerné.
--compter : lecture seule, rien n'est modifié (Essais Docker, diagnostic). --json : sortie lisible par un script.
Aucune clé n'est jamais affichée : seulement des nombres et des noms de services.
"""
import json

from django.core.management.base import BaseCommand


class Command(BaseCommand):
    help = "Clés d'API : marque « à ressaisir » celles qui sont illisibles ici et rétablit celles redevenues lisibles."

    def add_arguments(self, parser):
        parser.add_argument("--compter", action="store_true", help="Lecture seule : compter, sans rien modifier.")
        parser.add_argument("--json", action="store_true", help="Sortie JSON.")

    def handle(self, *args, **options):
        from apps.ai import cles

        if options["compter"]:
            bilan, marquees, retablies, notifies = cles.analyser(), [], [], 0
        else:
            r = cles.verifier_et_marquer()
            bilan, marquees, retablies, notifies = r.bilan, r.marquees, r.retablies, r.notifies
        a_ressaisir = sum(1 for c in bilan.cles if c.status == cles.A_RESSAISIR)
        if options["json"]:
            self.stdout.write(json.dumps({
                "cle_chiffrement": "absente" if bilan.cle_absente else "ok",
                "total": bilan.total, "lisibles": bilan.lisibles, "illisibles": len(bilan.illisibles),
                "a_ressaisir": a_ressaisir, "marquees": len(marquees), "retablies": len(retablies),
                "notifications": notifies,
            }, ensure_ascii=False))
            return
        if bilan.cle_absente:
            if bilan.total:
                self.stdout.write(f"Clés d'API : AI_KEYS_ENCRYPTION_KEY absente ou invalide dans .env ; "
                                  f"{bilan.total} clé(s) non vérifiée(s), rien n'est modifié.")
            return
        if not bilan.total:
            self.stdout.write("Clés d'API : aucune clé enregistrée.")
            return
        ligne = f"Clés d'API : {bilan.total} clé(s), {bilan.lisibles} lisible(s) ici"
        if marquees:
            ligne += f" ; {len(marquees)} marquée(s) « à ressaisir » ({notifies} utilisateur(s) prévenu(s))"
        if retablies:
            ligne += f" ; {len(retablies)} de nouveau utilisable(s)"
        if a_ressaisir:
            ligne += f" ; {a_ressaisir} à ressaisir en tout"
        self.stdout.write(ligne + ".")
