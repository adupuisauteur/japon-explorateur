"""2.0.2, lot 1 — logique de l'assistant J-ed (assistant/AssistantJed.psm1), sans la fenêtre.

Le module est chargé dans PowerShell 7 ; les commandes Docker sont simulées par le faux « docker » des tests de
mise à jour (tests/fixtures/mise_a_jour). Ignoré si PowerShell (pwsh) n'est pas installé. L'essai réel sous
Windows PowerShell 5.1, avec la fenêtre, se fait à la recette.
"""
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import zipfile
from pathlib import Path

from django.conf import settings
from django.test import SimpleTestCase

ROOT = Path(settings.BASE_DIR)
MODULE = ROOT / "assistant" / "AssistantJed.psm1"
SCRIPT_MAJ = ROOT / "mettre-a-jour.ps1"
FAKE_DOCKER_DIR = ROOT / "tests" / "fixtures" / "mise_a_jour"
SECRET_FICTIF = "mot-de-passe-fictif-de-l-assistant"
PWSH = shutil.which("pwsh") or ("/opt/pwsh/pwsh" if Path("/opt/pwsh/pwsh").exists() else None)


class ModuleFileTests(SimpleTestCase):
    def test_bom_and_crlf_for_windows_powershell_51(self):
        data = MODULE.read_bytes()
        self.assertTrue(data.startswith(b"\xef\xbb\xbf"), "UTF-8 avec BOM")
        self.assertNotIn(b"\n", data.replace(b"\r\n", b""), "fins de ligne CRLF seulement")

    def test_never_removes_volumes_nor_confirms_alone(self):
        code = re.sub(r"<#.*?#>", "", MODULE.read_text(encoding="utf-8-sig"), flags=re.S)
        code = "\n".join(l for l in code.splitlines() if not l.lstrip().startswith("#"))
        self.assertNotRegex(code, r"'down'|\bdown -v\b|'-v'|--volumes")
        self.assertNotIn("'-Oui'", code.replace("$x -ne '-Oui'", ""), "jamais -Oui ajouté par l'assistant")

    def test_native_commands_never_stop_on_stderr_in_windows_powershell_51(self):
        """Recette 2.0.2-rc3 (T9) : sous Windows PowerShell 5.1, avec « Stop » (réglage de la fenêtre), une ligne
        écrite par docker sur la sortie d'erreur (« Unknown command ») devenait une exception non gérée.
        PowerShell 7 (celui des tests) ne le fait pas : on vérifie donc le code lui-même. Chaque appel direct de
        docker ou de wsl.exe est précédé, dans sa fonction, de « $ErrorActionPreference = 'Continue' »."""
        code = MODULE.read_text(encoding="utf-8-sig")
        fonctions = re.split(r"\r?\n(?=function )", code)
        appels = 0
        for bloc in fonctions:
            for m in re.finditer(r"^\s*(?:\$\w+\s*=\s*)?& (docker|wsl\.exe)\b", bloc, flags=re.M):
                appels += 1
                avant = bloc[:m.start()]
                self.assertIn("$ErrorActionPreference = 'Continue'", avant,
                              f"appel direct sans « Continue » : {bloc.splitlines()[0]}")
        self.assertGreaterEqual(appels, 2)


class AssistantTestCase(SimpleTestCase):
    def setUp(self):
        if PWSH is None:
            self.skipTest("PowerShell (pwsh) absent")
        self.tmp = Path(tempfile.mkdtemp(prefix="assistant-"))
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.log = self.tmp / "docker.log"
        self.liste = self.tmp / "liste" / "installations.txt"

    def make_install(self, folder, name, port=8000, version="2.0.1", sauvegardes=None):
        d = self.tmp / folder
        d.mkdir(parents=True)
        (d / "docker-compose.yml").write_text("name: x\n")
        (d / "VERSION").write_text(f"{version}\n")
        env = f"COMPOSE_PROJECT_NAME={name}\nWEB_PORT={port}\nPOSTGRES_PASSWORD={SECRET_FICTIF}\n"
        if sauvegardes:
            env += f"DOSSIER_SAUVEGARDES={sauvegardes}\n"
        (d / ".env").write_text(env, encoding="utf-8")
        return d

    def ps(self, code, **fake):
        """Exécute du PowerShell avec le module chargé ; le résultat est la dernière sortie, en JSON."""
        actuel = fake.pop("actuel", None)
        if actuel is None:
            actuel = self.tmp / "actuel-par-defaut"
            if not actuel.exists():
                self.make_install("actuel-par-defaut", "jed-defaut")
        env = {k: v for k, v in os.environ.items() if k.lower() not in ("http_proxy", "https_proxy", "all_proxy")}
        # 2.0.3 : les tests tournent parfois en root ; les scripts refusent root sous Linux (JED_UID_ACTUEL le simule).
        env.update(FAKE_DOCKER_LOG=str(self.log), FAKE_ACTUEL=str(actuel), JED_UID_ACTUEL="1000",
                   JED_UID_CONTENEUR=str(os.getuid()),
                   PATH=str(FAKE_DOCKER_DIR) + os.pathsep + os.environ.get("PATH", ""))
        env.update({f"FAKE_{k.upper()}": str(v) for k, v in fake.items()})
        full = ("$ErrorActionPreference = 'Stop'; $PSNativeCommandArgumentPassing = 'Legacy'; "
                f"Import-Module '{MODULE}' -Force; $r = & {{ {code} }}; ConvertTo-Json -InputObject $r -Depth 6 -Compress")
        result = subprocess.run([PWSH, "-NoProfile", "-NonInteractive", "-Command", full],
                                capture_output=True, text=True, timeout=300, env=env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        out = result.stdout.strip().splitlines()
        return json.loads(out[-1]) if out else None


class InstallationsTests(AssistantTestCase):
    def test_describes_an_installation_without_its_secrets(self):
        d = self.make_install("japon-explorateur-2.0.1", "jed-essai-2", port=8002, sauvegardes="D:/Sauvegardes")
        r = self.ps(f"Get-InstallationJed '{d}'")
        self.assertTrue(r["Valide"])
        self.assertEqual((r["Nom"], r["Port"], r["Version"], r["DossierSauvegardes"]),
                         ("jed-essai-2", 8002, "2.0.1", "D:/Sauvegardes"))
        self.assertTrue(r["Essai"])
        self.assertFalse(r["Protegee"])
        self.assertNotIn(SECRET_FICTIF, json.dumps(r))

    def test_protected_main_installation_is_flagged(self):
        d = self.make_install("principale", "japon-explorateur")
        r = self.ps(f"Get-InstallationJed '{d}'")
        self.assertTrue(r["Protegee"])
        self.assertFalse(r["Essai"])

    def test_folder_that_is_not_jed_is_refused_with_a_reason(self):
        (self.tmp / "autre").mkdir()
        r = self.ps(f"Get-InstallationJed '{self.tmp / 'autre'}'")
        self.assertFalse(r["Valide"])
        self.assertIn("docker-compose.yml absent", r["Probleme"])
        d = self.make_install("sans-env", "x")
        (d / ".env").unlink()
        self.assertIn(".env absent", self.ps(f"Get-InstallationJed '{d}'")["Probleme"])
        r = self.ps(f"Get-InstallationJed '{self.tmp / 'disparu'}'")
        self.assertIn("introuvable", r["Probleme"])

    def test_finds_installations_seen_by_docker_and_remembers_them(self):
        a = self.make_install("a", "jed-a", port=8000)
        b = self.make_install("b", "jed-b", port=8001)
        ls = json.dumps([{"Name": "jed-a", "Status": "running(9)", "ConfigFiles": str(a / "docker-compose.yml")},
                         {"Name": "jed-b", "Status": "exited(9)", "ConfigFiles": str(b / "docker-compose.yml")}])
        r = self.ps(f"Find-InstallationsJed -Fichier '{self.liste}'", compose_ls=ls)
        self.assertEqual([(i["Nom"], i["Etat"]) for i in r], [("jed-a", "en marche"), ("jed-b", "arrêtée")])
        self.assertEqual(len(self.liste.read_text(encoding="utf-8").splitlines()), 2, "gardées dans la liste")
        self.assertNotIn(SECRET_FICTIF, self.liste.read_text(encoding="utf-8"))

    def test_list_as_the_window_uses_it_with_two_installations(self):
        """2.0.2-rc3 (recette de la rc2, T3) : avec deux installations, la fenêtre recevait un tableau dans un tableau
        et « SubItems.Add » plantait (System.Object[]). La fenêtre affecte le résultat sans l'entourer de @( )."""
        a = self.make_install("a", "jed-a", version="2.0.1")
        b = self.make_install("b", "jed-a", version="2.0.2")
        self.ps(f"Add-InstallationListeJed -Fichier '{self.liste}' -Dossier '{a}'")
        ls = json.dumps([{"Name": "jed-a", "Status": "running(9)", "ConfigFiles": str(b / "docker-compose.yml")}])
        code = (f"$x = Find-InstallationsJed -Fichier '{self.liste}'; "
                "@($x.Count) + @($x | ForEach-Object { $_.Version.GetType().Name + ' ' + $_.Nom.GetType().Name })")
        r = self.ps(code, compose_ls=ls)
        self.assertEqual(r, [2, "String String", "String String"])
        for vide in ("[]",):
            liste_vide = self.tmp / "vide.txt"
            r = self.ps(f"$x = Find-InstallationsJed -Fichier '{liste_vide}'; @($x).Count", compose_ls=vide)
            self.assertEqual(r, 0)

    def test_window_never_wraps_the_list_in_another_array(self):
        fenetre = (ROOT / "assistant" / "assistant-j-ed.ps1").read_text(encoding="utf-8-sig")
        self.assertNotIn("@(Find-InstallationsJed", fenetre)

    def test_installation_stopped_with_down_is_still_found_from_the_list(self):
        """« docker compose ls » ne voit plus une installation arrêtée par « down » : la liste gardée la retrouve."""
        a = self.make_install("a", "jed-a")
        self.ps(f"Add-InstallationListeJed -Fichier '{self.liste}' -Dossier '{a}'")
        self.ps(f"Add-InstallationListeJed -Fichier '{self.liste}' -Dossier '{a}/'")
        self.assertEqual(len(self.liste.read_text(encoding="utf-8").splitlines()), 1, "sans doublon")
        r = self.ps(f"Find-InstallationsJed -Fichier '{self.liste}'", compose_ls="[]")
        self.assertEqual([(i["Nom"], i["Etat"]) for i in r], [("jed-a", "arrêtée")])

    def test_docker_not_started_still_lists_known_installations(self):
        a = self.make_install("a", "jed-a")
        self.ps(f"Add-InstallationListeJed -Fichier '{self.liste}' -Dossier '{a}'")
        r = self.ps(f"Find-InstallationsJed -Fichier '{self.liste}'", compose_ls="erreur", compose_ls_code=1)
        self.assertEqual([i["Nom"] for i in r], ["jed-a"])


class PrerequisTests(AssistantTestCase):
    def faits(self, **changes):
        base = {"Windows": True, "Bits64": True, "Build": 22631, "MemoireGo": 16, "Virtualisation": True,
                "Wsl": True, "DockerInstalle": True, "DockerDemarre": True, "DisqueLibreGo": 120}
        base.update(changes)
        lines = "; ".join(f"{k} = {self.lit(v)}" for k, v in base.items())
        return f"Test-PrerequisJed -Faits ([pscustomobject]@{{ {lines} }})"

    @staticmethod
    def lit(v):
        if v is None:
            return "$null"
        if isinstance(v, bool):
            return "$true" if v else "$false"
        return str(v)

    def niveaux(self, **changes):
        return {c["Cle"]: (c["Niveau"], c["Aide"]) for c in self.ps(self.faits(**changes))}

    def test_everything_ready(self):
        n = self.niveaux()
        self.assertEqual({k: v[0] for k, v in n.items()},
                         {k: "ok" for k in ("windows", "memoire", "virtualisation", "wsl", "docker", "disque")})

    def test_each_missing_point_is_an_error_with_its_help(self):
        self.assertEqual(self.niveaux(Wsl=False)["wsl"], ("erreur", "AVANT-DE-COMMENCER.html#wsl"))
        self.assertEqual(self.niveaux(DockerInstalle=False, DockerDemarre=False)["docker"],
                         ("erreur", "AVANT-DE-COMMENCER.html#docker"))
        self.assertEqual(self.niveaux(DockerDemarre=False)["docker"],
                         ("erreur", "AVANT-DE-COMMENCER.html#docker-demarre"))
        self.assertEqual(self.niveaux(Virtualisation=False)["virtualisation"][0], "erreur")
        self.assertEqual(self.niveaux(DisqueLibreGo=5)["disque"][0], "erreur")
        self.assertEqual(self.niveaux(MemoireGo=2)["memoire"][0], "erreur")
        self.assertEqual(self.niveaux(Windows=False)["windows"][0], "erreur")

    def test_borderline_points_are_warnings(self):
        self.assertEqual(self.niveaux(MemoireGo=6)["memoire"][0], "attention")
        self.assertEqual(self.niveaux(DisqueLibreGo=15)["disque"][0], "attention")
        self.assertEqual(self.niveaux(Build=19041)["windows"][0], "attention")
        self.assertEqual(self.niveaux(Build=22621)["windows"][0], "attention", "Windows 11 22H2 : trop ancien")
        self.assertEqual(self.niveaux(Build=19045)["windows"][0], "ok", "Windows 10 22H2")
        self.assertEqual(self.niveaux(Virtualisation=None)["virtualisation"][0], "attention")

    def test_facts_are_gathered_without_error(self):
        r = self.ps(f"Get-FaitsSystemeJed -Dossier '{self.tmp}'")
        self.assertTrue(r["DockerInstalle"], "faux docker trouvé")
        self.assertTrue(r["DockerDemarre"])
        self.assertGreater(r["DisqueLibreGo"], 0)
        r = self.ps(f"Get-FaitsSystemeJed -Dossier '{self.tmp}'", docker_info=1)
        self.assertFalse(r["DockerDemarre"])


class NouvelleInstallationTests(AssistantTestCase):
    def installs(self):
        a, b = self.tmp / "parent" / "a", self.tmp / "parent" / "b"
        if not a.exists():
            self.make_install("parent/a", "jed-a", port=8000)
            self.make_install("parent/b", "jed-b", port=8001)
        return f"$i = @((Get-InstallationJed '{a}'), (Get-InstallationJed '{b}'));"

    def test_name_rules(self):
        cases = {
            "jed-c": True, "": False, "Jed": False, "jed é": False, "-jed": False, "a" * 41: False,
            "japon-explorateur": False, "jed-a": False, "jed-ancienne": False,
        }
        for nom, ok in cases.items():
            r = self.ps(self.installs() + f"Test-NomProjetJed -Nom '{nom}' -Installations $i "
                        "-Volumes @('jed-ancienne_db-data', 'autre_media')")
            self.assertEqual(r["Ok"], ok, (nom, r["Raison"]))

    def test_old_data_volumes_block_the_name(self):
        r = self.ps(self.installs() + "Test-NomProjetJed -Nom 'jed-ancienne' -Installations $i "
                    "-Volumes (Get-VolumesDockerJed)", volumes="jed-ancienne_db-data jed-ancienne_media")
        self.assertFalse(r["Ok"])
        self.assertIn("existent encore dans Docker", r["Raison"])

    def test_unknown_volumes_refuse_rather_than_risk(self):
        r = self.ps(self.installs() + "Test-NomProjetJed -Nom 'jed-c' -Installations $i -Volumes $null")
        self.assertFalse(r["Ok"])

    def test_port_of_another_installation_is_refused_and_next_free_port_is_proposed(self):
        r = self.ps(self.installs() + "Test-PortJed -Port 8001 -Installations $i -SansEcoute")
        self.assertFalse(r["Ok"])
        self.assertIn("jed-b", r["Raison"])
        self.assertEqual(self.ps(self.installs() + "Get-PortLibreJed -Installations $i"), 8002)
        self.assertFalse(self.ps("Test-PortJed -Port 80 -SansEcoute")["Ok"])

    def test_port_used_by_another_program_is_refused(self):
        code = ("$l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0); $l.Start(); "
                "$p = $l.LocalEndpoint.Port; $r = Test-PortJed -Port $p; $l.Stop(); $r")
        r = self.ps(code)
        self.assertFalse(r["Ok"])
        self.assertIn("autre programme", r["Raison"])

    def test_default_location_is_the_common_parent(self):
        r = self.ps(self.installs() + "Get-EmplacementParDefautJed -Installations $i -Nom 'jed-c' -Version '2.0.2'")
        self.assertEqual(Path(r), self.tmp / "parent" / "jed-c-2.0.2")
        r = self.ps("Get-EmplacementParDefautJed -Nom 'jed-c' -Version '2.0.2'")
        # 2.0.3 : sous Linux (où tournent les tests), ~/J-ed (décision D5) ; C:\J-ed sous Windows (lu dans le code).
        self.assertEqual(Path(r), Path.home() / "J-ed" / "jed-c-2.0.2")
        self.assertIn("$parent = 'C:\\J-ed'", MODULE.read_text(encoding="utf-8-sig"))


class ArchiveTests(AssistantTestCase):
    def make_archive(self, version="2.0.2", script=b"# script de l'archive\r\n", hash_beside=True):
        archive = self.tmp / f"japon-explorateur-{version}.zip"
        with zipfile.ZipFile(archive, "w") as z:
            z.writestr(f"japon-explorateur-{version}/VERSION", f"{version}\n")
            z.writestr(f"japon-explorateur-{version}/mettre-a-jour.ps1", script)
        if hash_beside:
            Path(f"{archive}.sha256").write_text(f"{hashlib.sha256(archive.read_bytes()).hexdigest()}  {archive.name}\n")
        return archive

    def test_hash_beside_the_archive_is_found_and_checked(self):
        a = self.make_archive()
        r = self.ps(f"Test-EmpreinteJed -Archive '{a}'")
        self.assertTrue(r["Ok"], r)
        self.assertEqual(r["Calculee"], hashlib.sha256(a.read_bytes()).hexdigest())

    def test_hash_elsewhere_or_wrong_or_missing(self):
        a = self.make_archive(hash_beside=False)
        r = self.ps(f"Test-EmpreinteJed -Archive '{a}'")
        self.assertFalse(r["Ok"])
        self.assertIn("sélectionnez-le", r["Raison"])
        ailleurs = self.tmp / "e.sha256"
        ailleurs.write_text(hashlib.sha256(a.read_bytes()).hexdigest() + "\n")
        self.assertTrue(self.ps(f"Test-EmpreinteJed -Archive '{a}' -Empreinte '{ailleurs}'")["Ok"])
        ailleurs.write_text("0" * 64 + "\n")
        r = self.ps(f"Test-EmpreinteJed -Archive '{a}' -Empreinte '{ailleurs}'")
        self.assertFalse(r["Ok"])
        self.assertIn("ne correspond pas", r["Raison"])

    def test_version_and_script_come_from_the_archive_unchanged(self):
        contenu = "\ufeff# script de l'archive, accentué\r\n".encode("utf-8")
        a = self.make_archive(script=contenu)
        self.assertEqual(self.ps(f"Get-VersionArchiveJed '{a}'"), "2.0.2")
        chemin = self.ps(f"Export-ScriptArchiveJed -Archive '{a}' -Dossier '{self.tmp / 'temp'}'")
        self.assertEqual(Path(chemin).read_bytes(), contenu, "octet pour octet (contrôle « script de l'archive »)")


class LancementTests(AssistantTestCase):
    def test_update_arguments_never_include_oui(self):
        r = self.ps("New-ArgumentsMiseAJourJed -Script 'C:\\T\\mettre-a-jour.ps1' -Archive 'C:\\A b\\j.zip' "
                    "-Actuel 'D:\\J ed\\' -DossierSauvegardes 'D:\\S' -Empreinte 'C:\\e.sha256' -Autres @('-Oui')")
        self.assertNotIn("-Oui", r)
        self.assertEqual(r[:5], ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "C:\\T\\mettre-a-jour.ps1"])
        self.assertIn("-Empreinte", r)

    def test_windows_quoting_of_paths(self):
        r = self.ps("Join-ArgumentsJed @('-File', 'C:\\A b\\x.ps1', 'D:\\J ed\\', 'sans', '', 'a\"b')")
        self.assertEqual(r, '-File "C:\\A b\\x.ps1" "D:\\J ed\\\\" sans "" "a\\"b"')

    def test_journal_state(self):
        j = self.tmp / "mise-a-jour.log"
        j.write_text("2026-11-23 12:00:00 ETAPE 6/7 Arrêt\r\n2026-11-23 12:00:01 QUESTION OUI pour arrêter\r\n",
                     encoding="utf-8")
        r = self.ps(f"Get-EtatJournalJed '{j}'")
        self.assertTrue(r["QuestionEnAttente"])
        self.assertEqual(r["Etape"], "6/7 Arrêt")
        with j.open("a", encoding="utf-8") as f:
            f.write("2026-11-23 12:00:05 REPONSE OUI\r\n2026-11-23 12:00:06 RESULTAT code=1\r\n    | ligne 2\r\n"
                    "2026-11-23 12:01:00 FIN code=0 mise à jour réussie\r\n")
        r = self.ps(f"Get-EtatJournalJed '{j}'")
        self.assertFalse(r["QuestionEnAttente"])
        self.assertEqual((r["Fin"], r["Code"], r["Resume"]), (True, 0, "mise à jour réussie"))
        lignes = self.ps(f"Read-JournalJed '{j}'")
        self.assertEqual(lignes[3]["Texte"], "code=1\nligne 2")

    def test_messages_for_every_contract_code(self):
        for code, niveau in [(0, "ok"), (1, "attention"), (2, "attention"), (3, "attention"), (4, "attention"),
                             (5, "erreur"), (9, "erreur")]:
            r = self.ps(f"Get-MessageMiseAJourJed {code}")
            self.assertEqual(r["Niveau"], niveau, code)
            self.assertTrue(r["Titre"] and r["Texte"])
        self.assertEqual(self.ps("Get-MessageVerificationJed 1")["Niveau"], "erreur")

    def test_common_docker_errors_are_explained(self):
        cases = {
            "error during connect: Get http://%2F%2F.%2Fpipe%2FdockerDesktopLinuxEngine": "docker-arrete",
            "Bind for 127.0.0.1:8000 failed: port is already allocated": "port",
            "write /var/lib/docker/x: no space left on device": "disque",
            "failed to solve: python:3.12: failed to resolve source metadata: context deadline exceeded": "internet",
            "docker : Le terme « docker » n'est pas reconnu": "docker-absent",
            "WSL 2 installation is incomplete.": "wsl",
        }
        for texte, cle in cases.items():
            r = self.ps(f"Convert-ErreurDockerJed @'\n{texte}\n'@")
            self.assertEqual(r["Cle"], cle, texte)
        self.assertIsNone(self.ps("Convert-ErreurDockerJed 'tout va bien'"))


class ScriptRunTests(AssistantTestCase):
    """Le vrai mettre-a-jour.ps1, lancé par l'assistant ; l'utilisateur répond à la question du journal."""

    def setUp(self):
        super().setUp()
        self.current = self.make_install("installation-2.0.1", "jed-essai", version="2.0.1")
        archive = self.tmp / "japon-explorateur-2.0.2.zip"
        with zipfile.ZipFile(archive, "w") as z:
            z.writestr("VERSION", "2.0.2\n")
            z.writestr("docker-compose.yml", "name: ${COMPOSE_PROJECT_NAME}\n")
        Path(f"{archive}.sha256").write_text(hashlib.sha256(archive.read_bytes()).hexdigest() + "\n")
        self.archive = archive

    def run_update(self, reponse):
        code = (
            f"$a = New-ArgumentsMiseAJourJed -Script '{SCRIPT_MAJ}' -Archive '{self.archive}' -Actuel '{self.current}' "
            f"-DossierSauvegardes '{self.tmp / 'sauvegardes'}' -Autres @('-DelaiStabilite', '0'); "
            "$questions = New-Object System.Collections.Generic.List[string]; "
            f"$r = Invoke-ScriptJed -Moteur '{PWSH}' -Arguments $a "
            f"-SurQuestion {{ param($q) $questions.Add($q); ${'true' if reponse else 'false'} }}; "
            "[pscustomobject]@{ Code = $r.Code; Journal = $r.Journal; Questions = $questions.ToArray(); "
            "Etat = (Get-EtatJournalJed $r.Journal); Lignes = $r.Lignes }"
        )
        return self.ps(code, actuel=self.current)

    def test_user_says_oui_and_the_update_succeeds(self):
        r = self.run_update(True)
        self.assertEqual(r["Code"], 0, "\n".join(r["Lignes"]))
        self.assertEqual(r["Questions"], ["OUI pour arrêter l'ancienne version et démarrer la nouvelle"])
        self.assertEqual((r["Etat"]["Fin"], r["Etat"]["Code"]), (True, 0))
        calls = self.log.read_text().splitlines()
        self.assertTrue(any(c.endswith("| compose down") for c in calls))
        self.assertNotIn(SECRET_FICTIF, Path(r["Journal"]).read_text(encoding="utf-8"))

    def test_user_says_no_and_nothing_is_stopped(self):
        r = self.run_update(False)
        self.assertEqual(r["Code"], 2, "\n".join(r["Lignes"]))
        self.assertEqual(len(r["Questions"]), 1)
        calls = self.log.read_text().splitlines()
        self.assertTrue(any(c.endswith("| compose build") for c in calls), "question posée après la construction")
        self.assertFalse(any(c.endswith("| compose down") for c in calls))


class OperationsTests(AssistantTestCase):
    def test_actions_use_stop_and_never_remove_volumes(self):
        self.assertEqual(self.ps("Get-CommandeActionJed 'Arreter'"), ["compose", "stop"])
        self.assertEqual(self.ps("Get-CommandeActionJed 'Demarrer'"), ["compose", "up", "-d"])
        d = self.make_install("a", "jed-a", port=8003)
        self.assertEqual(self.ps(f"Get-AdresseJed (Get-InstallationJed '{d}')"), "http://localhost:8003/")

    def test_backup_is_copied_and_checked(self):
        sauvegardes = self.tmp / "sauvegardes"
        d = self.make_install("a", "jed-a", sauvegardes=str(sauvegardes))
        r = self.ps(f"Invoke-SauvegardeJed (Get-InstallationJed '{d}')", actuel=d)
        self.assertTrue(r["Ok"], r["Message"])
        self.assertEqual(Path(r["Copie"]).parent, sauvegardes)

    def test_failed_backup_is_reported(self):
        d = self.make_install("a", "jed-a", sauvegardes=str(self.tmp / "s"))
        r = self.ps(f"Invoke-SauvegardeJed (Get-InstallationJed '{d}')", actuel=d, backup="echec-130")
        self.assertFalse(r["Ok"])
        self.assertIn("La sauvegarde a échoué", r["Message"])

    def test_last_backup_reminder(self):
        s = self.tmp / "s"
        s.mkdir()
        d = self.make_install("a", "jed-a", sauvegardes=str(s))
        self.assertIsNone(self.ps(f"Get-DerniereSauvegardeJed (Get-InstallationJed '{d}')"))
        (s / "ancienne.tar").write_text("x")
        (s / "recente.tar").write_text("x")
        os.utime(s / "ancienne.tar", (0, 0))
        r = self.ps(f"Get-DerniereSauvegardeJed (Get-InstallationJed '{d}') -Maintenant ((Get-Date).AddDays(12))")
        self.assertEqual((Path(r["Fichier"]).name, r["Jours"], r["Texte"]), ("recente.tar", 12, "il y a 12 jours"))
        self.assertEqual(self.ps("Format-AncienneteJed 0"), "aujourd'hui")


class FenetreFileTests(SimpleTestCase):
    """2.0.2, lot 2 — la fenêtre (assistant-j-ed.ps1) et J-ed.cmd. L'affichage lui-même s'essaie sous Windows."""

    FENETRE = ROOT / "assistant" / "assistant-j-ed.ps1"

    def test_r23_window_puts_the_new_version_in_name_version(self):
        # Recette du 01/12 (W1, R23) : comme le menu Linux (R13), la fenêtre donne -Destination « nom-version ».
        code = self.FENETRE.read_text(encoding="utf-8-sig")
        self.assertIn("try { $versionArchive = Get-VersionArchiveJed $archive } catch { $versionArchive = '' }", code)
        self.assertIn("$autres = @('-Destination', (Get-DestinationMiseAJourJed -Installation $i -Version $versionArchive))", code)
        self.assertIn("-Empreinte $empreinte -Autres $autres", code)
    CMD = ROOT / "J-ed.cmd"

    def test_window_script_is_bom_crlf_and_never_confirms_alone(self):
        data = self.FENETRE.read_bytes()
        self.assertTrue(data.startswith(b"\xef\xbb\xbf"))
        self.assertNotIn(b"\n", data.replace(b"\r\n", b""))
        code = re.sub(r"<#.*?#>", "", data.decode("utf-8-sig"), flags=re.S)
        self.assertNotIn("-Oui", code)
        self.assertNotRegex(code, r"down -v|'-v'|--volumes")

    def test_account_list_keeps_the_window_alive(self):
        """Recette 2.0.2-rc3 (T9) : la liste des comptes passe par un processus à part (fenêtre active, sortie
        d'erreur lue comme du texte), comme le changement du mot de passe."""
        code = self.FENETRE.read_text(encoding="utf-8-sig")
        self.assertRegex(code, r"Get-ComptesJed \$i -SurAttente ")

    def test_cmd_launches_the_window_without_console(self):
        data = self.CMD.read_bytes()
        self.assertTrue(data.isascii(), "J-ed.cmd en ASCII (pas d'accent pour cmd.exe)")
        self.assertNotIn(b"\n", data.replace(b"\r\n", b""))
        texte = data.decode("ascii")
        self.assertIn('-ExecutionPolicy Bypass', texte)
        self.assertIn('-Sta', texte)
        self.assertIn('"%~dp0assistant\\assistant-j-ed.ps1"', texte)
        # 2.0.2-rc5 (R6) : PowerShell lancé caché dès le départ (le Terminal de Windows 11 ignore -WindowStyle
        # Hidden donné après coup), avec repli sur l'ancien lancement.
        self.assertIn("Start-Process -FilePath powershell.exe -WindowStyle Hidden", texte)
        self.assertIn('set "JED_ASSISTANT=%~dp0assistant\\assistant-j-ed.ps1"', texte)
        self.assertIn("if errorlevel 1 start", texte)

    def test_scripts_parse_and_every_called_function_exists(self):
        if PWSH is None:
            self.skipTest("PowerShell (pwsh) absent")
        code = (
            "$e = $null; $t = $null; "
            f"$ast = [System.Management.Automation.Language.Parser]::ParseFile('{self.FENETRE}', [ref]$t, [ref]$e); "
            "if ($e.Count) { throw ($e | ForEach-Object { $_.Message + ' ligne ' + $_.Extent.StartLineNumber }) -join '; ' }; "
            "$definies = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Name }); "
            "$appelees = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | "
            "ForEach-Object { $_.GetCommandName() } | Where-Object { $_ -like '*Jed' } | Sort-Object -Unique); "
            f"Import-Module '{MODULE}' -Force; $module = @(Get-Command -Module AssistantJed | ForEach-Object {{ $_.Name }}); "
            "@($appelees | Where-Object { $_ -notin $definies -and $_ -notin $module })"
        )
        r = subprocess.run([PWSH, "-NoProfile", "-NonInteractive", "-Command", code],
                           capture_output=True, text=True, timeout=120)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.strip(), "", "fonctions appelées mais définies nulle part")


class RaccourcisEtCompteRenduTests(AssistantTestCase):
    def test_shortcut_to_jed_uses_the_port_of_the_instance(self):
        d = self.make_install("a", "jed-essai-2", port=8002)
        bureau, menu = self.tmp / "Bureau", self.tmp / "Menu"
        r = self.ps(f"New-RaccourcisJed (Get-InstallationJed '{d}') '{d}' -Dossiers @('{bureau}', '{menu}')")
        self.assertEqual(sorted(Path(x).name for x in r), ["J-ed - jed-essai-2.url"] * 2)
        texte = (bureau / "J-ed - jed-essai-2.url").read_text(encoding="ascii")
        self.assertIn("URL=http://localhost:8002/", texte)

    def test_secrets_are_masked(self):
        texte = ("POSTGRES_PASSWORD=abc123 DJANGO_SECRET_KEY: \"zz9\" postgres://jed:motdepasse@db:5432/jed "
                 "contact prenom.nom@exemple.fr valeur-fictive-du-env")
        r = self.ps(f"Protect-TexteJed @'\n{texte}\n'@ @('valeur-fictive-du-env')")
        for secret in ("abc123", "zz9", "motdepasse", "prenom.nom@exemple.fr", "valeur-fictive-du-env"):
            self.assertNotIn(secret, r)
        self.assertIn("POSTGRES_PASSWORD=***", r)

    def test_report_contains_no_secret_and_no_env_file(self):
        sauvegardes = self.tmp / "sauvegardes"
        sauvegardes.mkdir()
        (sauvegardes / "mise-a-jour-20261123-120000.log").write_text(
            f"2026-11-23 12:00:00 INFO mot {SECRET_FICTIF} dans le journal\r\n", encoding="utf-8")
        d = self.make_install("a", "jed-a", sauvegardes=str(sauvegardes))
        logs = f"web-1 | connexion avec {SECRET_FICTIF} ; utilisateur auteur@exemple.org connecté"
        zip_path = self.ps(f"New-CompteRenduJed -Installation (Get-InstallationJed '{d}') -Destination '{self.tmp / 'bureau'}' "
                           "-VersionAssistant '2.0.2'", actuel=d, logs=logs)
        with zipfile.ZipFile(zip_path) as z:
            noms = z.namelist()
            contenu = "\n".join(z.read(n).decode("utf-8") for n in noms)
        self.assertIn("compte-rendu.txt", noms)
        self.assertIn("mise-a-jour-20261123-120000.log", noms)
        self.assertNotIn(".env", noms)
        self.assertNotIn(SECRET_FICTIF, contenu)
        self.assertNotIn("auteur@exemple.org", contenu)
        self.assertIn("Docker (moteur) : 29.9.3", contenu)
        self.assertIn("Nom : jed-a", contenu)

    def test_docker_from_the_window_runs_as_a_separate_process(self):
        """Avec -SurAttente, la commande Docker tourne à part (la fenêtre reste active) et rend le même résultat."""
        d = self.make_install("a", "jed-a")
        r = self.ps(f"$n = 0; $x = Invoke-DockerJed '{d}' @('compose', 'ps', '-a') -SurAttente {{ $n++ }}; $x", actuel=d)
        self.assertEqual(r["Code"], 0)
        self.assertIn("x-web-1", r["Texte"])
        self.assertTrue(self.log.read_text().splitlines()[-1].startswith(f"{d} | compose ps -a"), "dans le dossier")

    def test_verification_report_path_is_read(self):
        r = self.ps("Get-RapportVerificationJed @('…', 'Rapport enregistré : C:\\J-ed\\verification-j-ed-20261123-1200.txt')")
        self.assertEqual(r, "C:\\J-ed\\verification-j-ed-20261123-1200.txt")


class GitHubTests(AssistantTestCase):
    """Dernière version publiée : réponses de GitHub simulées par un petit serveur local."""

    def setUp(self):
        super().setUp()
        import http.server
        import threading

        self.site = self.tmp / "site"
        (self.site / "repos" / "x" / "y" / "releases").mkdir(parents=True)
        (self.site / "dl").mkdir()
        archive = self.site / "dl" / "japon-explorateur-2.0.2.zip"
        with zipfile.ZipFile(archive, "w") as z:
            z.writestr("japon-explorateur-2.0.2/VERSION", "2.0.2\n")
        (self.site / "dl" / "japon-explorateur-2.0.2.zip.sha256").write_text(
            f"{hashlib.sha256(archive.read_bytes()).hexdigest()}  {archive.name}\n")
        site = str(self.site)

        class Handler(http.server.SimpleHTTPRequestHandler):
            def __init__(self, *a, **k):
                super().__init__(*a, directory=site, **k)

            def log_message(self, *a):
                pass

        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.shutdown)
        self.base = f"http://127.0.0.1:{self.server.server_port}"

    def release(self, tag="2.0.2", assets=("japon-explorateur-2.0.2.zip", "japon-explorateur-2.0.2.zip.sha256")):
        data = {"tag_name": tag, "published_at": "2026-11-30T15:00:00Z", "assets": [
            {"name": n, "size": (self.site / "dl" / n).stat().st_size, "browser_download_url": f"{self.base}/dl/{n}"}
            for n in assets]}
        (self.site / "repos" / "x" / "y" / "releases" / "latest").write_text(json.dumps(data))

    def test_newer_release_is_found_downloaded_and_checked(self):
        self.release()
        info = self.ps(f"Get-DerniereVersionGitHubJed -Api '{self.base}' -Depot 'x/y'")
        self.assertTrue(info["Ok"], info)
        self.assertEqual(info["Version"], "2.0.2")
        self.assertEqual(self.ps("Compare-VersionJed '2.0.2' '2.0.1'"), 1)
        self.assertEqual(self.ps("Compare-VersionJed '2.0.1' '2.0.1'"), 0)
        self.assertEqual(self.ps("Compare-VersionJed 'v2.0.1' '2.0.2-apercu'"), -1)
        dossier = self.tmp / "Telechargements"
        r = self.ps(f"$i = Get-DerniereVersionGitHubJed -Api '{self.base}' -Depot 'x/y'; Save-DerniereVersionJed $i '{dossier}'")
        self.assertTrue(r["Ok"], r)
        self.assertEqual(Path(r["Archive"]).read_bytes(), (self.site / "dl" / "japon-explorateur-2.0.2.zip").read_bytes())

    def test_release_without_hash_file_is_refused(self):
        self.release(assets=("japon-explorateur-2.0.2.zip",))
        info = self.ps(f"Get-DerniereVersionGitHubJed -Api '{self.base}' -Depot 'x/y'")
        self.assertFalse(info["Ok"])
        self.assertIn("à la main", info["Raison"])

    def test_github_unreachable_gives_a_clear_reason(self):
        info = self.ps("Get-DerniereVersionGitHubJed -Api 'http://127.0.0.1:9' -Depot 'x/y'")
        self.assertFalse(info["Ok"])
        self.assertIn("GitHub ne répond pas", info["Raison"])


class ProxyTests(AssistantTestCase):
    def test_system_proxy_is_found(self):
        # PowerShell 7 sous Linux lit le proxy dans les variables d'environnement (au démarrage) ; Windows, dans
        # ses réglages (PAC compris).
        env = {k: v for k, v in os.environ.items() if k.lower() not in ("http_proxy", "https_proxy", "all_proxy", "no_proxy")}
        env.update(HTTPS_PROXY="http://proxy.exemple:3128", HTTP_PROXY="http://proxy.exemple:3128")
        r = subprocess.run([PWSH, "-NoProfile", "-NonInteractive", "-Command",
                            f"Import-Module '{MODULE}'; Get-ProxySystemeJed"], capture_output=True, text=True,
                           timeout=60, env=env)
        self.assertEqual(r.stdout.strip(), "http://proxy.exemple:3128", r.stderr)

    def test_proxy_address_rules(self):
        self.assertTrue(self.ps("Test-AdresseProxyJed 'http://proxy.exemple:3128'")["Ok"])
        for mauvais in ("proxy:3128", "http://jean:secret@proxy:3128", ""):
            self.assertFalse(self.ps(f"Test-AdresseProxyJed '{mauvais}'")["Ok"], mauvais)

    def test_env_gets_the_proxy_and_keeps_everything_else(self):
        env = self.tmp / ".env"
        avant = "﻿COMPOSE_PROJECT_NAME=jed-a\r\nHTTP_PROXY=http://ancien:1\r\nPOSTGRES_PASSWORD=x\r\n"
        env.write_bytes(avant.encode("utf-8"))
        self.ps(f"Set-ProxyEnvJed -Fichier '{env}' -Proxy 'http://proxy.exemple:3128'")
        data = env.read_bytes()
        self.assertTrue(data.startswith(b"\xef\xbb\xbf"), "BOM gardé")
        texte = data.decode("utf-8-sig")
        self.assertIn("COMPOSE_PROJECT_NAME=jed-a\r\n", texte)
        self.assertIn("POSTGRES_PASSWORD=x\r\n", texte)
        self.assertNotIn("ancien", texte)
        self.assertIn("HTTPS_PROXY=http://proxy.exemple:3128\r\n", texte)
        self.assertIn("NO_PROXY=localhost,127.0.0.1,db,redis,argos,ollama,web\r\n", texte)
        copies = list(self.tmp.glob(".env.avant-proxy-*"))
        self.assertEqual(len(copies), 1)
        self.assertEqual(copies[0].read_bytes(), avant.encode("utf-8"), "ancien .env gardé à côté")
        self.ps(f"Set-ProxyEnvJed -Fichier '{env}' -Proxy 'http://proxy.exemple:3128'")
        self.assertEqual(env.read_text(encoding="utf-8-sig").count("HTTPS_PROXY="), 1, "jamais en double")

    def test_env_never_gets_a_password(self):
        env = self.tmp / ".env"
        env.write_text("A=1\n")
        code = f"try {{ Set-ProxyEnvJed -Fichier '{env}' -Proxy 'http://jean:secret@proxy:3128'; 'ecrit' }} catch {{ 'refuse' }}"
        self.assertEqual(self.ps(code), "refuse")
        self.assertEqual(env.read_text(), "A=1\n")

    def test_compose_passes_the_proxy_empty_by_default(self):
        texte = (ROOT / "docker-compose.yml").read_text(encoding="utf-8")
        for nom in ("HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY"):
            valeur = "${" + nom + ":-}"
            # arguments de construction (application et Argos, majuscules et minuscules), conteneurs Argos et Ollama
            self.assertEqual(texte.count(f"{nom}: {valeur}"), 4, nom)
            self.assertNotIn(f"{nom.lower()}:", texte, "jamais la même clé en minuscules (2.0.2-rc1, recette T2)")
        self.assertIn("  env_file: .env\n", texte, "les conteneurs de J-ed reçoivent le .env")

    def test_compose_never_has_two_keys_differing_only_by_case(self):
        """2.0.2-rc1 (recette T2) : HTTP_PROXY et http_proxy dans un même bloc rendaient la configuration illisible
        pour Windows PowerShell (ConvertFrom-Json), et toute mise à jour s'arrêtait."""
        pile = []  # (indentation, clés déjà vues en minuscules)
        for numero, ligne in enumerate((ROOT / "docker-compose.yml").read_text(encoding="utf-8").splitlines(), 1):
            m = re.match(r"^( *)([A-Za-z0-9_.-]+):", ligne)
            if not m or ligne.lstrip().startswith("#"):
                continue
            indent, cle = len(m.group(1)), m.group(2).lower()
            while pile and pile[-1][0] > indent:
                pile.pop()
            if not pile or pile[-1][0] < indent:
                pile.append((indent, set()))
            self.assertNotIn(cle, pile[-1][1], f"ligne {numero} : clé « {m.group(2)} » en double (casse)")
            pile[-1][1].add(cle)

    def test_dockerfile_gives_the_proxy_to_apt(self):
        dockerfile = (ROOT / "docker" / "Dockerfile").read_text(encoding="utf-8")
        self.assertIn('export http_proxy="$HTTP_PROXY"', dockerfile)
        self.assertNotIn("ENV HTTP_PROXY", dockerfile, "le proxy n'est jamais gardé dans l'image")

    def test_numbers_are_written_the_french_way(self):
        self.assertEqual(self.ps("Format-NombreJed 15.94"), "15,9")
        self.assertEqual(self.ps("Format-NombreJed 16"), "16")

    def test_backup_already_copied_by_jed_is_not_copied_again(self):
        sauvegardes = self.tmp / "sauvegardes"
        sauvegardes.mkdir()
        (sauvegardes / "sauvegarde-20261114-220000-full.tar").write_bytes(b"contenu-fictif")
        d = self.make_install("a", "jed-a", sauvegardes=str(sauvegardes))
        r = self.ps(f"Invoke-SauvegardeJed (Get-InstallationJed '{d}')", actuel=d)
        self.assertTrue(r["Ok"], r["Message"])
        self.assertFalse(any("compose cp" in c for c in self.log.read_text().splitlines()))


class MaintenanceTests(AssistantTestCase):
    """2.0.2, lot 3 — mot de passe oublié, restauration, réinitialisation, nouvelle installation (arguments)."""

    def test_accounts_are_listed(self):
        d = self.make_install("a", "jed-a")
        r = self.ps(f"Get-ComptesJed (Get-InstallationJed '{d}')", actuel=d)
        self.assertTrue(r["Ok"], r)
        self.assertEqual(r["Comptes"][0]["identifiant"], "auteur-fictif")

    def test_password_goes_through_stdin_only(self):
        d = self.make_install("a", "jed-a")
        mot = "Nouveau-Mot-De-Passe-2026"
        r = self.ps(f"Set-MotDePasseJed (Get-InstallationJed '{d}') 'auteur-fictif' '{mot}'", actuel=d)
        self.assertTrue(r["Ok"], r)
        self.assertIn("Mot de passe changé pour « auteur-fictif »", r["Message"])
        self.assertEqual((self.tmp / "mot-recu").read_text(), mot, "reçu par l'entrée standard")
        self.assertNotIn(mot, self.log.read_text(), "jamais dans les arguments de la commande")

    def test_refused_password_is_reported_without_echoing_it(self):
        d = self.make_install("a", "jed-a")
        r = self.ps(f"Set-MotDePasseJed (Get-InstallationJed '{d}') 'auteur-fictif' 'Xy-123'", actuel=d)
        self.assertFalse(r["Ok"])
        self.assertIn("trop court", r["Message"])

    def test_restore_copies_restores_with_safety_backup_and_restarts(self):
        d = self.make_install("a", "jed-a")
        tar = self.tmp / "sauvegarde-20261120-100000-full.tar"
        tar.write_bytes(b"fictif")
        r = self.ps(f"Invoke-RestaurationJed (Get-InstallationJed '{d}') '{tar}'", actuel=d)
        self.assertTrue(r["Ok"], r)
        self.assertIn("sauvegarde-20261123-150000-full.tar", r["Securite"])
        calls = [c.split(" | ", 1)[1] for c in self.log.read_text().splitlines()]
        cp = next(i for i, c in enumerate(calls) if c.startswith("compose cp "))
        rest = next(i for i, c in enumerate(calls) if "restore_backup" in c)
        restart = calls.index("compose restart")
        self.assertLess(cp, rest)
        self.assertLess(rest, restart)
        self.assertFalse(any("--sans-securite" in c for c in calls), "jamais sans sauvegarde de sécurité")

    def test_failed_restore_mentions_the_safety_backup_and_does_not_restart(self):
        d = self.make_install("a", "jed-a")
        tar = self.tmp / "s.tar"
        tar.write_bytes(b"fictif")
        r = self.ps(f"Invoke-RestaurationJed (Get-InstallationJed '{d}') '{tar}'", actuel=d, restore="ko")
        self.assertFalse(r["Ok"])
        self.assertIn("Sauvegarde de sécurité faite juste avant", r["Message"])
        self.assertNotIn("compose restart", self.log.read_text())
        self.assertFalse(self.ps(f"Invoke-RestaurationJed (Get-InstallationJed '{d}') '{self.tmp / 'x.zip'}'")["Ok"])

    def test_reset_arguments_always_without_the_script_backup(self):
        r = self.ps("New-ArgumentsReinitialisationJed 'C:\\J\\reinitialiser-essai.ps1' -Complet")
        self.assertEqual(r[-2:], ["-SansSauvegarde", "-Complet"])

    def test_installation_arguments(self):
        r = self.ps("New-ArgumentsInstallationJed -Script 'C:\\T\\installer-j-ed.ps1' -Archive 'C:\\a.zip' "
                    "-Destination 'C:\\J-ed\\jed-2-2.0.2' -Nom 'jed-2' -Port 8003 -Proxy 'http://p:3128' -SansArgos")
        self.assertEqual(r[r.index("-Nom") + 1], "jed-2")
        self.assertEqual(r[r.index("-Port") + 1], "8003")
        self.assertIn("-SansArgos", r)
        for code, niveau in [(0, "ok"), (1, "attention"), (3, "attention"), (5, "erreur")]:
            self.assertEqual(self.ps(f"Get-MessageInstallationJed {code}")["Niveau"], niveau)

    def test_new_installation_through_the_assistant(self):
        """Le vrai installer-j-ed.ps1 lancé par l'assistant ; le journal d'installation est retrouvé."""
        archive = self.tmp / "japon-explorateur-2.0.2.zip"
        with zipfile.ZipFile(archive, "w") as z:
            z.writestr("j/VERSION", "2.0.2\n")
            z.writestr("j/docker-compose.yml", "name: x\n")
            z.writestr("j/.env.example", (ROOT / ".env.example").read_text(encoding="utf-8"))
        Path(f"{archive}.sha256").write_text(hashlib.sha256(archive.read_bytes()).hexdigest() + "\n")
        import socket
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        dest = self.tmp / "J-ed" / "jed-2-2.0.2"
        code = (f"$a = New-ArgumentsInstallationJed -Script '{ROOT / 'installer-j-ed.ps1'}' -Archive '{archive}' "
                f"-Destination '{dest}' -Nom 'jed-2' -Port {port} -DossierSauvegardes '{self.tmp / 's'}' "
                "-Autres @('-DelaiStabilite', '0'); "
                f"$r = Invoke-ScriptJed -Moteur '{PWSH}' -Arguments $a; "
                "[pscustomobject]@{ Code = $r.Code; Journal = $r.Journal; Fin = (Get-EtatJournalJed $r.Journal) }")
        r = self.ps(code)
        self.assertEqual(r["Code"], 0, r)
        self.assertTrue(Path(r["Journal"]).name.startswith("installation-"))
        self.assertEqual(r["Fin"]["Code"], 0)
        self.assertEqual(self.ps(f"(Get-InstallationJed '{dest}').Nom"), "jed-2")


class Recette202Rc5ModuleTests(AssistantTestCase):
    """2.0.2-rc5 : corrections des remarques de la recette (partie « module », testée avec PowerShell 7)."""

    def test_r10_old_folder_after_an_update_is_flagged(self):
        ancien = self.make_install("japon-explorateur-2.0.1-rc3", "japon-explorateur-essai", port=8001, version="2.0.1")
        nouveau = self.make_install("japon-explorateur-2.0.2-rc2", "japon-explorateur-essai", port=8001, version="2.0.2")
        autre = self.make_install("jed-2-2.0.1", "jed-2", port=8000, version="2.0.1")
        ls = json.dumps([{"Name": "japon-explorateur-essai", "Status": "running(8)",
                          "ConfigFiles": str(nouveau / "docker-compose.yml")}])
        for d in (ancien, autre):
            self.ps(f"Add-InstallationListeJed -Fichier '{self.liste}' -Dossier '{d}'")
        r = {Path(i["Dossier"]).name: i for i in self.ps(f"Find-InstallationsJed -Fichier '{self.liste}'", compose_ls=ls)}
        self.assertTrue(r["japon-explorateur-2.0.1-rc3"]["Ancien"])
        self.assertEqual(r["japon-explorateur-2.0.1-rc3"]["Remplacant"], str(nouveau))
        self.assertIn("ancien dossier", r["japon-explorateur-2.0.1-rc3"]["Etat"])
        self.assertFalse(r["japon-explorateur-2.0.2-rc2"]["Ancien"])
        self.assertEqual(r["japon-explorateur-2.0.2-rc2"]["Etat"], "en marche")
        self.assertFalse(r["jed-2-2.0.1"]["Ancien"], "nom différent : pas un ancien dossier")

    def test_r10_without_running_one_the_most_recent_version_is_current(self):
        ancien = self.make_install("a-2.0.1", "jed-x", version="2.0.1")
        nouveau = self.make_install("a-2.0.2", "jed-x", version="2.0.2")
        for d in (ancien, nouveau):
            self.ps(f"Add-InstallationListeJed -Fichier '{self.liste}' -Dossier '{d}'")
        r = {Path(i["Dossier"]).name: i for i in self.ps(f"Find-InstallationsJed -Fichier '{self.liste}'")}
        self.assertTrue(r["a-2.0.1"]["Ancien"])
        self.assertFalse(r["a-2.0.2"]["Ancien"])
        self.assertEqual(r["a-2.0.2"]["Etat"], "arrêtée")

    def test_r22_state_is_unknown_when_docker_does_not_answer(self):
        d = self.make_install("b", "jed-b")
        self.ps(f"Add-InstallationListeJed -Fichier '{self.liste}' -Dossier '{d}'")
        r = self.ps(f"Find-InstallationsJed -Fichier '{self.liste}'", compose_ls_code=1)
        self.assertEqual(r[0]["Etat"], "? (Docker arrêté)")

    def test_r3_protected_warning_names_each_installation(self):
        principale = self.make_install("p", "japon-explorateur")
        essai = self.make_install("e", "japon-explorateur-essai", port=8001)
        self.assertIn("installation principale", self.ps(f"Get-TexteProtegeeJed (Get-InstallationJed '{principale}')"))
        texte = self.ps(f"Get-TexteProtegeeJed (Get-InstallationJed '{essai}')")
        self.assertIn("installation d'essai", texte)
        self.assertNotIn("principale", texte)

    def test_r8_folder_to_delete_is_named_after_a_failure(self):
        lignes = "@('== 3/7 Préparation', 'Nouvelle version dans : D:\\JaponEssai\\japon-explorateur-2.0.2', 'ARRÊT : …')"
        for code in (3, 4):
            texte = self.ps(f"Get-ConseilDossierMiseAJourJed {code} {lignes}")
            self.assertIn("D:\\JaponEssai\\japon-explorateur-2.0.2", texte)
            self.assertIn("aucune de vos données", texte)
            self.assertIn("ne le supprime pas", texte)
        existe = ("@(\"ARRÊT : le dossier de destination existe déjà : D:\\J\\japon-explorateur-2.0.2. "
                  "Supprimez-le ou choisissez-en un autre (-Destination).\")")
        self.assertIn("D:\\J\\japon-explorateur-2.0.2\n", self.ps(f"Get-ConseilDossierMiseAJourJed 1 {existe}"))
        self.assertEqual(self.ps(f"Get-ConseilDossierMiseAJourJed 5 {lignes}"), "", "code 5 : le dossier sert aux instructions")
        self.assertEqual(self.ps(f"Get-ConseilDossierMiseAJourJed 0 {lignes}"), "")

    def test_r16_r17_messages_around_a_restoration(self):
        self.assertIn("aucun compte à créer", self.ps("(Get-MessageInstallationJed 0 -PourRestauration).Texte"))
        self.assertIn("créer le compte administrateur", self.ps("(Get-MessageInstallationJed 0).Texte"))
        ligne = "'Créez maintenant le compte administrateur : http://localhost:8002/comptes/premier-demarrage/'"
        self.assertIn("restaurée", self.ps(f"Convert-LigneInstallationJed {ligne} -PourRestauration"))
        self.assertIn("Créez maintenant", self.ps(f"Convert-LigneInstallationJed {ligne}"))
        technique = "'Pensez à réintroduire DJANGO_SECRET_KEY et AI_KEYS_ENCRYPTION_KEY d''origine.'"
        texte = self.ps(f"Convert-LigneRestaurationJed {technique}")
        self.assertNotIn("DJANGO_SECRET_KEY", texte)
        self.assertIn("clés d'API", texte)
        self.assertEqual(self.ps("Convert-LigneRestaurationJed 'Base restaurée.'"), "Base restaurée.")

    def test_r17_restoration_shows_the_simple_sentence(self):
        d = self.make_install("r", "jed-r")
        tar = self.tmp / "sauvegarde.tar"
        tar.write_bytes(b"fictif")
        code = (f"$vues = New-Object System.Collections.Generic.List[string]; "
                f"$x = Invoke-RestaurationJed (Get-InstallationJed '{d}') '{tar}' -SurLigne {{ param($l) $vues.Add($l) }}; "
                "[pscustomobject]@{ Ok = $x.Ok; Vues = @($vues) }")
        r = self.ps(code, restore_texte="Pensez à réintroduire DJANGO_SECRET_KEY et AI_KEYS_ENCRYPTION_KEY d'origine.")
        self.assertTrue(r["Ok"], r)
        self.assertFalse(any("DJANGO_SECRET_KEY" in v for v in r["Vues"]), r["Vues"])

    def test_r21_message_after_a_complete_reset(self):
        r = self.ps("Get-MessageReinitialisationJed -Code 0 -Lignes @('Terminé') -Complet -Dossier 'D:\\J\\essai-copie'")
        self.assertEqual(r["Niveau"], "ok")
        self.assertIn("arrêté et vide", r["Texte"])
        self.assertIn("Démarrer", r["Texte"])
        self.assertIn("D:\\J\\essai-copie", r["Texte"])
        self.assertNotIn("redémarre avec une base vide", r["Texte"])
        self.assertIn("redémarre", self.ps("(Get-MessageReinitialisationJed -Code 0 -Lignes @('Terminé')).Texte"))
        self.assertEqual(self.ps("(Get-MessageReinitialisationJed -Code 0 -Lignes @('Annulé : rien')).Niveau"), "attention")
        self.assertEqual(self.ps("(Get-MessageReinitialisationJed -Code 1).Niveau"), "erreur")

    def test_r9_current_step_is_taken_from_the_journal_before_the_question(self):
        journal = self.tmp / "mise-a-jour-test.log"
        script = self.tmp / "question.ps1"
        script.write_text(
            "\ufeff" + f"Write-Output 'Journal de la mise à jour : {journal}'\r\n"
            f"Add-Content -LiteralPath '{journal}' -Value '2026-11-24 10:00:00 ETAPE 6/7 Arrêt et démarrage' -Encoding UTF8\r\n"
            f"Add-Content -LiteralPath '{journal}' -Value '2026-11-24 10:00:01 QUESTION OUI pour continuer' -Encoding UTF8\r\n"
            "$r = [Console]::In.ReadLine()\r\n"
            "Write-Output \"lu : $r\"\r\n", encoding="utf-8")
        code = ("$etapes = New-Object System.Collections.Generic.List[string]; "
                f"$x = Invoke-ScriptJed -Moteur '{PWSH}' -Arguments @('-NoProfile', '-File', '{script}') "
                "-SurQuestion { param($q) $etapes.Add('question'); $true } -SurEtape { param($e) $etapes.Add($e) }; "
                "[pscustomobject]@{ Code = $x.Code; Etapes = @($etapes); Lignes = $x.Lignes }")
        r = self.ps(code)
        self.assertEqual(r["Code"], 0, r)
        self.assertEqual(r["Etapes"][:2], ["6/7 Arrêt et démarrage", "question"])
        self.assertIn("lu : OUI", r["Lignes"])


class Recette202Rc6ModuleTests(AssistantTestCase):
    """2.0.2-rc6 : remarques N1 à N12 (partie « module »)."""

    def test_n5_step_title_with_elapsed_minutes(self):
        self.assertEqual(self.ps("Format-TitreEtapeJed '4/6 Construction de J-ed' 0"), "4/6 Construction de J-ed")
        self.assertEqual(self.ps("Format-TitreEtapeJed '4/6 Construction de J-ed' 7"),
                         "4/6 Construction de J-ed — en cours depuis 7 min")

    def test_n8_shortcuts_still_written_outside_windows(self):
        d = self.make_install("raccourcis", "jed-r")
        bureau = self.tmp / "Bureau"
        faits = self.ps(f"New-RaccourcisJed (Get-InstallationJed '{d}') '{d}' -Dossiers @('{bureau}')")
        self.assertEqual([Path(x).name for x in faits], ["J-ed - jed-r.url"])
        self.assertIn("URL=http://localhost:", (bureau / "J-ed - jed-r.url").read_text(encoding="ascii"))


class Version202FinaleModuleTests(AssistantTestCase):
    """2.0.2 définitive : remarques N13 à N15 de la recette de la rc6."""

    def test_n13_proxy_already_in_env(self):
        d = self.make_install("p", "jed-p")
        env = d / ".env"
        env.write_text(env.read_text(encoding="utf-8") + "HTTP_PROXY=http://proxy.exemple.fr:8080\n"
                       "HTTPS_PROXY=http://proxy.exemple.fr:8080\n", encoding="utf-8")
        self.assertTrue(self.ps(f"Test-ProxyEnvJed -Fichier '{env}' -Proxy 'http://proxy.exemple.fr:8080'"))
        self.assertFalse(self.ps(f"Test-ProxyEnvJed -Fichier '{env}' -Proxy 'http://autre.exemple.fr:3128'"))
        self.assertFalse(self.ps(f"Test-ProxyEnvJed -Fichier '{d / 'absent.env'}' -Proxy 'http://proxy.exemple.fr:8080'"))

    def test_n14_new_folder_read_from_the_update_output(self):
        lignes = "@('== 3/7 Décompression', 'Nouvelle version dans : D:\\JaponEssai\\japon-explorateur-2.0.2-rc6')"
        self.assertEqual(self.ps(f"Get-DossierNouvelleVersionJed {lignes}"), "D:\\JaponEssai\\japon-explorateur-2.0.2-rc6")
        self.assertEqual(self.ps("Get-DossierNouvelleVersionJed @('rien')"), "")

    def test_n15_folder_named_after_a_failed_installation(self):
        lignes = ("@('ARRÊT : construction impossible.', 'Le dossier D:\\JaponEssai\\jed-echec-2.0.2 a été créé ; il peut être "
                  "supprimé avant de recommencer. Aucune autre installation n''a été touchée.')")
        texte = self.ps(f"Get-ConseilDossierInstallationJed 3 {lignes}")
        self.assertIn("D:\\JaponEssai\\jed-echec-2.0.2", texte)
        self.assertIn("aucune de vos données", texte)
        self.assertEqual(self.ps(f"Get-ConseilDossierInstallationJed 0 {lignes}"), "")


#: 2.0.4 (lot 1) : clés de chiffrement fictives (format Fernet) de deux installations du même ordinateur
CLE_ORIGINE = "8mk6KDqvYsDNh4au_5tJQ0pyDuAIt0RlDn5At8DqP7E="
CLE_CIBLE = "-A_uCc994wA-JU4RUohg6XHHRD0M6pU7fDKaNhdeKWk="
CLE_TIERCE = "0cVdN3wJ3LPWRYZaWXkkGKs3MQs8Z1Ev3YyqHw2pTqU="


class ClesRestaurationTests(AssistantTestCase):
    """2.0.4 (lot 1) : après la restauration d'une sauvegarde venue d'une autre installation de l'ordinateur, la clé
    de chiffrement d'origine est reprise (si l'utilisateur le veut) : les clés d'API n'ont pas à être ressaisies."""

    def installation(self, dossier, nom, cle, port=8000):
        d = self.make_install(dossier, nom, port=port)
        with open(d / ".env", "a", encoding="utf-8", newline="") as f:
            f.write(f"AI_KEYS_ENCRYPTION_KEY={cle}\nDJANGO_SECRET_KEY=secret-fictif-{nom}\n")
        return d

    def restaurer(self, cible, autres, reprise, **fake):
        tar = self.tmp / "sauvegarde-20261202-100000-full.tar"
        tar.write_bytes(b"fictif")
        liste = ", ".join(f"(Get-InstallationJed '{a}')" for a in [cible] + autres)
        surreprise = "" if reprise is None else f" -SurReprise {{ param($o) $script:demande = $o.Nom; ${reprise} }}"
        code = (f"$script:demande = ''; $x = Invoke-RestaurationJed (Get-InstallationJed '{cible}') '{tar}'"
                f"{surreprise} -Installations @({liste}); $x | Add-Member -NotePropertyName Demande "
                "-NotePropertyValue $script:demande; $x")
        return self.ps(code, actuel=cible, **fake)

    def appels(self):
        return [c.split(" | ", 1)[1] for c in self.log.read_text().splitlines()]

    def test_origin_key_is_taken_over_and_jed_recreated_with_it(self):
        cible = self.installation("cible", "jed-copie", CLE_CIBLE)
        tierce = self.installation("tierce", "jed-tierce", CLE_TIERCE, port=8002)
        origine = self.installation("origine", "jed-essai", CLE_ORIGINE, port=8001)
        r = self.restaurer(cible, [tierce, origine], "true", cles="2 2", cle_bonne=CLE_ORIGINE, cles_total=2)
        self.assertTrue(r["Ok"], r)
        self.assertEqual((r["Demande"], r["CleReprise"]), ("jed-essai", "jed-essai"))
        env = (cible / ".env").read_text(encoding="utf-8")
        self.assertIn(f"AI_KEYS_ENCRYPTION_KEY={CLE_ORIGINE}\n", env)
        self.assertNotIn(CLE_CIBLE, env)
        self.assertIn("COMPOSE_PROJECT_NAME=jed-copie", env, "le reste du .env est gardé")
        self.assertIn("DJANGO_SECRET_KEY=secret-fictif-jed-copie", env, "seule la clé des clés d'API est reprise")
        copie = Path(r["CopieEnv"])
        self.assertIn(CLE_CIBLE, copie.read_text(encoding="utf-8"), "copie de l'ancien .env gardée")
        if os.name == "posix":
            self.assertEqual((cible / ".env").stat().st_mode & 0o777, 0o600)
            self.assertEqual(copie.stat().st_mode & 0o777, 0o600)
        calls = self.appels()
        self.assertIn("compose up -d", calls, "« restart » ne relit pas le .env")
        self.assertNotIn("compose restart", calls)
        self.assertLess(next(i for i, c in enumerate(calls) if "restore_backup" in c),
                        next(i for i, c in enumerate(calls) if "essayer_cle_chiffrement" in c))
        recues = (self.tmp / "cles-recues").read_text().split()
        self.assertEqual(sorted(recues), sorted([CLE_TIERCE, CLE_ORIGINE]), "clé de la cible jamais proposée")
        for cle in (CLE_ORIGINE, CLE_TIERCE, CLE_CIBLE):
            self.assertNotIn(cle, self.log.read_text(), "jamais en argument")
            self.assertNotIn(cle, r["Message"])
        self.assertIn("restent utilisables (rien à ressaisir)", r["Message"])

    def test_refused_take_over_keeps_the_env_and_explains(self):
        cible = self.installation("cible", "jed-copie", CLE_CIBLE)
        origine = self.installation("origine", "jed-essai", CLE_ORIGINE, port=8001)
        avant = (cible / ".env").read_bytes()
        r = self.restaurer(cible, [origine], "false", cles="2 2", cle_bonne=CLE_ORIGINE)
        self.assertTrue(r["Ok"], r)
        self.assertEqual(r["Demande"], "jed-essai")
        self.assertEqual((cible / ".env").read_bytes(), avant)
        self.assertIn("compose restart", self.appels())
        self.assertIn("seront marquées « à ressaisir » au redémarrage", r["Message"])
        self.assertIn("chaque utilisateur concerné sera prévenu", r["Message"])
        self.assertIn("« Arrêter » et « Démarrer »", r["Message"])

    def test_no_question_when_no_installation_can_read_the_keys(self):
        cible = self.installation("cible", "jed-copie", CLE_CIBLE)
        tierce = self.installation("tierce", "jed-tierce", CLE_TIERCE, port=8002)
        r = self.restaurer(cible, [tierce], "true", cles="1 1", cle_bonne=CLE_ORIGINE, cles_total=1)
        self.assertTrue(r["Ok"], r)
        self.assertEqual((r["Demande"], r["CleReprise"]), ("", ""))
        self.assertIn(f"AI_KEYS_ENCRYPTION_KEY={CLE_CIBLE}", (cible / ".env").read_text(encoding="utf-8"))
        self.assertIn("1 clé(s) sur 1 ne sont pas lisibles ici", r["Message"])

    def test_nothing_is_tried_when_all_keys_are_readable_or_jed_is_older(self):
        cible = self.installation("cible", "jed-copie", CLE_CIBLE)
        origine = self.installation("origine", "jed-essai", CLE_ORIGINE, port=8001)
        r = self.restaurer(cible, [origine], "true", cles="2 0")
        self.assertIn("sont lisibles ici (rien à ressaisir)", r["Message"])
        self.assertFalse(any("essayer_cle_chiffrement" in c for c in self.appels()))
        self.log.unlink()
        r = self.restaurer(cible, [origine], "true")  # J-ed 2.0.3 ou plus ancien : pas de repère JED-CLES
        self.assertTrue(r["Ok"], r)
        self.assertFalse(any("essayer_cle_chiffrement" in c for c in self.appels()))
        self.assertNotIn("Clés d'API", r["Message"])
        self.log.unlink()
        r = self.restaurer(cible, [origine], None, cles="2 2", cle_bonne=CLE_ORIGINE)  # sans -SurReprise
        self.assertFalse(any("essayer_cle_chiffrement" in c for c in self.appels()))
        self.assertEqual(r["CleReprise"], "")

    def test_marker_and_detailed_key_line_are_not_shown_while_restoring(self):
        self.assertIsNone(self.ps("Convert-LigneRestaurationJed 'JED-CLES total=2 illisibles=2'"))
        self.assertIsNone(self.ps("Convert-LigneRestaurationJed \"Clés d'API : 2 clé(s) sur 2 ne sont pas lisibles ici.\""))
        self.assertEqual(self.ps("Convert-LigneRestaurationJed 'Base restaurée.'"), "Base restaurée.")

    def test_env_writer_keeps_everything_else_and_refuses_a_bad_key(self):
        d = self.tmp / "e"
        d.mkdir()
        f = d / ".env"
        f.write_bytes(b"\xef\xbb\xbfCOMPOSE_PROJECT_NAME=x\r\nAI_KEYS_ENCRYPTION_KEY=ancienne\r\nWEB_PORT=8001\r\n")
        self.ps(f"Set-CleChiffrementEnvJed '{f}' '{CLE_ORIGINE}'")
        brut = f.read_bytes()
        self.assertTrue(brut.startswith(b"\xef\xbb\xbf"))
        self.assertEqual(brut[3:].decode(), f"COMPOSE_PROJECT_NAME=x\r\nAI_KEYS_ENCRYPTION_KEY={CLE_ORIGINE}\r\n"
                                            "WEB_PORT=8001\r\n")
        f.write_text("COMPOSE_PROJECT_NAME=x\n", encoding="utf-8")
        self.ps(f"Set-CleChiffrementEnvJed '{f}' '{CLE_ORIGINE}'")
        self.assertTrue(f.read_text(encoding="utf-8").endswith(f"\nAI_KEYS_ENCRYPTION_KEY={CLE_ORIGINE}\n"))
        r = self.ps(f"try {{ Set-CleChiffrementEnvJed '{f}' 'pas-une-cle'; 'accepte' }} catch {{ $_.Exception.Message }}")
        self.assertIn("incorrecte", r)

    def test_window_and_menu_offer_the_take_over(self):
        for nom in ("assistant-j-ed.ps1", "menu-j-ed.ps1"):
            texte = (ROOT / "assistant" / nom).read_text(encoding="utf-8-sig")
            self.assertIn("-SurReprise $surReprise", texte, nom)
            self.assertIn("Reprendre", texte, nom)
            self.assertNotIn("il faudra les saisir à nouveau", texte, nom)


class ReseauTests(AssistantTestCase):
    """2.0.4 (lot 2) : mode « réseau local » (ouvrir, revenir, état), avec le faux docker. Adresses fictives."""

    PORT = 18443

    def setUp(self):
        super().setUp()
        self.d = self.make_install("jed", "jed-essai", port=8001)
        with open(self.d / ".env", "a", encoding="utf-8", newline="") as f:
            f.write("COMPOSE_PROFILES=argos\nHTTP_PROXY=http://proxy.exemple.fr:3128\n")
        self.bureau = self.tmp / "Bureau"
        self.bureau.mkdir()

    def env(self):
        return (self.d / ".env").read_text(encoding="utf-8")

    def ouvrir(self, ips="192.168.1.20", **fake):
        return self.ps(f"$x = Open-ModeReseauJed (Get-InstallationJed '{self.d}') 'pc-salon' @('{ips}') {self.PORT} "
                       f"'{self.bureau}'; $x", actuel=self.d, **fake)

    def appels(self):
        return [c.split(" | ", 1)[1] for c in self.log.read_text().splitlines()]

    def test_open_writes_the_env_starts_caddy_and_copies_the_certificate(self):
        r = self.ouvrir()
        self.assertTrue(r["Ok"], r)
        env = self.env()
        self.assertIn("JED_RESEAU=true\n", env)
        self.assertIn(f"JED_RESEAU_PORT={self.PORT}\n", env)
        self.assertIn(f"JED_RESEAU_ADRESSES=https://pc-salon.local:{self.PORT}, https://pc-salon:{self.PORT}, "
                      f"https://192.168.1.20:{self.PORT}, https://localhost:{self.PORT}\n", env)
        self.assertRegex(env, r"(?m)^JED_RESEAU_JETON=[A-Za-z0-9]{32}$")
        self.assertIn("JED_RESEAU_SNI=192.168.1.20\n", env, "certificat présenté quand on tape l'adresse IP")
        self.assertRegex(env, r"(?m)^SETUP_TOKEN=[A-Za-z0-9]{24}$")
        self.assertIn("COMPOSE_PROFILES=argos,reseau\n", env)
        self.assertIn("HTTP_PROXY=http://proxy.exemple.fr:3128\n", env, "le reste du .env est gardé")
        self.assertEqual(r["Adresses"], [f"https://pc-salon.local:{self.PORT}", f"https://pc-salon:{self.PORT}",
                                         f"https://192.168.1.20:{self.PORT}"])
        cert = Path(r["Certificat"])
        self.assertEqual(cert.parent, self.bureau)
        self.assertEqual(cert.name, "J-ed-certificat-reseau-jed-essai.crt")
        self.assertIn("BEGIN CERTIFICATE", cert.read_text())
        self.assertNotIn("JED_RESEAU_JETON=", Path(r["CopieEnv"]).read_text(encoding="utf-8"))
        calls = self.appels()
        self.assertIn("compose up -d", calls)
        self.assertTrue(any("--connect-to localhost:18443:caddy:18443" in c for c in calls))
        jeton = re.search(r"(?m)^JED_RESEAU_JETON=(.+)$", env).group(1)
        self.assertNotIn(jeton, self.log.read_text(), "le jeton ne passe jamais en argument")
        self.assertNotIn(jeton, r["Message"])
        if os.name == "posix":
            self.assertEqual((self.d / ".env").stat().st_mode & 0o777, 0o600)
        etat = self.ps(f"Get-EtatReseauJed (Get-InstallationJed '{self.d}')")
        self.assertEqual((etat["Ouvert"], etat["Port"], etat["Incoherent"]), (True, self.PORT, False))
        self.assertEqual(len(etat["Adresses"]), 3)

    def test_reopening_keeps_the_token_and_updates_the_addresses(self):
        self.ouvrir()
        jeton = re.search(r"(?m)^JED_RESEAU_JETON=(.+)$", self.env()).group(1)
        r = self.ouvrir(ips="192.168.1.42")
        self.assertTrue(r["Ok"], r)
        env = self.env()
        self.assertIn(f"https://192.168.1.42:{self.PORT}", env)
        self.assertIn("JED_RESEAU_SNI=192.168.1.42\n", env)
        self.assertNotIn("192.168.1.20", env)
        self.assertEqual(env.count("JED_RESEAU_ADRESSES="), 1)
        self.assertIn(f"JED_RESEAU_JETON={jeton}\n", env)
        self.assertEqual(env.count("COMPOSE_PROFILES="), 1)
        self.assertIn("COMPOSE_PROFILES=argos,reseau\n", env)

    def test_failed_start_comes_back_to_local_mode(self):
        r = self.ouvrir(relais="ko")
        self.assertFalse(r["Ok"])
        self.assertIn("revenu au mode local", r["Message"])
        env = self.env()
        self.assertNotIn("JED_RESEAU", env)
        self.assertIn("COMPOSE_PROFILES=argos\n", env)

    def test_close_removes_only_the_network_lines(self):
        self.ouvrir()
        with open(self.d / ".env", "a", encoding="utf-8") as f:
            f.write("HTTPS_PROXY=http://proxy.exemple.fr:3128\n")  # changé pendant que le mode était ouvert
        self.log.unlink()
        r = self.ps(f"Close-ModeReseauJed (Get-InstallationJed '{self.d}')", actuel=self.d)
        self.assertTrue(r["Ok"], r)
        env = self.env()
        self.assertNotIn("JED_RESEAU", env)
        self.assertIn("COMPOSE_PROFILES=argos\n", env)
        self.assertIn("HTTPS_PROXY=http://proxy.exemple.fr:3128\n", env, "un réglage changé entre-temps est gardé")
        self.assertRegex(env, r"(?m)^SETUP_TOKEN=", "le jeton de première configuration reste")
        self.assertEqual(self.appels(), ["compose --profile reseau rm -s -f caddy", "compose up -d"])
        self.assertFalse(any("volume" in c for c in self.appels()), "le volume du certificat est gardé")
        etat = self.ps(f"Get-EtatReseauJed (Get-InstallationJed '{self.d}')")
        self.assertEqual((etat["Ouvert"], etat["Incoherent"]), (False, False))

    def test_profile_without_the_setting_is_reported_as_inconsistent(self):
        with open(self.d / ".env", "a", encoding="utf-8") as f:
            f.write("COMPOSE_PROFILES=argos,reseau\n")
        etat = self.ps(f"Get-EtatReseauJed (Get-InstallationJed '{self.d}')")
        self.assertEqual((etat["Ouvert"], etat["Incoherent"]), (False, True))

    def test_computer_addresses_keep_private_networks_only(self):
        r = self.ps("$env:JED_ESSAI_NOM_ORDINATEUR = 'PC-Salon'; "
                    "$env:JED_ESSAI_ADRESSES_IP = '192.168.1.20=Wi-Fi;10.0.0.5=Ethernet;172.20.1.2=eth1;"
                    "172.32.0.1=eth2;8.8.8.8=eth3;169.254.3.4=eth4'; Get-AdressesOrdinateurJed")
        self.assertEqual(r["Nom"], "pc-salon")
        self.assertEqual([i["Adresse"] for i in r["Ips"]], ["192.168.1.20", "10.0.0.5", "172.20.1.2"])
        r = self.ps("$env:JED_ESSAI_NOM_ORDINATEUR = 'PC_salon'; $env:JED_ESSAI_ADRESSES_IP = '192.168.1.20=x'; "
                    "Get-AdressesOrdinateurJed")
        self.assertEqual(r["Nom"], "", "nom inutilisable dans une adresse : adresse IP seulement")

    def test_busy_port_is_refused_before_touching_anything(self):
        import socket

        s = socket.socket()
        s.bind(("0.0.0.0", 0))
        s.listen(1)
        port = s.getsockname()[1]
        try:
            avant = self.env()
            r = self.ps(f"Open-ModeReseauJed (Get-InstallationJed '{self.d}') 'pc' @('192.168.1.20') {port} '{self.bureau}'",
                        actuel=self.d)
        finally:
            s.close()
        self.assertFalse(r["Ok"])
        self.assertIn("déjà utilisé", r["Message"])
        self.assertEqual(self.env(), avant)

    # --- 2.0.4, lot 2b : pare-feu, type de réseau, mode d'emploi, une seule installation ouverte ----------------

    def demarrer(self, d=None, ip="192.168.1.20", carte="Wi-Fi", avant="", fermer="@()", **fake):
        d = d or self.d
        return self.ps(f"{avant} Start-ModeReseauJed -Installation (Get-InstallationJed '{d}') -Nom 'pc-salon' "
                       f"-Ip ([pscustomobject]@{{ Adresse = '{ip}'; Carte = '{carte}' }}) -Port {self.PORT} "
                       f"-DossierCertificat '{self.bureau}' -Fermer {fermer}", actuel=self.d, **fake)

    def test_start_creates_the_firewall_rule_and_the_readme(self):
        r = self.demarrer(avant="$env:JED_ESSAI_PAREFEU = 'absent'; $env:JED_ESSAI_PROFILS_RESEAU = 'Wi-Fi=Private';")
        self.assertTrue(r["Ok"], r)
        self.assertEqual(r["Niveau"], "ok", r["Message"])
        self.assertEqual(r["Avis"], [])
        self.assertIn(f"règle « J-ed – réseau local (port {self.PORT}) » créée (réseaux privés seulement)", r["Message"])
        self.assertIn(f"https://192.168.1.20:{self.PORT}", r["Message"])
        self.assertIn("son propre compte J-ed", r["Message"])
        self.assertIn("« Mes sessions ouvertes »", r["Message"], "rappel de la page des sessions (lot 2 bis)")
        lisez = Path(r["LisezMoi"])
        self.assertEqual(lisez.parent, self.bureau, "à côté du certificat")
        self.assertEqual(lisez.name, "J-ed-reseau-LISEZ-MOI-jed-essai.html")
        self.assertTrue(lisez.read_bytes().startswith(b"\xef\xbb\xbf"))
        html = lisez.read_text(encoding="utf-8-sig")
        for attendu in ("J-ed-certificat-reseau-jed-essai.crt", f"https://pc-salon.local:{self.PORT}",
                        f"https://192.168.1.20:{self.PORT}", "Autorités de certification racines de confiance",
                        "Firefox", "Ubuntu", "Confirmer cette AC pour identifier des sites web", "une personne, un compte",
                        "Empreintes non lues"):
            self.assertIn(attendu, html)
        self.assertNotIn(f"https://localhost:{self.PORT}", html, "localhost ne sert pas sur un autre ordinateur")
        jeton = re.search(r"(?m)^JED_RESEAU_JETON=(.+)$", self.env()).group(1)
        self.assertNotIn(jeton, html)
        self.assertNotIn(jeton, r["Message"])

    def test_linux_also_copies_certificate_and_readme_to_the_jed_folder(self):
        """2.0.4-rc2 (remarque de la recette du 07/12) : le certificat posé sur le Bureau d'Ubuntu ne se copiait pas
        directement vers un autre ordinateur ; une copie va aussi dans ~/J-ed (visible dans Fichiers)."""
        copie = self.tmp / "dossier-J-ed"
        r = self.ps(f"$env:JED_ESSAI_PAREFEU = 'absent'; $env:JED_ESSAI_PROFILS_RESEAU = 'Wi-Fi=Private'; "
                    f"Start-ModeReseauJed -Installation (Get-InstallationJed '{self.d}') -Nom 'pc-salon' "
                    f"-Ip ([pscustomobject]@{{ Adresse = '192.168.1.20'; Carte = 'Wi-Fi' }}) -Port {self.PORT} "
                    f"-DossierCertificat '{self.bureau}' -DossierCopie '{copie}'", actuel=self.d)
        self.assertTrue(r["Ok"], r)
        self.assertEqual(Path(r["Copie"]), copie)
        for nom in ("J-ed-certificat-reseau-jed-essai.crt", "J-ed-reseau-LISEZ-MOI-jed-essai.html"):
            self.assertEqual((copie / nom).read_bytes(), (self.bureau / nom).read_bytes(), nom)
        self.assertIn("Fichiers → Dossier personnel → J-ed", r["Message"])
        # Sans -DossierCopie, quand le dossier du certificat est imposé (tests, Essais Docker), aucune copie.
        self.assertEqual(self.demarrer(avant="$env:JED_ESSAI_PAREFEU = 'absent';")["Copie"], "")

    def test_docker_output_is_summarized_on_screen(self):
        """2.0.4-rc3 (R2, recette du 07/12) : sortie brute de Docker résumée à l'écran (idée de l'utilisateur)."""
        sortie = ["Image caddy:2.11-alpine Pulling", "4f4fb700ef54 Pulling fs layer 0B", "c4d6974dbf71 Downloading 7.501kB",
                  "5000c332a1cc Extracting 1B", "4f4fb700ef54 Already exists 0B", "4f4fb700ef54 Pull complete 0B",
                  "Image caddy:2.11-alpine Pulled", "Container jed-essai-ollama-1 Running",
                  "Volume jed-essai_caddy-data Creating", "Volume jed-essai_caddy-data Creating",
                  "Container jed-essai-web-1 Recreated", "Container jed-essai-caddy-1 Started",
                  "Error response from daemon: fictive", "Relais HTTPS vérifié."]
        liste = ", ".join("'" + l + "'" for l in sortie)
        r = self.ps("$vu = @{}; $vis = New-Object System.Collections.Generic.List[string]; "
                    f"foreach ($l in @({liste})) {{ $v = Get-LigneVisibleDockerJed $l $vu; if ($null -ne $v) {{ $vis.Add($v) }} }}; "
                    "@($vis)")
        self.assertEqual(r, ["Téléchargement de l'image du relais HTTPS (Caddy), une seule fois (détail dans le journal)…",
                             "Image téléchargée : caddy:2.11-alpine",
                             "Redémarrage des conteneurs de J-ed avec le relais (détail dans le journal)…",
                             "Error response from daemon: fictive", "Relais HTTPS vérifié."])

    def test_start_writes_the_whole_output_to_a_log(self):
        r = self.demarrer(avant="$env:JED_ESSAI_PAREFEU = 'absent'; $env:JED_ESSAI_PROFILS_RESEAU = 'Wi-Fi=Private';")
        self.assertTrue(r["Ok"], r)
        journal = Path(r["Journal"])
        self.assertEqual(journal.parent, Path(self.d))
        self.assertRegex(journal.name, r"^reseau-local-\d{8}-\d{6}\.log$")
        texte = journal.read_text(encoding="utf-8-sig")
        self.assertIn("Montrer J-ed sur le réseau local : « jed-essai »", texte)
        self.assertIn(f"Détail complet de l'opération (sortie de Docker) : {journal}", r["Message"])
        jeton = re.search(r"(?m)^JED_RESEAU_JETON=(.+)$", self.env()).group(1)
        self.assertNotIn(jeton, texte)

    def test_readme_gives_the_certificate_fingerprints(self):
        from cryptography import x509
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import ec
        import datetime

        cle = ec.generate_private_key(ec.SECP256R1())
        nom = x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, "Autorite locale fictive")])
        debut = datetime.datetime(2026, 12, 1, tzinfo=datetime.timezone.utc)
        cert = (x509.CertificateBuilder().subject_name(nom).issuer_name(nom).public_key(cle.public_key())
                .serial_number(42).not_valid_before(debut).not_valid_after(debut + datetime.timedelta(days=3650))
                .sign(cle, hashes.SHA256()))
        f = self.bureau / "J-ed-certificat-reseau-jed-essai.crt"
        f.write_bytes(cert.public_bytes(serialization.Encoding.PEM))
        e = self.ps(f"Get-EmpreintesCertificatJed '{f}'")
        self.assertEqual(e["Sha1"], cert.fingerprint(hashes.SHA1()).hex().upper())
        self.assertEqual(e["Sha256"], ":".join(f"{o:02X}" for o in cert.fingerprint(hashes.SHA256())))
        lisez = self.ps(f"New-LisezMoiReseauJed -Certificat '{f}' -Adresses @('https://pc-salon.local:8443') "
                        "-NomInstallation 'jed-essai'")
        html = Path(lisez).read_text(encoding="utf-8-sig")
        self.assertIn(e["Sha1"], html)
        self.assertIn(e["Sha256"], html)
        self.assertIn("Valable jusqu'au 28/11/2036", html)
        self.assertIsNone(self.ps(f"Get-EmpreintesCertificatJed '{self.tmp / 'absent.crt'}'"))

    def test_firewall_rule_is_created_only_if_missing(self):
        r = self.demarrer(avant="$env:JED_ESSAI_PAREFEU = 'present';")
        self.assertEqual(r["Niveau"], "ok")
        self.assertIn("existe déjà", r["Message"])
        self.assertNotIn("créée", r["Message"])

    def test_refused_firewall_leaves_the_mode_open_with_a_warning(self):
        r = self.demarrer(avant="$env:JED_ESSAI_PAREFEU = 'refus';")
        self.assertTrue(r["Ok"], r)
        self.assertEqual(r["Niveau"], "attention")
        self.assertIn("Windows n'a pas donné son accord", r["Message"])
        self.assertEqual(r["Message"].count("pare-feu"), 1, "un seul message pour le pare-feu")
        self.assertIn("JED_RESEAU=true\n", self.env())

    def test_public_network_is_explained_not_changed(self):
        r = self.demarrer(avant="$env:JED_ESSAI_PAREFEU = 'present'; $env:JED_ESSAI_PROFILS_RESEAU = 'Wi-Fi=Public;Ethernet=Private';")
        self.assertEqual(r["Niveau"], "attention")
        self.assertEqual(len(r["Avis"]), 1, r["Avis"])
        self.assertIn("« Wi-Fi » est de type « public »", r["Avis"][0])
        self.assertIn("ne change pas ce réglage lui-même", r["Avis"][0])
        avis = self.ps("$env:JED_ESSAI_PAREFEU = 'absent'; $env:JED_ESSAI_PROFILS_RESEAU = 'Bureau=DomainAuthenticated'; "
                       "Get-AvisReseauJed -Cartes @('Bureau', 'Bureau', '')")
        self.assertEqual(len(avis), 2, avis)
        self.assertIn("service informatique", avis[0])
        self.assertIn("règle « J-ed – réseau local (port 8443) » manque", avis[1])
        self.assertEqual(self.ps("@(Get-AvisReseauJed -Cartes @('eth0')).Count"), 0, "sous Linux : rien à signaler")

    def test_firewall_is_not_handled_on_linux(self):
        r = self.ps("Set-PareFeuReseauJed 8443")
        self.assertTrue(r["Ok"])
        self.assertFalse(r["Creee"])
        self.assertIn("sudo ufw allow 8443/tcp", r["Message"])
        self.assertEqual(self.ps("(Get-PareFeuReseauJed 8443).Gere"), False)

    def test_only_one_installation_open_at_a_time(self):
        autre = self.make_install("jed2", "jed-deux", port=8002)
        self.ouvrir()
        liste = f"@((Get-InstallationJed '{self.d}'), (Get-InstallationJed '{autre}'))"
        ouvertes = self.ps(f"@(Find-ReseauOuvertJed {liste} (Get-InstallationJed '{autre}') | ForEach-Object {{ $_.Nom }})")
        self.assertEqual(ouvertes, "jed-essai")
        self.assertEqual(self.ps(f"@(Find-ReseauOuvertJed {liste} (Get-InstallationJed '{self.d}')).Count"), 0,
                         "l'installation elle-même ne compte pas")
        self.log.unlink()
        r = self.demarrer(d=autre, avant="$env:JED_ESSAI_PAREFEU = 'present';",
                          fermer=f"@(Find-ReseauOuvertJed {liste} (Get-InstallationJed '{autre}'))")
        self.assertTrue(r["Ok"], r)
        self.assertNotIn("JED_RESEAU", self.env(), "la première est revenue au mode local")
        self.assertIn("JED_RESEAU=true\n", (autre / ".env").read_text(encoding="utf-8"))
        lignes = self.log.read_text().splitlines()
        rm = [i for i, l in enumerate(lignes) if l.startswith(f"{self.d} | compose --profile reseau rm")]
        up = [i for i, l in enumerate(lignes) if l.startswith(f"{autre} | compose up -d")]
        self.assertTrue(rm and up and rm[0] < up[0], lignes)
        ancien = self.ps(f"$a = Get-InstallationJed '{self.d}'; $a.Ancien = $true; "
                         f"@(Find-ReseauOuvertJed @($a) (Get-InstallationJed '{autre}')).Count")
        self.assertEqual(ancien, 0)

    def test_changed_ip_is_detected(self):
        self.ouvrir()
        i = f"Get-AdresseIpChangeeJed (Get-InstallationJed '{self.d}')"
        self.assertEqual(self.ps(f"$env:JED_ESSAI_ADRESSES_IP = '192.168.1.42=Wi-Fi'; {i}"), "192.168.1.20")
        self.assertEqual(self.ps(f"$env:JED_ESSAI_ADRESSES_IP = '192.168.1.20=Wi-Fi;10.0.0.5=eth0'; {i}"), "")
        self.ps(f"Close-ModeReseauJed (Get-InstallationJed '{self.d}')", actuel=self.d)
        self.assertEqual(self.ps(f"$env:JED_ESSAI_ADRESSES_IP = '192.168.1.42=Wi-Fi'; {i}"), "", "mode local : rien à dire")

    def test_failed_other_close_stops_before_anything_else(self):
        autre = self.make_install("jed2", "jed-deux", port=8002)
        self.ouvrir()
        avant = (autre / ".env").read_text(encoding="utf-8")
        r = self.demarrer(d=autre, fermer=f"@((Get-InstallationJed '{self.d}'))", up_ancienne=1)
        self.assertFalse(r["Ok"])
        self.assertIn("« jed-essai » n'a pas pu revenir au mode local", r["Message"])
        self.assertEqual((autre / ".env").read_text(encoding="utf-8"), avant, "rien d'autre n'a été changé")

    def test_env_writer_keeps_format(self):
        f = self.tmp / "e.env"
        f.write_bytes(b"\xef\xbb\xbfA=1\r\nJED_RESEAU=true\r\nB=2\r\nA=3\r\n")
        self.ps(f"Set-LignesEnvJed '{f}' ([ordered]@{{ A = 'x'; C = 'neuf' }}) -Retirer @('JED_RESEAU') -Commentaire 'essai'")
        brut = f.read_bytes()
        self.assertTrue(brut.startswith(b"\xef\xbb\xbf"))
        self.assertEqual(brut[3:].decode(), "A=x\r\nB=2\r\n\r\n# essai\r\nC=neuf\r\n")
