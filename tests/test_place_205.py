"""2.0.5, lot 1 : « Place occupée » dans l'assistant Windows et le menu Linux (lecture seule).

Le faux « docker » (tests/fixtures/mise_a_jour/docker) répond à « docker system df --verbose » et « docker image ls » ;
installations et sauvegardes fictives.
"""
import json
import subprocess
from pathlib import Path

from django.conf import settings

from tests import test_linux_203 as l203
from tests.test_assistant_logique import AssistantTestCase

ROOT = Path(settings.BASE_DIR)


class TaillesTests(AssistantTestCase):
    def test_docker_sizes_are_read_in_decimal_units_like_docker(self):
        r = self.ps("@('45.2MB', '0B', '512kB', '1.5GiB', 'N/A', '2.345GB') | ForEach-Object { ConvertFrom-TailleDockerJed $_ }")
        self.assertEqual(r, [45200000, 0, 512000, 1610612736, -1, 2345000000])

    def test_sizes_are_written_in_french(self):
        r = self.ps("@(512, 999999, 45200000, 1234567890, -1) | ForEach-Object { Format-TailleJed $_ }")
        self.assertEqual(r, ["512 octets", "1 Mo", "45,2 Mo", "1,2 Go", "inconnue"])

    def test_backup_type_comes_from_its_name(self):
        r = self.ps("@('sauvegarde-20261209-022300-full-auto-2.0.5-windows.tar', "
                    "'sauvegarde-20261209-101500-full-2.0.5-linux.tar', 'sauvegarde-20261209-101500-db-2.0.6.tar', "
                    "'sauvegarde-20261203-061000-full-2.0.4-linux.tar', 'sauvegarde-20261125-185058-full.tar') | "
                    "ForEach-Object { Get-TypeSauvegardeJed $_ }")
        self.assertEqual(r, ["auto", "manuelle", "manuelle", "inconnue", "inconnue"])

    def test_df_output_is_read_section_by_section(self):
        texte = ("Images space usage:\\n\\nREPOSITORY TAG SIZE\\nx 1 1GB\\n\\nLocal Volumes space usage:\\n\\n"
                 "VOLUME NAME   LINKS   SIZE\\njed_db-data   1   45.2MB\\n\\nBuild cache usage: 0B\\n")
        r = self.ps(f"$t = \"{texte}\".Replace('\\n', [string][char]10); Read-DfDockerJed $t")
        self.assertEqual(r["Volumes"], {"jed_db-data": 45200000})
        self.assertEqual(r["Cache"], 0)


class PlaceOccupeeTests(AssistantTestCase):
    def setUp(self):
        super().setUp()
        self.sauv = self.tmp / "sauvegardes"
        self.sauv.mkdir()
        for nom, taille in (("sauvegarde-20261209-022300-full-auto-2.0.5-linux.tar", 3000),
                            ("sauvegarde-20261210-022300-full-auto-2.0.5-linux.tar", 3000),
                            ("sauvegarde-20261209-101500-full-2.0.5-linux.tar", 2000),
                            ("sauvegarde-20261125-185058-full.tar", 1000),
                            ("journal-mise-a-jour.log", 50)):
            (self.sauv / nom).write_bytes(b"x" * taille)
        self.actuelle = self.make_install("jed-essai-2.0.5", "jed-essai", version="2.0.5", sauvegardes=str(self.sauv))
        self.ancienne = self.make_install("jed-essai-2.0.4", "jed-essai", version="2.0.4")
        (self.ancienne / "gros-fichier").write_bytes(b"x" * 5000)

    def place(self, **fake):
        code = (f"$a = Get-InstallationJed '{self.actuelle}'; $b = Get-InstallationJed '{self.ancienne}'; "
                "$b.Ancien = $true; $p = Get-PlaceOccupeeJed @($a, $b); "
                "[pscustomobject]@{ Place = $p; Texte = @(Format-PlaceOccupeeJed $p) }")
        return self.ps(code, actuel=self.actuelle, **fake)

    def test_installation_volumes_backups_and_images(self):
        r = self.place()
        p = r["Place"]
        self.assertTrue(p["Ok"])
        (i,) = p["Installations"]
        self.assertEqual((i["Nom"], i["Version"], i["Anciens"]), ("jed-essai", "2.0.5", 1))
        self.assertGreaterEqual(i["TailleAnciens"], 5000)
        self.assertEqual(i["Volumes"]["Données (base, fichiers, sauvegardes internes)"], 45200000 + 12500000)
        self.assertEqual(i["Volumes"]["Traduction hors ligne (Argos)"], 1500000000 + 300000)
        self.assertEqual(i["Volumes"]["IA locale (modèles)"], -2, "volume absent : IA locale jamais activée")
        s = i["Sauvegardes"]
        self.assertEqual((s["Auto"]["Nombre"], s["Auto"]["Taille"]), (2, 6000))
        self.assertEqual((s["Manuelle"]["Nombre"], s["Manuelle"]["Taille"]), (1, 2000))
        self.assertEqual((s["Inconnue"]["Nombre"], s["Inconnue"]["Taille"]), (1, 1000))
        self.assertEqual(s["Total"], 9000, "seulement les fichiers sauvegarde-*.tar")
        # Images de J-ed seulement (pas postgres), dont celle gardée avant une mise à jour.
        self.assertEqual(p["Images"], {"Nombre": 3, "Taille": 3100000000, "AvantMaj": 1, "TailleAvantMaj": 1100000000})
        self.assertEqual(p["Cache"], 2345000000)
        self.assertGreater(p["Disque"]["Libre"], 0)
        # Un autre projet de l'ordinateur n'est jamais compté avec celui-ci.
        self.assertNotIn("9,9 Go", "\n".join(r["Texte"]))

    def test_text_is_the_same_for_window_and_menu(self):
        texte = "\n".join(self.place()["Texte"])
        for attendu in ("Installation « jed-essai » (J-ed 2.0.5)",
                        "Anciens dossiers gardés après une mise à jour : 1,",
                        "Données (base, fichiers, sauvegardes internes) : 57,7 Mo (dans Docker)",
                        "Traduction hors ligne (Argos) : 1,5 Go (dans Docker)",
                        "automatiques : 2, 6 ko", "manuelles : 1, 2 ko",
                        "sans indication (faites avant la 2.0.5) : 1, 1 ko",
                        "Rien n'y est jamais effacé",
                        "Images de J-ed : 3, 3,1 Go, dont 1 gardée(s) avant une mise à jour (1,1 Go)",
                        "Cache de construction de Docker : 2,3 Go",
                        "Place libre sur le disque"):
            self.assertIn(attendu, texte)
        self.assertNotIn("IA locale", texte, "service jamais activé : pas de ligne")

    def test_docker_not_answering_is_said_and_nothing_breaks(self):
        r = self.place(df_code=1)
        p = r["Place"]
        self.assertFalse(p["Ok"])
        self.assertIn("Docker n'a pas répondu", p["Message"])
        texte = "\n".join(r["Texte"])
        self.assertIn("(base, fichiers, sauvegardes internes) : inconnue", texte)
        self.assertIn("automatiques : 2", texte, "le dossier des sauvegardes est lu sans Docker")

    def test_read_only(self):
        avant = sorted(str(f) for f in self.tmp.rglob("*") if f.name != "docker.log")
        self.place()
        apres = sorted(str(f) for f in self.tmp.rglob("*") if f.name not in ("docker.log", "proxy.log", "no_proxy.log", "images.txt"))
        self.assertEqual(avant, apres)
        appels = self.log.read_text().splitlines()
        self.assertTrue(appels)
        for appel in appels:
            commande = appel.split(" | ", 1)[1]
            self.assertTrue(commande.startswith(("system df --verbose", "image ls --format")), commande)


class FenetreTests(AssistantTestCase):
    def test_window_has_the_button_and_uses_the_module(self):
        fenetre = (ROOT / "assistant" / "assistant-j-ed.ps1").read_text(encoding="utf-8-sig")
        self.assertIn("'Place occupée (installations, sauvegardes, Docker)'", fenetre)
        bloc = fenetre[fenetre.index("function Start-PlaceOccupeeJed"):]
        bloc = bloc[:bloc.index("\n}\n") if "\n}\n" in bloc else bloc.index("\r\n}\r\n")]
        self.assertIn("Get-PlaceOccupeeJed", bloc)
        self.assertIn("Format-PlaceOccupeeJed", bloc)


class MenuPlaceTests(l203.LinuxTestCase):
    """Le choix 10 des Opérations de maintenance du menu Linux (classe à part : hériter d'une classe de tests en
    reprendrait tous les tests)."""

    def setUp(self):
        super().setUp()
        self.sauv = self.tmp / "sauvegardes-jed-essai"
        self.sauv.mkdir()
        self.install = self.make_install("jed-essai-2.0.5", "jed-essai", version="2.0.5", sauvegardes=str(self.sauv))
        liste = self.home / ".local" / "share" / "J-ed" / "installations.txt"
        liste.parent.mkdir(parents=True)
        liste.write_text(f"{self.install}\n", encoding="utf-8")

    def test_menu_shows_the_place_and_changes_nothing(self):
        (self.sauv / "sauvegarde-20261209-022300-full-auto-2.0.5-linux.tar").write_bytes(b"x" * 4000)
        en_marche = json.dumps([{"Name": "jed-essai", "Status": "running(8)",
                                 "ConfigFiles": str(self.install / "docker-compose.yml")}])
        r = subprocess.run([l203.PWSH, "-NoProfile", "-File", str(l203.MENU)], capture_output=True, text=True,
                           timeout=300, env=self.env(FAKE_ACTUEL=str(self.install), FAKE_COMPOSE_LS=en_marche),
                           input="10\n10\n\n0\n0\n")
        sortie = r.stdout
        self.assertEqual(r.returncode, 0, sortie + r.stderr)
        self.assertIn("  10. Place occupée (installations, sauvegardes, Docker)", sortie)
        self.assertIn("== Place occupée", sortie)
        self.assertIn("Installation « jed-essai » (J-ed 2.0.5)", sortie)
        self.assertIn("automatiques : 1, 4 ko", sortie)
        self.assertIn("Rien n'a été modifié.", sortie)
        self.assertFalse([c for c in self.calls()
                          if any(f" | {m}" in c for m in ("compose up", "compose down", "volume rm", "image rm"))])
