"""2.0.5, lot 3 : IA locale ajoutée ou retirée (R16), dossier en service (R19), dossiers mélangés (R20), modèles
d'IA locale proposés au ménage (D6, ligne non cochée), retour au mode local journalisé (R28), démarrage de Docker
avec l'ordinateur et « Docker démarre… » (D5), « 0 : retour » (R22).

Faux « docker » : tests/fixtures/mise_a_jour/docker. Données fictives uniquement.
"""
import json
import os
import subprocess
import time
from pathlib import Path

from django.conf import settings

from tests import test_linux_203 as l203
from tests.test_assistant_logique import AssistantTestCase
from tests.test_menage_205 import MenageTestCase

ROOT = Path(settings.BASE_DIR)
MODULE = ROOT / "assistant" / "AssistantJed.psm1"
DF_MODELES = ("Local Volumes space usage:\\n\\nVOLUME NAME   LINKS   SIZE\\njed_db-data   1   45.2MB\\n"
              "jed_ollama-models   0   2.5GB\\n\\nBuild cache usage: 0B")


def labels(nom, *dossiers):
    return "\\n".join(f"com.docker.compose.project={nom},com.docker.compose.project.working_dir={d}" for d in dossiers)


class IaLocaleTestCase(AssistantTestCase):
    def setUp(self):
        super().setUp()
        self.service = self.make_install("jed-2.0.5", "jed", version="2.0.5")
        self.ancien = self.make_install("jed-2.0.4", "jed", version="2.0.4")
        for d in (self.service, self.ancien):
            env = d / ".env"
            env.write_text("# Réglages fictifs\n" + env.read_text(encoding="utf-8") + "COMPOSE_PROFILES=argos\nTZ=Europe/Paris\n",
                           encoding="utf-8")
        self.autre = self.tmp / "autre-dossier"   # FAKE_ACTUEL : ni l'un ni l'autre (« up -d » réussit)
        self.make_install("autre-dossier", "autre")

    def ia(self, dossier, activer, **fake):
        fake.setdefault("ps_labels", labels("jed", self.service, self.service))
        code = (f"$r = Set-IaLocaleJed (Get-InstallationJed '{dossier}') ${'true' if activer else 'false'}; "
                "$r | Add-Member -NotePropertyName Fichiers -NotePropertyValue "
                f"@(Get-ChildItem -LiteralPath '{self.service}' -Force | ForEach-Object {{ $_.Name }}) -PassThru")
        return self.ps(code, actuel=self.autre, **fake)

    def appels(self):
        return [c for c in self.log.read_text().splitlines()] if self.log.exists() else []

    def profils(self, d):
        return [l for l in (d / ".env").read_text(encoding="utf-8").splitlines() if l.startswith("COMPOSE_PROFILES=")]


class AjouterRetirerTests(IaLocaleTestCase):
    def test_add_changes_only_the_profiles_line_of_the_folder_in_service(self):
        """R19 : l'installation choisie est l'ancien dossier ; c'est le dossier que Docker désigne qui est modifié."""
        avant_ancien = (self.ancien / ".env").read_bytes()
        avant = (self.service / ".env").read_text(encoding="utf-8").splitlines()
        r = self.ia(self.ancien, True)
        self.assertTrue(r["Ok"], r)
        self.assertEqual(r["Dossier"], str(self.service))
        self.assertEqual(self.profils(self.service), ["COMPOSE_PROFILES=argos,ollama"])
        apres = (self.service / ".env").read_text(encoding="utf-8").splitlines()
        self.assertEqual([l for l in avant if not l.startswith("COMPOSE_PROFILES=")],
                         [l for l in apres if not l.startswith("COMPOSE_PROFILES=")], "le reste du .env est intact")
        self.assertEqual((self.ancien / ".env").read_bytes(), avant_ancien, "l'ancien dossier n'est pas touché")
        self.assertTrue(Path(r["CopieEnv"]).exists())
        self.assertIn(".env.avant-ia-locale-", r["CopieEnv"])
        self.assertTrue(any(f.startswith("ia-locale-") and f.endswith(".log") for f in r["Fichiers"]))
        self.assertIn(f"{self.service} | compose up -d", self.appels())
        self.assertFalse([c for c in self.appels() if c.startswith(str(self.ancien))])
        self.assertIn("Traduction → Moteurs locaux", r["Message"])
        self.assertIn("Elle est démarrée.", r["Message"])
        journal = Path(r["Journal"]).read_text(encoding="utf-8-sig")
        self.assertIn("COMPOSE_PROFILES : « argos » → « argos,ollama »", journal)

    def test_remove_stops_the_container_keeps_the_models_and_shows_their_size(self):
        env = self.service / ".env"
        env.write_text(env.read_text(encoding="utf-8").replace("COMPOSE_PROFILES=argos", "COMPOSE_PROFILES=argos,ollama"),
                       encoding="utf-8")
        r = self.ia(self.service, False, df=DF_MODELES)
        self.assertTrue(r["Ok"], r)
        self.assertEqual(self.profils(self.service), ["COMPOSE_PROFILES=argos"])
        appels = self.appels()
        self.assertIn(f"{self.service} | compose --profile ollama rm -s -f ollama", appels)
        self.assertIn(f"{self.service} | compose up -d", appels)
        self.assertFalse([c for c in appels if " | volume rm" in c], "les modèles sont gardés (D6)")
        self.assertIn("Ses modèles sont gardés (2,5 Go)", r["Message"])
        self.assertIn("Faire du ménage", r["Message"])
        self.assertEqual(r["Modeles"], 2500000000)

    def test_failure_puts_the_env_file_back_and_restarts_as_before(self):
        avant = (self.service / ".env").read_bytes()
        r = self.ia(self.service, True, up=1)
        self.assertFalse(r["Ok"])
        self.assertEqual((self.service / ".env").read_bytes(), avant, "le .env est remis comme avant")
        self.assertIn("remis comme avant", r["Message"])
        self.assertIn("Détail complet", r["Message"])
        self.assertEqual(self.appels().count(f"{self.service} | compose up -d"), 2)

    def test_stopped_installation_only_changes_the_setting(self):
        r = self.ia(self.service, True, arretee=1)
        self.assertTrue(r["Ok"], r)
        self.assertNotIn(f"{self.service} | compose up -d", self.appels())
        self.assertIn("J-ed est arrêté : elle démarrera avec lui", r["Message"])

    def test_already_there_changes_nothing(self):
        env = self.service / ".env"
        env.write_text(env.read_text(encoding="utf-8").replace("COMPOSE_PROFILES=argos", "COMPOSE_PROFILES=argos,ollama"),
                       encoding="utf-8")
        avant = env.read_bytes()
        r = self.ia(self.service, True)
        self.assertTrue(r["Ok"])
        self.assertIn("déjà", r["Message"])
        self.assertEqual(env.read_bytes(), avant)
        self.assertFalse([c for c in self.appels() if " | compose " in c])

    def test_mixed_folders_or_silent_docker_change_nothing(self):
        avant = (self.service / ".env").read_bytes()
        r = self.ia(self.service, True, ps_labels=labels("jed", self.service, self.ancien))
        self.assertFalse(r["Ok"])
        self.assertIn("dossiers mélangés", r["Message"])
        r = self.ia(self.service, True, ps_code=1)
        self.assertFalse(r["Ok"])
        self.assertIn("Docker ne répond pas", r["Message"])
        self.assertEqual((self.service / ".env").read_bytes(), avant)
        self.assertFalse([c for c in self.appels() if " | compose " in c])

    def test_without_any_container_the_chosen_folder_is_used(self):
        r = self.ia(self.service, True, ps_labels="", arretee=1)
        self.assertTrue(r["Ok"], r)
        self.assertEqual(r["Dossier"], str(self.service))


class DossiersMelangesTests(IaLocaleTestCase):
    def test_one_line_in_service_with_a_warning_the_other_becomes_an_old_folder(self):
        """R20 : deux dossiers « en marche » pour une même installation (conteneur ollama resté de l'ancien)."""
        ls = json.dumps([{"Name": "jed", "Status": "running(6)",
                          "ConfigFiles": f"{self.service}/docker-compose.yml,{self.ancien}/docker-compose.yml"}])
        r = self.ps(f"Find-InstallationsJed -Fichier '{self.liste}'", compose_ls=ls)
        par_dossier = {i["Dossier"]: i for i in r}
        service, ancien = par_dossier[str(self.service)], par_dossier[str(self.ancien)]
        self.assertEqual(service["Etat"], "en marche")
        self.assertEqual(service["Melange"], [str(self.ancien)])
        self.assertTrue(ancien["Ancien"])
        self.assertEqual(ancien["Remplacant"], str(self.service))
        self.assertTrue(ancien["Etat"].startswith("ancien dossier"))
        self.assertEqual([i["Dossier"] for i in r if i["Etat"] == "en marche"], [str(self.service)])

    def test_normal_case_has_no_warning(self):
        ls = json.dumps([{"Name": "jed", "Status": "running(6)", "ConfigFiles": f"{self.service}/docker-compose.yml"}])
        r = self.ps(f"Find-InstallationsJed -Fichier '{self.liste}'", compose_ls=ls)
        self.assertEqual([i["Melange"] for i in r if i["Dossier"] == str(self.service)], [[]])

    def test_repair_removes_unused_optional_containers_and_recreates_from_the_folder_in_service(self):
        r = self.ps(f"Repair-MelangeJed (Get-InstallationJed '{self.service}')", actuel=self.autre,
                    ps_labels=labels("jed", self.service))
        self.assertTrue(r["Ok"], r)
        appels = self.appels()
        self.assertIn(f"{self.service} | compose --profile ollama rm -s -f ollama", appels)
        self.assertIn(f"{self.service} | compose --profile reseau rm -s -f caddy", appels)
        self.assertIn(f"{self.service} | compose up -d --force-recreate", appels)
        self.assertFalse([c for c in appels if "volume rm" in c or "compose down" in c])
        self.assertTrue(Path(r["Journal"]).name.startswith("remise-en-ordre-"))
        self.assertIn("Données intactes", r["Message"])

    def test_repair_keeps_the_local_ai_when_the_folder_in_service_uses_it(self):
        env = self.service / ".env"
        env.write_text(env.read_text(encoding="utf-8").replace("COMPOSE_PROFILES=argos", "COMPOSE_PROFILES=argos,ollama"),
                       encoding="utf-8")
        r = self.ps(f"Repair-MelangeJed (Get-InstallationJed '{self.service}')", actuel=self.autre,
                    ps_labels=labels("jed", self.service, self.ancien))
        self.assertFalse(r["Ok"], "des conteneurs viennent encore de l'ancien dossier : dit, pas caché")
        self.assertIn("encore d'un autre dossier", r["Message"])
        self.assertNotIn(f"{self.service} | compose --profile ollama rm -s -f ollama", self.appels())


class MenageModelesTests(MenageTestCase):
    def setUp(self):
        super().setUp()
        self.env_service = self.service / ".env"

    def test_models_of_an_installation_without_local_ai_are_proposed_unchecked(self):
        r = self.trouver(images_ls="", ps_images="", df=DF_MODELES)
        (c,) = [c for c in r["Candidats"] if c["Type"] == "modeles"]
        self.assertFalse(c["Coche"])
        self.assertEqual(c["Cible"], "jed_ollama-models")
        self.assertEqual(c["Taille"], 2500000000)
        self.assertIn("pour de bon", c["Avertissement"])

    def test_models_still_used_are_never_proposed(self):
        self.env_service.write_text(self.env_service.read_text(encoding="utf-8") + "COMPOSE_PROFILES=argos,ollama\n",
                                    encoding="utf-8")
        r = self.trouver(images_ls="", ps_images="", df=DF_MODELES)
        self.assertEqual([c for c in r["Candidats"] if c["Type"] == "modeles"], [])

    def faire(self, **fake):
        code = (self.prelude() + f"$t = Find-MenageJed {self.liste_installations(self.service)}; "
                "foreach ($c in $t.Candidats) { $c.Coche = ($c.Type -eq 'modeles') }; "
                f"Invoke-MenageJed $t.Candidats '{self.tmp}'")
        fake.setdefault("ps_labels", labels("jed", self.service))
        return self.ps(code, actuel=self.service, images_ls="", ps_images="", df=DF_MODELES, **fake)

    def test_checked_models_are_removed_and_said_so(self):
        r = self.faire()
        self.assertTrue(r["Ok"], r)
        self.assertIn("volume rm jed_ollama-models", self.appels())
        self.assertTrue(any("effacés" in l for l in r["Lignes"]))
        self.assertIn("seuls les modèles d'IA locale cochés ont été effacés", r["Lignes"][-1])
        self.assertFalse([a for a in self.appels() if a.startswith("volume rm") and "ollama-models" not in a])

    def test_models_used_by_a_container_are_kept(self):
        r = self.faire(ps_volume="0123456789ab")
        self.assertFalse(r["Ok"])
        self.assertNotIn("volume rm jed_ollama-models", self.appels())
        self.assertTrue(any("un conteneur se sert encore" in l for l in r["Lignes"]))

    def test_the_only_volume_removal_of_the_module_is_the_models_one(self):
        module = MODULE.read_text(encoding="utf-8-sig")
        # 2.0.5 (lot 4, D7) : le second, celui de « Tout effacer », est vérifié dans test_desinstaller_205.
        self.assertEqual(module.count("'volume', 'rm'"), 2)
        bloc = module[module.index("function Remove-ModelesIaJed"):module.index("function Get-CommandeRemiseEnOrdreJed")]
        self.assertIn("'volume', 'rm', $volume", bloc)
        self.assertIn("$volume = Get-NomVolumeModelesJed $Nom", bloc)
        self.assertNotIn("'-f'", bloc)
        self.assertNotIn("--force", bloc)


class RetourModeLocalTests(AssistantTestCase):
    def test_return_to_local_mode_writes_the_same_journal_as_opening(self):
        """R28 : même résumé et même journal (reseau-local-<date>.log) que l'ouverture."""
        d = self.make_install("jed-2.0.5", "jed", version="2.0.5")
        env = d / ".env"
        env.write_text(env.read_text(encoding="utf-8") + "COMPOSE_PROFILES=argos,reseau\nJED_RESEAU=true\n", encoding="utf-8")
        r = self.ps(f"$v = New-Object System.Collections.Generic.List[string]; "
                    f"$c = Stop-ModeReseauJed (Get-InstallationJed '{d}') -SurLigne {{ param($l) $v.Add($l) }}; "
                    "$c | Add-Member -NotePropertyName Vu -NotePropertyValue @($v) -PassThru")
        self.assertTrue(r["Ok"], r)
        journal = Path(r["Journal"])
        self.assertTrue(journal.name.startswith("reseau-local-"))
        texte = journal.read_text(encoding="utf-8-sig")
        self.assertIn("Revenir au mode local", texte)
        self.assertIn("revenu au mode local", texte)
        self.assertIn("Détail complet de l'opération", r["Message"])
        self.assertNotIn("reseau", [p for l in env.read_text().splitlines() if l.startswith("COMPOSE_PROFILES=")
                                    for p in l.split("=", 1)[1].split(",")])

    def test_window_and_menu_use_the_journaled_return(self):
        for f in ("assistant-j-ed.ps1", "menu-j-ed.ps1"):
            code = (ROOT / "assistant" / f).read_text(encoding="utf-8-sig")
            self.assertIn("Stop-ModeReseauJed", code)
            self.assertNotIn("Close-ModeReseauJed", code)


class DemarrageDockerTests(AssistantTestCase):
    def reglage(self, nom, contenu):
        d = self.tmp / "Docker"
        d.mkdir(exist_ok=True)
        (d / nom).write_text(contenu, encoding="utf-8")
        return d

    def test_docker_desktop_setting_is_read_not_changed(self):
        d = self.reglage("settings-store.json", '{"AutoStart": true, "Autre": 1}')
        avant = (d / "settings-store.json").read_bytes()
        self.assertIs(self.ps(f"Get-DemarrageDockerDesktopJed '{d}'"), True)
        self.assertEqual((d / "settings-store.json").read_bytes(), avant)
        (d / "settings-store.json").unlink()
        self.reglage("settings.json", '{"autoStart": false}')
        self.assertIs(self.ps(f"Get-DemarrageDockerDesktopJed '{d}'"), False)
        self.reglage("settings.json", "pas du json")
        self.assertIsNone(self.ps(f"Get-DemarrageDockerDesktopJed '{d}'"))
        self.assertIsNone(self.ps(f"Get-DemarrageDockerDesktopJed '{self.tmp / 'absent'}'"))

    def niveaux(self, **faits):
        base = {"Windows": True, "Bits64": True, "Build": 22631, "MemoireGo": 16, "Virtualisation": True,
                "Wsl": True, "DockerInstalle": True, "DockerDemarre": True, "DisqueLibreGo": 120,
                "DockerEnDemarrage": False, "DockerAuDemarrage": None}
        base.update(faits)
        lit = lambda v: ("$null" if v is None else "$true" if v is True else "$false" if v is False
                         else f"'{v}'" if isinstance(v, str) else str(v))
        lignes = "; ".join(f"{k} = {lit(v)}" for k, v in base.items())
        return {c["Cle"]: (c["Niveau"], c["Detail"]) for c in
                self.ps(f"Test-PrerequisJed -Faits ([pscustomobject]@{{ {lignes} }})")}

    def test_windows_prerequisites_say_whether_docker_starts_with_the_session(self):
        self.assertEqual(self.niveaux(DockerAuDemarrage=True)["demarrage"][0], "ok")
        n, texte = self.niveaux(DockerAuDemarrage=False)["demarrage"]
        self.assertEqual(n, "attention")
        self.assertIn("Start Docker Desktop when you sign in to your computer", texte)
        n, texte = self.niveaux(DockerAuDemarrage=None)["demarrage"]
        self.assertEqual(n, "attention")
        self.assertIn("Inconnu", texte)

    def test_docker_starting_is_a_warning_not_an_error(self):
        n, texte = self.niveaux(DockerDemarre=False, DockerEnDemarrage=True)["docker"]
        self.assertEqual(n, "attention")
        self.assertIn("Docker Desktop démarre…", texte)
        self.assertEqual(self.niveaux(DockerDemarre=False)["docker"][0], "erreur")

    def test_linux_prerequisites(self):
        n = self.niveaux(Windows=False, Linux=True, Avx=True, DockerDroits=True, Root=False, PowerShell="7.6.0",
                         DockerAuDemarrage=False)
        self.assertEqual(n["demarrage"][0], "attention")
        n = self.niveaux(Windows=False, Linux=True, Avx=True, DockerDroits=True, Root=False, PowerShell="7.6.0",
                         DockerDemarre=False, DockerEnDemarrage=True)
        self.assertEqual(n["docker"][0], "attention")
        self.assertIn("Docker démarre…", n["docker"][1])

    def systemctl(self, actif):
        b = self.tmp / "bin-systemctl"
        b.mkdir(exist_ok=True)
        (b / "systemctl").write_text(f'#!/bin/sh\n[ "$1" = is-active ] && echo {actif}\n[ "$1" = is-enabled ] && echo enabled\nexit 0\n')
        (b / "systemctl").chmod(0o755)
        return f"$env:PATH = '{b}' + [IO.Path]::PathSeparator + $env:PATH; "

    def test_assistant_waits_while_docker_is_starting(self):
        debut = time.monotonic()
        r = self.ps(self.systemctl("activating") + "$e = New-Object System.Collections.Generic.List[string]; "
                    "$x = Wait-DockerJed -Secondes 60 -SurEtape { param($t) $e.Add($t) }; @($x, $e.Count, @($e)[0])",
                    docker_info_apres=2)
        self.assertEqual(r[0], "pret")
        self.assertGreaterEqual(r[1], 2)
        self.assertIn("Docker démarre…", r[2])
        self.assertLess(time.monotonic() - debut, 60)

    def test_stopped_docker_is_not_waited_for(self):
        debut = time.monotonic()
        r = self.ps(self.systemctl("inactive") + "Wait-DockerJed -Secondes 60", docker_info=1)
        self.assertEqual(r, "arrete")
        self.assertLess(time.monotonic() - debut, 30)
        self.assertIs(self.ps(self.systemctl("inactive") + "Get-DemarrageDockerLinuxJed"), True)


class FenetreTests(AssistantTestCase):
    def test_window_button_confirmation_and_operation(self):
        fenetre = (ROOT / "assistant" / "assistant-j-ed.ps1").read_text(encoding="utf-8-sig")
        self.assertIn("'IA locale : ajouter ou retirer'", fenetre)
        bloc = fenetre[fenetre.index("function Show-IaLocaleJed"):fenetre.index("function Show-MenageJed")]
        for attendu in ("Get-ChoixJed", "Get-DossierServiceJed", "Confirm-ChoixJed", "Start-OperationJed", "Set-IaLocaleJed"):
            self.assertIn(attendu, bloc)
        self.assertIn("Repair-MelangeJed", fenetre)
        self.assertIn("dossiers mélangés", fenetre)
        self.assertIn("Wait-DockerJed", fenetre)


class MenuIaLocaleTests(l203.LinuxTestCase):
    def setUp(self):
        super().setUp()
        self.service = self.make_install("jed-2.0.5", "jed-essai", version="2.0.5")
        env = self.service / ".env"
        env.write_text(env.read_text(encoding="utf-8") + "COMPOSE_PROFILES=argos\n", encoding="utf-8")
        self.liste_installations(self.service)

    def liste_installations(self, *dossiers):
        liste = self.home / ".local" / "share" / "J-ed" / "installations.txt"
        liste.parent.mkdir(parents=True, exist_ok=True)
        liste.write_text("".join(f"{d}\n" for d in dossiers), encoding="utf-8")

    def lancer(self, entrees, **extra):
        ls = extra.pop("compose_ls", None) or json.dumps(
            [{"Name": "jed-essai", "Status": "running(8)", "ConfigFiles": str(self.service / "docker-compose.yml")}])
        env = self.env(FAKE_ACTUEL=str(self.tmp / "aucune"), FAKE_COMPOSE_LS=ls,
                       FAKE_PS_LABELS=labels("jed-essai", self.service), **extra)
        return subprocess.run([l203.PWSH, "-NoProfile", "-File", str(l203.MENU)], capture_output=True, text=True,
                              timeout=300, env=env, input=entrees)

    def test_menu_adds_the_local_ai_after_a_yes(self):
        r = self.lancer("10\n12\no\n\n0\n0\n")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("  12. IA locale : ajouter ou retirer", r.stdout)
        self.assertIn("Ajouter l'IA locale (Ollama) : « jed-essai »", r.stdout)
        self.assertIn("Traduction → Moteurs locaux", r.stdout)
        self.assertIn("COMPOSE_PROFILES=argos,ollama", (self.service / ".env").read_text(encoding="utf-8"))

    def test_menu_does_nothing_without_a_yes(self):
        avant = (self.service / ".env").read_bytes()
        r = self.lancer("10\n12\n\n\n0\n0\n")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("Rien n'a été fait.", r.stdout)
        self.assertEqual((self.service / ".env").read_bytes(), avant)

    def test_menu_shows_mixed_folders_and_offers_to_put_them_in_order(self):
        ancien = self.make_install("jed-2.0.4", "jed-essai", version="2.0.4")
        self.liste_installations(self.service, ancien)
        ls = json.dumps([{"Name": "jed-essai", "Status": "running(8)",
                          "ConfigFiles": f"{self.service}/docker-compose.yml,{ancien}/docker-compose.yml"}])
        # 3 Démarrer → remise en ordre proposée (Entrée : oui) → retour au menu.
        r = self.lancer("3\n\n\n0\n", compose_ls=ls)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn(f"Attention : dossiers mélangés, des conteneurs viennent aussi de {ancien}.", r.stdout)
        accueil = r.stdout.split("Votre choix")[0]
        self.assertEqual(accueil.count(" en marche"), 1, "une seule ligne « en marche »")
        self.assertIn("Remettre en ordre maintenant ?", r.stdout)
        self.assertIn(f"{self.service} | compose up -d --force-recreate", self.calls())


class MenuRetourTests(l203.LinuxTestCase):
    def test_every_path_question_offers_zero_to_go_back(self):
        """R22 : « 0 : retour » à chaque question de chemin du menu, et plus de choix d'archive proposé d'office."""
        menu = l203.MENU.read_text(encoding="utf-8-sig")
        for appel in [l for l in menu.splitlines() if "Read-Chemin '" in l]:
            self.assertIn("0 : retour", appel, appel)
        self.assertNotIn("$defaut = '2'", menu)
        self.assertIn("Votre choix (0 : retour)", menu)

    def test_r23_wording(self):
        for f in ("menu-j-ed.ps1", "assistant-j-ed.ps1"):
            code = (ROOT / "assistant" / f).read_text(encoding="utf-8-sig")
            self.assertIn("sait les lire (même clé de chiffrement)", code)
            self.assertNotIn("Elles viennent de", code)
