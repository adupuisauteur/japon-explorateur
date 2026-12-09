"""2.0.5, lot 2 : « Faire du ménage » (assistant Windows et menu Linux).

Le dossier en service est celui que Docker désigne (étiquette working_dir des conteneurs) ; jamais les sauvegardes,
jamais les volumes, jamais le dossier en service ; les dossiers vont à la Corbeille (ici, un faux « gio » qui
range le dossier dans un dossier « Corbeille » de l'essai). Faux « docker » : tests/fixtures/mise_a_jour/docker.
"""
import json
import os
import subprocess
from pathlib import Path

from django.conf import settings

from tests import test_linux_203 as l203
from tests.test_assistant_logique import AssistantTestCase

ROOT = Path(settings.BASE_DIR)
FAUX_GIO = """#!/bin/sh
# Faux « gio trash » des tests : range le dossier dans $CORBEILLE_ESSAI (jamais d'effacement).
[ "$1" = trash ] || exit 2
shift
[ "$1" = "--" ] && shift
mkdir -p "$CORBEILLE_ESSAI" && mv -- "$1" "$CORBEILLE_ESSAI/"
"""


def labels(*dossiers):
    return "\\n".join(f"com.docker.compose.project=jed,com.docker.compose.project.working_dir={d}" for d in dossiers)


class MenageTestCase(AssistantTestCase):
    def setUp(self):
        super().setUp()
        self.sauv = self.tmp / "sauvegardes-jed"
        self.sauv.mkdir()
        (self.sauv / "sauvegarde-20261209-022300-full-auto-2.0.5-linux.tar").write_bytes(b"x" * 100)
        self.service = self.make_install("jed-2.0.5", "jed", version="2.0.5", sauvegardes=str(self.sauv))
        self.ancien = self.make_install("jed-2.0.4", "jed", version="2.0.4", sauvegardes=str(self.sauv))
        (self.ancien / "gros").write_bytes(b"x" * 5000)
        self.rate = self.make_install("jed-2.0.6-rate", "jed", version="2.0.6", sauvegardes=str(self.sauv))
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        gio = self.bin / "gio"
        gio.write_text(FAUX_GIO)
        gio.chmod(0o755)
        self.corbeille = self.tmp / "Corbeille"

    def liste_installations(self, *dossiers):
        return "@(" + ", ".join(f"(Get-InstallationJed '{d}')" for d in dossiers) + ")"

    def prelude(self):
        return f"$env:PATH = '{self.bin}' + [IO.Path]::PathSeparator + $env:PATH; $env:CORBEILLE_ESSAI = '{self.corbeille}'; "

    def trouver(self, *dossiers, **fake):
        dossiers = dossiers or (self.service, self.ancien, self.rate)
        fake.setdefault("ps_labels", labels(self.service, self.service))
        return self.ps(self.prelude() + f"Find-MenageJed {self.liste_installations(*dossiers)}", actuel=self.service, **fake)

    def appels(self):
        return [c.split(" | ", 1)[1] for c in self.log.read_text().splitlines()] if self.log.exists() else []


class TrouverTests(MenageTestCase):
    def test_folders_not_in_service_according_to_docker_are_proposed_newer_one_too(self):
        r = self.trouver(images_ls="", ps_images="")
        self.assertTrue(r["Ok"], r)
        dossiers = {c["Cible"]: c for c in r["Candidats"] if c["Type"] == "dossier"}
        # La mise à jour ratée (version plus récente, 2.0.6) est proposée : seul Docker désigne le dossier en service.
        self.assertEqual(set(dossiers), {str(self.ancien), str(self.rate)})
        self.assertTrue(all(c["Coche"] for c in dossiers.values()))
        self.assertGreaterEqual(dossiers[str(self.ancien)]["Taille"], 5000)
        self.assertIn("non utilisé", dossiers[str(self.ancien)]["Libelle"])

    def test_old_folder_next_to_the_one_in_service_is_found_even_if_not_in_the_list(self):
        # Essais Docker du 09/12 : installation mise à jour par les scripts, l'ancien dossier n'est pas dans la liste.
        autre_nom = self.make_install("voisin-autre", "autre-installation", version="2.0.4")
        r = self.trouver(self.service, images_ls="", ps_images="")
        proposes = {c["Cible"] for c in r["Candidats"] if c["Type"] == "dossier"}
        self.assertEqual(proposes, {str(self.ancien), str(self.rate)}, "voisins du même nom seulement")
        self.assertNotIn(str(autre_nom), proposes)

    def test_nothing_for_an_installation_whose_containers_come_from_two_folders(self):
        r = self.trouver(ps_labels=labels(self.service, self.ancien), images_ls="", ps_images="")
        self.assertEqual([c for c in r["Candidats"] if c["Type"] == "dossier"], [])
        self.assertTrue(any("plusieurs dossiers" in a for a in r["Avis"]))

    def test_no_container_but_data_in_docker_proposes_nothing(self):
        r = self.trouver(ps_labels="", volumes_projet="jed_db-data\\njed_app-data", images_ls="", ps_images="")
        self.assertEqual([c for c in r["Candidats"] if c["Type"] == "dossier"], [])
        self.assertTrue(any("des données dans Docker" in a for a in r["Avis"]))

    def test_never_started_installation_without_any_data_is_proposed(self):
        r = self.trouver(self.service, ps_labels="", volumes_projet="", images_ls="", ps_images="")
        (c,) = [c for c in r["Candidats"] if c["Type"] == "dossier"]
        self.assertEqual(c["Cible"], str(self.service))
        self.assertIn("jamais démarrée", c["Libelle"])

    def test_a_folder_holding_a_backup_or_the_backups_folder_is_never_proposed(self):
        (self.ancien / "export").mkdir()
        (self.ancien / "export" / "sauvegarde-20261201-101500-full-2.0.4-windows.tar").write_bytes(b"x")
        interne = self.rate / "sauvegardes"
        interne.mkdir()
        autre = self.make_install("autre-2.0.5", "autre", version="2.0.5", sauvegardes=str(interne))
        r = self.trouver(self.service, self.ancien, self.rate, autre, images_ls="", ps_images="")
        proposes = [c["Cible"] for c in r["Candidats"] if c["Type"] == "dossier"]
        self.assertNotIn(str(self.ancien), proposes)
        self.assertNotIn(str(self.rate), proposes)
        texte = "\n".join(r["Avis"])
        self.assertIn("il contient une sauvegarde", texte)
        self.assertIn("il contient le dossier des sauvegardes de « autre »", texte)

    def test_protected_installation_folders_are_shown_unchecked_with_a_warning(self):
        p_service = self.make_install("p-2.0.5", "japon-explorateur-essai", version="2.0.5")
        p_ancien = self.make_install("p-2.0.4", "japon-explorateur-essai", version="2.0.4")
        r = self.trouver(p_service, p_ancien, images_ls="", ps_images="",
                         ps_labels=labels(p_service).replace("project=jed", "project=japon-explorateur-essai"))
        (c,) = [c for c in r["Candidats"] if c["Type"] == "dossier"]
        self.assertEqual(c["Cible"], str(p_ancien))
        self.assertFalse(c["Coche"])
        self.assertIn("Installation protégée", c["Avertissement"])

    def test_docker_not_answering_proposes_nothing_at_all(self):
        r = self.trouver(ps_code=1)
        self.assertFalse(r["Ok"])
        self.assertEqual(r["Candidats"], [])
        self.assertIn("Docker ne répond pas", r["Message"])
        self.assertIn("plusieurs minutes", r["Message"])

    def test_images_and_cache(self):
        r = self.trouver(images_ls="japon-explorateur|2.0.5|1.2GB\\njapon-explorateur|2.0.4-avant-maj|1.1GB\\n"
                                   "japon-explorateur-argos|2.0.3|800MB\\njapon-explorateur|2.0.4|1.1GB\\n"
                                   "postgres|15-bookworm|400MB\\n<none>|<none>|50MB",
                         ps_images="japon-explorateur:2.0.5\\npostgres:15-bookworm")
        images = {c["Cible"]: c for c in r["Candidats"] if c["Type"] == "image"}
        self.assertEqual(set(images), {"japon-explorateur:2.0.4-avant-maj", "japon-explorateur-argos:2.0.3",
                                       "japon-explorateur:2.0.4"}, "ni l'image utilisée, ni postgres, ni <none>")
        self.assertTrue(images["japon-explorateur:2.0.4-avant-maj"]["Coche"])
        self.assertEqual(images["japon-explorateur:2.0.4-avant-maj"]["Taille"], 1100000000)
        # Une installation de la liste est en 2.0.4 (l'ancien dossier) : image proposée, mais décochée.
        self.assertFalse(images["japon-explorateur:2.0.4"]["Coche"])
        self.assertIn("reconstruire", images["japon-explorateur:2.0.4"]["Avertissement"])
        (cache,) = [c for c in r["Candidats"] if c["Type"] == "cache"]
        self.assertFalse(cache["Coche"], "D4 : proposé, décoché")
        self.assertEqual(cache["Taille"], 2345000000)

    def test_search_changes_nothing(self):
        self.trouver()
        self.assertTrue(self.ancien.exists() and self.rate.exists())
        for appel in self.appels():
            self.assertFalse(appel.startswith(("image rm", "builder prune", "volume rm", "compose down", "rm")), appel)


class FaireTests(MenageTestCase):
    def faire(self, coches, **fake):
        fake.setdefault("ps_labels", labels(self.service, self.service))
        self.liste.parent.mkdir(parents=True, exist_ok=True)
        self.liste.write_text("".join(f"{d}\r\n" for d in (self.service, self.ancien, self.rate)), encoding="utf-8")
        code = (self.prelude() + f"$t = Find-MenageJed {self.liste_installations(self.service, self.ancien, self.rate)}; "
                f"$coches = @({', '.join(repr(c) for c in coches) or ''}); "
                "foreach ($c in $t.Candidats) { $c.Coche = ($coches -contains $c.Cible) }; "
                f"Invoke-MenageJed $t.Candidats '{self.tmp}' -FichierListe '{self.liste}'")
        return self.ps(code, actuel=self.service, **fake)

    def test_checked_folders_go_to_the_trash_and_leave_the_list(self):
        r = self.faire([str(self.ancien), "japon-explorateur:2.0.4-avant-maj", "cache"],
                       images_ls="japon-explorateur|2.0.4-avant-maj|1.1GB", ps_images="japon-explorateur:2.0.5")
        self.assertTrue(r["Ok"], r)
        self.assertEqual(r["Faits"], 3)
        self.assertFalse(self.ancien.exists())
        self.assertTrue((self.corbeille / self.ancien.name / "gros").exists(), "récupérable dans la Corbeille")
        self.assertTrue(self.rate.exists(), "non coché : gardé")
        self.assertTrue(self.service.exists())
        self.assertTrue((self.sauv / "sauvegarde-20261209-022300-full-auto-2.0.5-linux.tar").exists())
        self.assertIn("image rm japon-explorateur:2.0.4-avant-maj", self.appels())
        self.assertIn("builder prune --force", self.appels())
        self.assertFalse([a for a in self.appels() if a.startswith(("volume rm", "compose down"))])
        # 2.0.5 (lot 4) : la liste restait sur une seule ligne (« a b c »), et ce test ne le voyait pas.
        self.assertEqual(self.liste.read_text(encoding="utf-8").splitlines(), [str(self.service), str(self.rate)])
        self.assertGreater(r["Gagne"], 1100000000)
        journal = Path(r["Journal"])
        self.assertTrue(journal.name.startswith("menage-") and journal.exists())
        texte = journal.read_text(encoding="utf-8-sig")
        self.assertIn("envoyé à la Corbeille", texte)
        self.assertIn("Sauvegardes et données dans Docker : non touchées", texte)

    def test_a_folder_that_became_in_service_is_kept(self):
        # Entre la recherche et le ménage, Docker dit maintenant que l'ancien dossier est en service.
        code_labels = labels(self.ancien, self.ancien)
        self.liste.parent.mkdir(parents=True, exist_ok=True)
        code = (self.prelude() + f"$t = Find-MenageJed {self.liste_installations(self.service, self.ancien)}; "
                f"$env:FAKE_PS_LABELS = '{code_labels}'; "
                "foreach ($c in $t.Candidats) { $c.Coche = ($c.Type -eq 'dossier') }; "
                f"Invoke-MenageJed $t.Candidats '{self.tmp}' -FichierListe '{self.liste}'")
        r = self.ps(code, actuel=self.service, ps_labels=labels(self.service), images_ls="", ps_images="")
        self.assertFalse(r["Ok"])
        self.assertTrue(self.ancien.exists())
        self.assertIn("un conteneur vient de ce dossier : gardé", "\n".join(r["Lignes"]))

    def test_without_trash_nothing_is_deleted(self):
        (self.bin / "gio").unlink()
        code = (f"$env:PATH = ($env:PATH -split [IO.Path]::PathSeparator | Where-Object {{ -not (Test-Path (Join-Path $_ 'gio')) }}) -join [IO.Path]::PathSeparator; "
                f"Send-CorbeilleJed '{self.ancien}'")
        r = self.ps(code, actuel=self.service)
        self.assertFalse(r["Ok"])
        self.assertIn("gio", r["Message"])
        self.assertTrue(self.ancien.exists())


class FenetreMenageTests(AssistantTestCase):
    def test_window_button_checklist_and_confirmation(self):
        fenetre = (ROOT / "assistant" / "assistant-j-ed.ps1").read_text(encoding="utf-8-sig")
        self.assertIn("'Faire du ménage…'", fenetre)
        bloc = fenetre[fenetre.index("function Show-MenageJed"):fenetre.index("function Start-PlaceOccupeeJed")]
        for attendu in ("Find-MenageJed", "CheckedListBox", "Confirm-ChoixJed", "Invoke-MenageJed", "Update-ListeJed"):
            self.assertIn(attendu, bloc)

    def test_module_never_deletes_for_good(self):
        module = (ROOT / "assistant" / "AssistantJed.psm1").read_text(encoding="utf-8-sig")
        bloc = module[module.index("# --- Faire du ménage (2.0.5, lot 2)"):module.index("function Invoke-MenageJed")]
        bloc += module[module.index("function Invoke-MenageJed"):][:6000]
        for interdit in ("Remove-Item", "DeletePermanently", "'volume', 'rm'", "'down'", "rm -rf"):
            self.assertNotIn(interdit, bloc)
        self.assertIn("SendToRecycleBin", bloc)


class MenuMenageTests(l203.LinuxTestCase):
    def setUp(self):
        super().setUp()
        self.service = self.make_install("jed-2.0.5", "jed-essai", version="2.0.5")
        self.ancien = self.make_install("jed-2.0.4", "jed-essai", version="2.0.4")
        liste = self.home / ".local" / "share" / "J-ed" / "installations.txt"
        liste.parent.mkdir(parents=True)
        liste.write_text(f"{self.service}\n{self.ancien}\n", encoding="utf-8")
        self.bin = self.tmp / "bin-gio"
        self.bin.mkdir()
        (self.bin / "gio").write_text(FAUX_GIO)
        (self.bin / "gio").chmod(0o755)

    def lancer(self, entrees):
        en_marche = json.dumps([{"Name": "jed-essai", "Status": "running(8)",
                                 "ConfigFiles": str(self.service / "docker-compose.yml")}])
        env = self.env(FAKE_ACTUEL=str(self.service), FAKE_COMPOSE_LS=en_marche, FAKE_IMAGES_LS="",
                       FAKE_PS_IMAGES="", CORBEILLE_ESSAI=str(self.tmp / "Corbeille"))
        env["PATH"] = str(self.bin) + os.pathsep + env["PATH"]
        return subprocess.run([l203.PWSH, "-NoProfile", "-File", str(l203.MENU)], capture_output=True, text=True,
                              timeout=300, env=env, input=entrees)

    def test_menu_lists_toggles_and_needs_a_yes(self):
        # 11 : ménage ; « 1 » décoche l'ancien dossier, « 1 » le recoche ; Entrée ; refus ; puis on sort.
        r = self.lancer("10\n11\n1\n1\n\nn\n\n0\n0\n")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("  11. Faire du ménage (anciens dossiers, images inutilisées)", r.stdout)
        self.assertIn("== Faire du ménage", r.stdout)
        self.assertIn(f"  1. [x] Dossier de « jed-essai » (J-ed 2.0.4), non utilisé : {self.ancien}", r.stdout)
        self.assertIn(f"  1. [ ] Dossier de « jed-essai » (J-ed 2.0.4), non utilisé : {self.ancien}", r.stdout)
        self.assertIn("Rien n'a été fait.", r.stdout)
        self.assertTrue(self.ancien.exists())

    def test_menu_does_it_after_yes(self):
        r = self.lancer("10\n11\n\no\n\n0\n0\n")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("envoyé à la Corbeille", r.stdout)
        self.assertIn("Ménage terminé.", r.stdout)
        self.assertFalse(self.ancien.exists())
        self.assertTrue(self.service.exists())
