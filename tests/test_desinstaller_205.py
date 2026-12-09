"""2.0.5, lot 4 : désinstaller (décision D7 et décisions de l'utilisateur du 09/12).

Toujours une dernière sauvegarde d'abord ; (a) en gardant les données : conteneurs retirés, raccourcis retirés,
dossiers à la Corbeille (faux « gio »), installation retirée de la liste, images de ses versions enlevées ; (b) tout
effacer : en plus, les volumes de CETTE installation seulement. Installation montrée sur le réseau : retour au mode
local d'abord. Faux « docker » : tests/fixtures/mise_a_jour/docker. Données fictives.
"""
import json
import os
import subprocess
from pathlib import Path

from django.conf import settings

from tests import test_linux_203 as l203
from tests.test_menage_205 import FAUX_GIO, MenageTestCase, labels

ROOT = Path(settings.BASE_DIR)
MODULE = ROOT / "assistant" / "AssistantJed.psm1"
VOLUMES = "jed_db-data\\njed_app-data\\njed_ollama-models\\njedx_intrus"


class DesinstallerTestCase(MenageTestCase):
    def setUp(self):
        super().setUp()
        self.autre = self.make_install("autre-2.0.3", "autre", version="2.0.3")
        self.raccourcis = [self.tmp / "Bureau", self.tmp / "Applications"]
        for d in self.raccourcis:
            d.mkdir()
            (d / "J-ed - jed.url").write_text("[InternetShortcut]\nURL=http://localhost:8000/\n")
            (d / "j-ed-jed.desktop").write_text("[Desktop Entry]\nName=J-ed - jed\n")
            (d / "j-ed-autre.desktop").write_text("[Desktop Entry]\nName=J-ed - autre\n")
        (self.raccourcis[0] / "j-ed-assistant.desktop").write_text(f"[Desktop Entry]\nPath={self.service}\n")
        (self.raccourcis[1] / "j-ed-assistant.desktop").write_text(f"[Desktop Entry]\nPath={self.autre}\n")
        self.derniere = self.tmp / "derniere-sauvegarde.tar"
        self.derniere.write_bytes(b"x")
        self.fichier_liste = self.tmp / "liste.txt"
        self.fichier_liste.write_text(f"{self.service}\n{self.ancien}\n{self.autre}\n", encoding="utf-8")

    def code(self, tout=False, sauvegarde=None, sans_invoke=False):
        dossiers = "@(" + ", ".join(f"'{d}'" for d in self.raccourcis) + ")"
        inst = self.liste_installations(self.service, self.ancien, self.rate, self.autre)
        code = (self.prelude() + f"$p = Get-PlanDesinstallationJed (Get-InstallationJed '{self.ancien}') {inst} "
                f"-DossiersRaccourcis {dossiers}; ")
        if sans_invoke:
            return code + "$p"
        sauvegarde = self.derniere if sauvegarde is None else sauvegarde
        return code + (f"$x = Invoke-DesinstallationJed $p '{sauvegarde}' -DossierJournal '{self.tmp}' "
                       f"-FichierListe '{self.fichier_liste}' -DossiersRaccourcis {dossiers}"
                       + (" -ToutEffacer" if tout else "") + "; [pscustomobject]@{ Plan = $p; Res = $x }")

    def lancer(self, tout=False, sans_invoke=False, **fake):
        fake.setdefault("ps_labels", labels(self.service, self.service))
        fake.setdefault("volumes_projet", VOLUMES)
        fake.setdefault("ps_ids", "c1\\nc2")
        fake.setdefault("ps_images", "")
        fake.setdefault("images_ls", "japon-explorateur|2.0.5|1.2GB\\njapon-explorateur|2.0.4-avant-maj|1.1GB\\n"
                                     "japon-explorateur|2.0.3|1GB\\npostgres|15-bookworm|400MB")
        fake.setdefault("df", "Local Volumes space usage:\\n\\nVOLUME NAME   LINKS   SIZE\\njed_db-data   1   45.2MB\\n"
                              "jed_app-data   1   12.5MB\\n\\nBuild cache usage: 0B")
        return self.ps(self.code(tout=tout, sans_invoke=sans_invoke), actuel=self.service, **fake)


class PlanTests(DesinstallerTestCase):
    def test_plan_lists_every_folder_volume_and_shortcut_and_changes_nothing(self):
        p = self.lancer(sans_invoke=True)
        self.assertTrue(p["Ok"], p)
        self.assertEqual(p["Service"], str(self.service), "dossier en service désigné par Docker")
        self.assertEqual({d["Dossier"] for d in p["Dossiers"]}, {str(self.service), str(self.ancien), str(self.rate)})
        self.assertEqual([v["Nom"] for v in p["Volumes"]], ["jed_db-data", "jed_app-data", "jed_ollama-models"])
        self.assertEqual(p["TailleVolumes"], 57700000)
        self.assertEqual(len(p["Raccourcis"]), 4)
        self.assertFalse(p["Protegee"])
        self.assertFalse(p["Reseau"])
        self.assertEqual([a["Nom"] for a in p["Autres"]], ["autre"])
        self.assertFalse([a for a in self.appels() if a.startswith(("rm ", "volume rm", "image rm", "network rm"))])

    def test_docker_silent_or_mixed_folders_refuse(self):
        p = self.lancer(sans_invoke=True, ps_code=1)
        self.assertFalse(p["Ok"])
        self.assertIn("Docker ne répond pas", p["Raison"])
        p = self.lancer(sans_invoke=True, ps_labels=labels(self.service, self.ancien))
        self.assertFalse(p["Ok"])
        self.assertIn("dossiers mélangés", p["Raison"])

    def test_folder_holding_a_backup_is_kept(self):
        (self.rate / "sauvegarde-20261201-101500-full-2.0.6-linux.tar").write_bytes(b"x")
        p = self.lancer(sans_invoke=True)
        garde = {d["Dossier"]: d["Garde"] for d in p["Dossiers"]}
        self.assertIn("il contient une sauvegarde", garde[str(self.rate)])
        self.assertEqual(garde[str(self.service)], "")


class DesinstallerTests(DesinstallerTestCase):
    def test_keep_data_removes_containers_shortcuts_folders_but_never_volumes(self):
        r = self.lancer()
        x = r["Res"]
        self.assertTrue(x["Ok"], x)
        appels = self.appels()
        self.assertIn("rm -f c1 c2", appels)
        self.assertIn("network rm 0123456789ab", appels)
        self.assertFalse([a for a in appels if a.startswith("volume rm")], "données gardées")
        self.assertFalse([a for a in appels if "compose down" in a])
        for d in (self.service, self.ancien, self.rate):
            self.assertFalse(d.exists())
            self.assertTrue((self.corbeille / d.name).exists(), "à la Corbeille, récupérable")
        self.assertTrue(self.autre.exists())
        self.assertEqual(self.fichier_liste.read_text(encoding="utf-8").split(), [str(self.autre)])
        for d in self.raccourcis:
            self.assertFalse((d / "J-ed - jed.url").exists())
            self.assertFalse((d / "j-ed-jed.desktop").exists())
            self.assertTrue((d / "j-ed-autre.desktop").exists())
        self.assertFalse((self.raccourcis[0] / "j-ed-assistant.desktop").exists(), "il lançait le dossier qui part")
        self.assertTrue((self.raccourcis[1] / "j-ed-assistant.desktop").exists(), "il lance l'autre installation")
        self.assertIn("image rm japon-explorateur:2.0.5", appels)
        self.assertIn("image rm japon-explorateur:2.0.4-avant-maj", appels)
        self.assertNotIn("image rm japon-explorateur:2.0.3", appels, "version de l'autre installation")
        self.assertNotIn("image rm postgres:15-bookworm", appels)
        self.assertTrue(self.sauv.exists() and any(self.sauv.iterdir()), "sauvegardes non touchées")
        self.assertTrue(self.derniere.exists())
        texte = "\n".join(x["Lignes"])
        self.assertIn("remettez le dossier depuis la Corbeille", texte)
        self.assertTrue(Path(x["Journal"]).name.startswith("desinstallation-"))

    def test_erase_everything_removes_only_this_installation_volumes(self):
        x = self.lancer(tout=True)["Res"]
        self.assertTrue(x["Ok"], x)
        effaces = [a for a in self.appels() if a.startswith("volume rm")]
        self.assertEqual(effaces, ["volume rm jed_db-data", "volume rm jed_app-data", "volume rm jed_ollama-models"])

    def test_a_volume_still_used_is_kept_and_said(self):
        x = self.lancer(tout=True, ps_volume="0123456789ab")["Res"]
        self.assertFalse(x["Ok"])
        self.assertFalse([a for a in self.appels() if a.startswith("volume rm")])
        self.assertIn("un conteneur s'en sert encore", "\n".join(x["Gardes"]))

    def test_nothing_without_the_last_backup(self):
        r = self.ps(self.code(sauvegarde=self.tmp / "absente.tar"), actuel=self.service,
                    ps_labels=labels(self.service, self.service), volumes_projet=VOLUMES, ps_ids="c1")
        self.assertFalse(r["Res"]["Ok"])
        self.assertIn("dernière sauvegarde est introuvable", r["Res"]["Lignes"][0])
        self.assertFalse([a for a in self.appels() if a.startswith(("rm ", "volume rm"))])
        self.assertTrue(self.service.exists())

    def test_containers_that_cannot_be_removed_stop_everything(self):
        x = self.lancer(tout=True, rm_code=1)["Res"]
        self.assertFalse(x["Ok"])
        self.assertTrue(self.service.exists() and self.ancien.exists())
        self.assertFalse([a for a in self.appels() if a.startswith(("volume rm", "image rm"))])
        self.assertIn("rien d'autre n'est fait", "\n".join(x["Lignes"]))

    def test_installation_shown_on_the_network_returns_to_local_mode_first(self):
        env = self.service / ".env"
        env.write_text(env.read_text(encoding="utf-8") + "COMPOSE_PROFILES=reseau\nJED_RESEAU=true\n", encoding="utf-8")
        r = self.lancer()
        self.assertTrue(r["Plan"]["Reseau"])
        appels = self.appels()
        self.assertLess(appels.index("compose --profile reseau rm -s -f caddy"), appels.index("rm -f c1 c2"))
        self.assertIn("Revenue au mode local.", r["Res"]["Lignes"])

    def test_only_two_volume_removals_in_the_module_both_guarded(self):
        module = MODULE.read_text(encoding="utf-8-sig")
        self.assertEqual(module.count("'volume', 'rm'"), 2)
        bloc = module[module.index("function Remove-VolumesInstallationJed"):module.index("function Invoke-DesinstallationJed")]
        self.assertIn('StartsWith("$($Nom)_")', bloc)
        self.assertIn("'volume', 'rm', $v", bloc)
        self.assertNotIn("--force", bloc)
        self.assertNotIn("'-f'", bloc)


class FenetreDesinstallerTests(DesinstallerTestCase):
    def test_window_button_and_typed_confirmations(self):
        fenetre = (ROOT / "assistant" / "assistant-j-ed.ps1").read_text(encoding="utf-8-sig")
        self.assertIn("'Désinstaller…'", fenetre)
        bloc = fenetre[fenetre.index("function Show-DesinstallationJed"):fenetre.index("function Show-MenageJed")]
        for attendu in ("Get-PlanDesinstallationJed", "Save-SauvegardeFinaleJed", "Invoke-DesinstallationJed",
                        "'SUPPRIMER'", "Test-DestinationSauvegardeFinaleJed", "Start-OperationJed", "Update-ListeJed"):
            self.assertIn(attendu, bloc)


class MenuDesinstallerTests(l203.LinuxTestCase):
    def setUp(self):
        super().setUp()
        self.service = self.make_install("jed-2.0.5", "jed-essai", version="2.0.5")
        liste = self.home / ".local" / "share" / "J-ed" / "installations.txt"
        liste.parent.mkdir(parents=True)
        liste.write_text(f"{self.service}\n", encoding="utf-8")
        self.dest = self.tmp / "cle-usb"
        self.dest.mkdir()
        self.bin = self.tmp / "bin-gio"
        self.bin.mkdir()
        (self.bin / "gio").write_text(FAUX_GIO)
        (self.bin / "gio").chmod(0o755)

    def lancer(self, entrees, **extra):
        ls = json.dumps([{"Name": "jed-essai", "Status": "running(8)", "ConfigFiles": str(self.service / "docker-compose.yml")}])
        env = self.env(FAKE_ACTUEL=str(self.service), FAKE_COMPOSE_LS=ls, FAKE_PS_LABELS=labels(self.service).replace(
            "project=jed,", "project=jed-essai,"), FAKE_VOLUMES_PROJET="jed-essai_db-data", FAKE_PS_IDS="c1",
            FAKE_IMAGES_LS="", FAKE_PS_IMAGES="", CORBEILLE_ESSAI=str(self.tmp / "Corbeille"), **extra)
        env["PATH"] = str(self.bin) + os.pathsep + env["PATH"]
        return subprocess.run([l203.PWSH, "-NoProfile", "-File", str(l203.MENU)], capture_output=True, text=True,
                              timeout=300, env=env, input=entrees)

    def test_erase_everything_needs_the_typed_word(self):
        # 13 ; 2 = tout effacer ; 2 = copie de la sauvegarde seulement ; dossier ; mot faux → rien n'est fait.
        r = self.lancer(f"10\n13\n2\n2\n{self.dest}\nsupprimer\n\n0\n0\n")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("  13. Désinstaller…", r.stdout)
        self.assertIn("Tapez SUPPRIMER", r.stdout)
        self.assertIn("Rien n'a été fait.", r.stdout)
        self.assertTrue(self.service.exists())
        self.assertFalse([c for c in self.calls() if " | rm -f" in c or " | volume rm" in c])

    def test_keep_data_after_yes(self):
        r = self.lancer(f"10\n13\n1\n2\n{self.dest}\no\n\n0\n0\n")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("Désinstallation terminée", r.stdout)
        self.assertFalse(self.service.exists())
        self.assertTrue(list(self.dest.glob("sauvegarde-*.tar")), "dernière sauvegarde copiée hors de Docker")
        self.assertFalse([c for c in self.calls() if " | volume rm" in c])
