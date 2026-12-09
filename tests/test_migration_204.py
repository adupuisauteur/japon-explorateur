"""2.0.4, lot 3a : passer J-ed sur un autre ordinateur (nom et origine des sauvegardes, « Prévenir les utilisateurs »).

Comptes, clés d'API et sauvegardes fictifs.
"""
import hashlib
import io
import json
import shutil
import subprocess
import tarfile
import tempfile
import zipfile
from pathlib import Path
from unittest import mock

from django.conf import settings
from django.core.management import call_command
from django.test import override_settings

from apps.ai import cles
from apps.ai.models import AIProviderCredential
from apps.backups.services import create_backup, nom_sauvegarde
from apps.core.models import AuditLog
from apps.notifications.models import Notification
from apps.translation.models import EngineSetting

from . import test_cles_204 as t1
from .helpers import AppTestCase

ROOT = Path(settings.BASE_DIR)
MODULE = ROOT / "assistant" / "AssistantJed.psm1"
PWSH = shutil.which("pwsh") or ("/opt/pwsh/pwsh" if Path("/opt/pwsh/pwsh").exists() else None)


class NomSauvegardeTests(AppTestCase):
    @override_settings(APP_VERSION="2.0.4", JED_SYSTEME="windows")
    def test_name_has_version_and_system_after_the_date(self):
        self.assertEqual(nom_sauvegarde("20261203-061000", "full"), "sauvegarde-20261203-061000-full-2.0.4-windows.tar")

    @override_settings(APP_VERSION="2.0.4-rc1", JED_SYSTEME="")
    def test_name_without_system_before_the_update(self):
        self.assertEqual(nom_sauvegarde("20261203-061000", "db"), "sauvegarde-20261203-061000-db-2.0.4rc1.tar")

    @override_settings(APP_VERSION="2.0.4", JED_SYSTEME="linux", JED_INSTALLATION="jed-essai")
    def test_manifest_has_the_origin(self):
        with mock.patch("apps.backups.services.shutil.which", return_value=None):  # sauvegarde de secours (JSON)
            job = create_backup("db", user=self.admin)
        self.assertEqual(job.status, "done", job.message)
        self.assertRegex(Path(job.path).name, r"^sauvegarde-\d{8}-\d{6}-db-2\.0\.4-linux\.tar$")
        with tarfile.open(job.path) as tar:
            manifeste = json.load(tar.extractfile("manifest.json"))
        self.assertEqual((manifeste["systeme"], manifeste["installation"]), ("linux", "jed-essai"))

    def test_env_example_documents_the_system_line(self):
        self.assertIn("# JED_SYSTEME=windows", (ROOT / ".env.example").read_text(encoding="utf-8"))


class PrevenirTests(AppTestCase):
    def setUp(self):
        super().setUp()
        self.ia = AIProviderCredential.objects.create(user=self.researcher, provider="openai", status="ok",
                                                      encrypted_key=t1.chiffre(t1.CLE_IA, t1.LOCALE))
        EngineSetting.objects.create(user=self.researcher, engine="deepl", plan="free", status="ok",
                                     encrypted_key=t1.chiffre(t1.CLE_DEEPL, t1.LOCALE))
        EngineSetting.objects.create(user=self.admin, engine="deepl", plan="free", status="ok",
                                     encrypted_key=t1.chiffre(t1.CLE_DEEPL, t1.LOCALE))
        AIProviderCredential.objects.create(user=self.admin, provider="gemini", status="revoked", encrypted_key="")

    def test_accounts_with_keys(self):
        comptes = cles.comptes_avec_cles()
        self.assertEqual(set(comptes), {self.researcher, self.admin})
        self.assertEqual([s for _t, s in comptes[self.admin]], ["DeepL"], "clé effacée non comptée")
        self.researcher.is_active = False
        self.researcher.save()
        self.assertEqual(set(cles.comptes_avec_cles()), {self.admin}, "compte désactivé non compté")

    def test_each_holder_is_warned_once_without_any_key(self):
        self.assertEqual(cles.prevenir_migration("10/12/2026"), 2)
        n = Notification.objects.get(recipient=self.researcher)
        self.assertIn("J-ed va changer d'ordinateur (le 10/12/2026)", n.title)
        self.assertIn("DeepL", n.body)
        self.assertEqual(n.link, "/ia/fournisseurs/")
        self.assertEqual(Notification.objects.get(recipient=self.admin).link, "/traduction/moteurs/")
        for notif in Notification.objects.all():
            for secret in (t1.CLE_IA, t1.CLE_DEEPL):
                self.assertNotIn(secret, notif.title + notif.body)
        self.assertEqual(cles.prevenir_migration(), 0, "pas de doublon tant que la première n'est pas lue")

    def test_backups_page_and_button(self):
        page = self.client.get("/administration/sauvegardes/").content.decode()
        self.assertIn("Prévenir avant un changement d'ordinateur", page)
        self.assertIn("2 comptes ont des clés d'API", page)
        r = self.client.post("/administration/sauvegardes/prevenir/", {"date_prevue": "10/12/2026"}, follow=True)
        self.assertContains(r, "2 compte(s) prévenu(s).")
        self.assertTrue(AuditLog.objects.filter(action="backup.warn_users").exists())

    def test_button_is_for_the_administrator_only(self):
        self.client.force_login(self.researcher)
        r = self.client.post("/administration/sauvegardes/prevenir/")
        self.assertIn(r.status_code, (302, 403))
        self.assertFalse(Notification.objects.exists())

    def test_command_for_the_assistant(self):
        out = io.StringIO()
        call_command("prevenir_migration", "--compter", stdout=out)
        self.assertIn("JED-PREVENUS n=2", out.getvalue())
        self.assertFalse(Notification.objects.exists(), "--compter n'envoie rien")
        out = io.StringIO()
        call_command("prevenir_migration", "--date", "10/12/2026", stdout=out)
        self.assertIn("JED-PREVENUS n=2", out.getvalue())
        self.assertEqual(Notification.objects.count(), 2)


class OrigineSauvegardeTests(AppTestCase):
    """Lecture du manifeste par l'assistant et le menu (PowerShell, sans rien décompresser)."""

    def setUp(self):
        super().setUp()
        # 2.0.4-rc5 (R27) : « Vérifier » avec les tests les lance dans le conteneur de J-ed, sans PowerShell.
        if PWSH is None:
            self.skipTest("PowerShell (pwsh) absent")
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def faire_tar(self, nom, manifeste, gros=3 * 1024 * 1024 + 17):
        dossier = self.tmp / (nom + ".d")
        dossier.mkdir()
        (dossier / "database.dump").write_bytes(b"\0" * gros)  # élément à sauter avant le manifeste
        (dossier / "manifest.json").write_text(json.dumps(manifeste, ensure_ascii=False), encoding="utf-8")
        f = self.tmp / nom
        with tarfile.open(f, "w") as tar:
            for p in (dossier / "database.dump", dossier / "manifest.json"):
                tar.add(p, arcname=p.name)
        return f

    def origine(self, fichier):
        code = (f"Import-Module '{MODULE}' -Force; Get-OrigineSauvegardeJed '{fichier}' | "
                "ConvertTo-Json -Compress")
        r = subprocess.run([PWSH, "-NoProfile", "-NonInteractive", "-Command", code], capture_output=True, text=True,
                           timeout=120)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)

    def test_origin_of_a_2_0_4_backup(self):
        f = self.faire_tar("sauvegarde-20261203-061000-full-2.0.4-windows.tar", {
            "application_version": "2.0.4", "systeme": "windows", "installation": "jed-essai",
            "created_at": "2026-12-03T05:10:00+00:00"})
        o = self.origine(f)
        self.assertTrue(o["Lu"])
        self.assertEqual((o["Version"], o["Systeme"], o["Installation"]), ("2.0.4", "windows", "jed-essai"))
        self.assertIn("Faite par J-ed 2.0.4 sous Windows, le 03/12/2026 à", o["Texte"])
        self.assertIn("installation « jed-essai »", o["Texte"])

    def test_origin_of_an_older_backup(self):
        f = self.faire_tar("sauvegarde-20261114-220000-full.tar", {
            "application_version": "2.0.2", "created_at": "2026-11-14T21:00:00+00:00"}, gros=10)
        o = self.origine(f)
        self.assertEqual((o["Version"], o["Systeme"]), ("2.0.2", ""))
        self.assertIn("Faite par J-ed 2.0.2 (système non indiqué", o["Texte"])

    def test_a_real_backup_made_by_jed(self):
        with mock.patch("apps.backups.services.shutil.which", return_value=None):
            with override_settings(BACKUP_DIR=self.tmp, JED_SYSTEME="linux", JED_INSTALLATION="jed-essai"):
                job = create_backup("full", user=self.admin)
        o = self.origine(job.path)
        self.assertEqual((o["Version"], o["Systeme"], o["Installation"]), (settings.APP_VERSION, "linux", "jed-essai"))

    def test_pax_headers_are_skipped(self):
        """Le tar de Linux (format pax) met devant chaque élément un en-tête qui peut porter le même nom."""
        dossier = self.tmp / "pax.d"
        dossier.mkdir()
        (dossier / "manifest.json").write_text(json.dumps({"application_version": "2.0.4", "systeme": "linux"}),
                                               encoding="utf-8")
        f = self.tmp / "pax.tar"
        # Le tar de GNU (Linux) écrit « PaxHeaders/manifest.json » juste avant « manifest.json ».
        subprocess.run(["tar", "--format=pax", "-cf", str(f), "-C", str(dossier), "manifest.json"], check=True)
        with open(f, "rb") as brut:
            self.assertIn(b"PaxHeaders", brut.read(512), "un en-tête pax précède bien le manifeste")
        o = self.origine(f)
        self.assertEqual((o["Lu"], o["Systeme"]), (True, "linux"))

    def test_not_a_backup(self):
        f = self.tmp / "autre.tar"
        f.write_bytes(b"pas une sauvegarde" * 100)
        o = self.origine(f)
        self.assertFalse(o["Lu"])
        self.assertIn("Origine inconnue", o["Texte"])
        self.assertFalse(self.origine(self.tmp / "absent.tar")["Lu"])


# --- 2.0.4, lot 3b : exporter / importer l'installation (module de l'assistant, faux docker) -----------------

from . import test_assistant_logique as tal  # noqa: E402  (module importé, pas ses classes)

FIXTURE_CLES = ROOT / "tests" / "fixtures" / "migration" / "cles-secretes.jed"
MOT_FIXTURE = "mot-de-passe-fictif-des-tests"
DJANGO_FIXTURE = "django-fictif-pour-les-tests-0123456789abcdefghijklmnopqrstuvwxyz"
CHIFFREMENT_FIXTURE = "hifh3TxoJnRl9jVI7BqIrVRJ7e1DNU-dF_kCws0JKLw="


class ClesChiffreesTests(AppTestCase):
    def test_fixture_decrypts_with_standard_algorithms(self):
        """Format ouvert : PBKDF2-HMAC-SHA256, HMAC-SHA256 (IV + données), AES-256-CBC, relu ici sans PowerShell."""
        import base64
        import hashlib
        import hmac

        from cryptography.hazmat.primitives import padding
        from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

        d = json.loads(FIXTURE_CLES.read_text(encoding="utf-8"))
        self.assertEqual((d["format"], d["kdf"], d["iterations"]), ("jed-cles-1", "pbkdf2-sha256", 200000))
        cles = hashlib.pbkdf2_hmac("sha256", MOT_FIXTURE.encode(), base64.b64decode(d["sel"]), d["iterations"], 64)
        iv, donnees = base64.b64decode(d["iv"]), base64.b64decode(d["donnees"])
        self.assertTrue(hmac.compare_digest(hmac.new(cles[32:], iv + donnees, "sha256").digest(), base64.b64decode(d["mac"])))
        dechiffreur = Cipher(algorithms.AES(cles[:32]), modes.CBC(iv)).decryptor()
        retrait = padding.PKCS7(128).unpadder()
        texte = (retrait.update(dechiffreur.update(donnees) + dechiffreur.finalize()) + retrait.finalize()).decode()
        self.assertIn(f"AI_KEYS_ENCRYPTION_KEY={CHIFFREMENT_FIXTURE}", texte)
        self.assertNotIn(CHIFFREMENT_FIXTURE, FIXTURE_CLES.read_text(encoding="utf-8"))


class ExportImportTests(tal.AssistantTestCase):
    MOT = "mot-de-passe-fictif-export"

    def setUp(self):
        super().setUp()
        self.a = self.make_install("jed-essai-2.0.4", "jed-essai", port=8001, version="2.0.4")
        with open(self.a / ".env", "a", encoding="utf-8") as f:
            f.write(f"DJANGO_SECRET_KEY={DJANGO_FIXTURE}\nAI_KEYS_ENCRYPTION_KEY={CHIFFREMENT_FIXTURE}\nCOMPOSE_PROFILES=argos\n")
        self.dest = self.tmp / "cle-usb"
        self.dest.mkdir()

    def exporter(self, mot="", options="-AvecArgos -Prevenir", **fake):
        return self.ps(f"Export-InstallationJed -Installation (Get-InstallationJed '{self.a}') -Destination '{self.dest}' "
                       f"-MotDePasse '{mot}' {options}", actuel=self.tmp / "aucune", **fake)

    def appels(self):
        return self.log.read_text(encoding="utf-8").splitlines() if self.log.exists() else []

    def test_export_with_password(self):
        avant = (self.a / ".env").read_bytes()
        r = self.exporter(self.MOT)
        self.assertTrue(r["Ok"], r)
        self.assertEqual(r["Prevenus"], 2)
        dossier = Path(r["Dossier"])
        self.assertRegex(dossier.name, r"^J-ed-migration-jed-essai-\d{8}-\d{4}$")
        noms = sorted(p.name for p in dossier.iterdir())
        self.assertEqual(noms, ["LISEZ-MOI.html", "argos-paquets.tar", "cles-secretes.jed", "migration.json",
                                "sauvegarde-20261114-220000-full.tar"])
        self.assertFalse(list(self.dest.glob("*.incomplet")))
        cles = (dossier / "cles-secretes.jed").read_text(encoding="utf-8")
        self.assertNotIn(CHIFFREMENT_FIXTURE, cles)
        self.assertNotIn(DJANGO_FIXTURE, cles)
        m = json.loads((dossier / "migration.json").read_text(encoding="utf-8"))
        self.assertEqual((m["format"], m["installation"], m["version"], m["cles"]["mot_de_passe"], m["paquets"]),
                         ("jed-migration-1", "jed-essai", "2.0.4", True, ["argos"]))
        self.assertEqual(len(m["fichiers"]), 4, "tous les fichiers sauf migration.json")
        for f in m["fichiers"]:
            import hashlib
            self.assertEqual(hashlib.sha256((dossier / f["nom"]).read_bytes()).hexdigest(), f["sha256"])
        self.assertEqual((self.a / ".env").read_bytes(), avant, "rien n'est modifié dans l'installation exportée")
        self.assertFalse((self.a / "migration-tmp").exists(), "dossier temporaire retiré")
        run = [l for l in self.appels() if " run --rm " in l]
        self.assertEqual(len(run), 1, self.appels())
        self.assertIn("compose --profile argos run --rm --no-deps --user root --volume " + str(self.a / "migration-tmp") + ":/migration "
                      "--entrypoint sh argos -c cd /argos && tar -cf /migration/argos-paquets.tar . && chown 1000:1000 "
                      "/migration/argos-paquets.tar", run[0])
        html = (dossier / "LISEZ-MOI.html").read_text(encoding="utf-8-sig")
        self.assertIn("Sans lui, l'import est impossible", html)
        self.assertNotIn(CHIFFREMENT_FIXTURE, html)

    def test_export_without_password_or_unused_packages(self):
        r = self.exporter("", "-AvecOllama")
        self.assertTrue(r["Ok"], r)
        dossier = Path(r["Dossier"])
        self.assertIn(f"AI_KEYS_ENCRYPTION_KEY={CHIFFREMENT_FIXTURE}", (dossier / "cles-secretes.txt").read_text(encoding="utf-8"))
        self.assertTrue(any("Sans mot de passe" in a for a in r["Avis"]))
        self.assertTrue(any("non utilisés par cette installation" in a for a in r["Avis"]), "Ollama n'est pas utilisé")
        self.assertFalse((dossier / "ollama-modeles.tar").exists())
        self.assertEqual(r["Prevenus"], -1, "personne n'est prévenu sans le demander")
        self.assertFalse(any("prevenir_migration" in l for l in self.appels()))

    def test_failed_backup_leaves_an_incomplete_folder_and_says_so(self):
        r = self.exporter(self.MOT, backup="echec-130")
        self.assertFalse(r["Ok"])
        self.assertTrue(r["Dossier"].endswith(".incomplet"))
        self.assertIn("incomplet : il peut être supprimé", r["Message"])
        l = self.ps(f"Read-DossierMigrationJed '{r['Dossier']}'")
        self.assertIn("incomplet", l["Probleme"])

    def test_reading_checks_every_file(self):
        dossier = Path(self.exporter(self.MOT)["Dossier"])
        l = self.ps(f"Read-DossierMigrationJed '{dossier}'")
        self.assertTrue(l["Ok"], l)
        self.assertIn("Contenu vérifié (4 fichiers, empreintes correctes). Origine : « jed-essai », J-ed 2.0.4 sous Linux", l["Texte"])
        self.assertTrue(l["MotDePasse"])
        (dossier / "argos-paquets.tar").write_bytes(b"modifie")
        self.assertIn("Fichier abîmé ou modifié : argos-paquets.tar", self.ps(f"Read-DossierMigrationJed '{dossier}'")["Probleme"])
        (dossier / "argos-paquets.tar").unlink()
        self.assertIn("Fichier manquant : argos-paquets.tar", self.ps(f"Read-DossierMigrationJed '{dossier}'")["Probleme"])
        self.assertIn("pas un dossier de migration", self.ps(f"Read-DossierMigrationJed '{self.tmp}'")["Probleme"])

    def test_keys_need_the_right_password(self):
        dossier = Path(self.exporter(self.MOT)["Dossier"])
        lire = f"Read-ClesMigrationJed (Read-DossierMigrationJed '{dossier}')"
        self.assertEqual(self.ps(f"{lire} 'mauvais'")["Message"], "Mot de passe incorrect.")
        self.assertIn("il faut le taper", self.ps(f"{lire} ''")["Message"])
        c = self.ps(f"{lire} '{self.MOT}'")
        self.assertEqual((c["Ok"], c["Django"], c["Chiffrement"]), (True, DJANGO_FIXTURE, CHIFFREMENT_FIXTURE))

    def test_fixture_from_another_machine_is_read(self):
        c = self.ps(f"(Unprotect-TexteMotDePasseJed ([IO.File]::ReadAllText('{FIXTURE_CLES}')) '{MOT_FIXTURE}').Texte")
        self.assertIn(f"AI_KEYS_ENCRYPTION_KEY={CHIFFREMENT_FIXTURE}", c)

    def nouvelle(self, version="2.0.4"):
        b = self.make_install("jed-import-2.0.4", "jed-import", port=8002, version=version)
        with open(b / ".env", "a", encoding="utf-8") as f:
            f.write("DJANGO_SECRET_KEY=django-neuve-fictive-0123456789abcdefghijklmnopqrstuvw\n"
                    "AI_KEYS_ENCRYPTION_KEY=neuve-fictive-0123456789abcdefghijklmnopqrs=\nCOMPOSE_PROFILES=argos\n")
        return b

    def test_import_into_a_new_installation(self):
        dossier = Path(self.exporter(self.MOT)["Dossier"])
        b = self.nouvelle()
        self.log.unlink()
        r = self.ps(f"$l = Read-DossierMigrationJed '{dossier}'; $c = Read-ClesMigrationJed $l '{self.MOT}'; "
                    f"Import-InstallationJed -Installation (Get-InstallationJed '{b}') -Lecture $l -Cles $c", actuel=self.tmp / "aucune")
        self.assertTrue(r["Ok"], r)
        self.assertEqual(r["Niveau"], "ok", r["Message"])
        env = (b / ".env").read_text(encoding="utf-8")
        self.assertIn(f"\nDJANGO_SECRET_KEY={DJANGO_FIXTURE}\n", env)
        self.assertIn(f"\nAI_KEYS_ENCRYPTION_KEY={CHIFFREMENT_FIXTURE}\n", env)
        self.assertIn("COMPOSE_PROJECT_NAME=jed-import", env, "le reste du .env est gardé")
        self.assertEqual(len(list(b.glob(".env.avant-import-*"))), 1)
        self.assertNotIn(CHIFFREMENT_FIXTURE, r["Message"])
        appels = [l.split(" | ", 1)[-1] for l in self.appels()]
        ordre = [next(i for i, a in enumerate(appels) if a.startswith(p)) for p in (
            "compose up -d", "compose cp ", "compose exec -T web python manage.py restore_backup",
            "compose --profile argos run --rm", "compose restart argos")]
        self.assertEqual(ordre, sorted(ordre), appels)
        self.assertTrue(any("tar -xf /migration/argos-paquets.tar -C /argos && chown -R 1000:1000 /argos" in a for a in appels))
        self.assertTrue((self.tmp / "importe-argos-paquets.tar").exists())
        self.assertIn("« jed-essai » est importée dans « jed-import »", r["Message"])
        self.assertIn("Paquets de traduction Argos : copiés.", r["Message"])

    def test_export_and_import_write_a_journal(self):
        """2.0.4-rc3 (R10, recette du 07/12) : « Le détail est dans le journal » avec un bouton « Ouvrir le journal »
        grisé ; l'export et l'import écrivent maintenant leur journal (dossier de l'installation)."""
        ex = self.exporter(self.MOT)
        journal = Path(ex["Journal"])
        self.assertEqual(journal.parent, self.a)
        self.assertRegex(journal.name, r"^export-\d{8}-\d{6}\.log$")
        texte = journal.read_text(encoding="utf-8-sig")
        self.assertIn("Exporter l'installation « jed-essai »", texte)
        for secret in (self.MOT, CHIFFREMENT_FIXTURE, DJANGO_FIXTURE):
            self.assertNotIn(secret, texte)
        b = self.nouvelle()
        r = self.ps(f"$l = Read-DossierMigrationJed '{ex['Dossier']}'; $c = Read-ClesMigrationJed $l '{self.MOT}'; "
                    f"Import-InstallationJed -Installation (Get-InstallationJed '{b}') -Lecture $l -Cles $c", actuel=self.tmp / "aucune")
        self.assertTrue(r["Ok"], r)
        journal = Path(r["Journal"])
        self.assertEqual(journal.parent, b)
        texte = journal.read_text(encoding="utf-8-sig")
        self.assertIn("Importer « jed-essai » dans « jed-import »", texte)
        for secret in (self.MOT, CHIFFREMENT_FIXTURE, DJANGO_FIXTURE):
            self.assertNotIn(secret, texte)

    def test_origin_time_is_local_under_powershell_7(self):
        """2.0.4-rc3 (R11, recette du 07/12) : sous Linux, l'origine du dossier de migration s'affichait en heure UTC
        (« 15:33 » pour un export fait à 16:33 à Paris) : PowerShell 7 lit la date du JSON comme une heure UTC."""
        dossier = Path(self.exporter(self.MOT)["Dossier"])
        m = json.loads((dossier / "migration.json").read_text(encoding="utf-8"))
        m["cree_le"] = "2026-12-07T15:33:12Z"
        (dossier / "migration.json").write_text(json.dumps(m, ensure_ascii=False, indent=2), encoding="utf-8")
        r = self.ps("$env:TZ = 'Europe/Paris'; [TimeZoneInfo]::ClearCachedData(); "
                    f"(Read-DossierMigrationJed '{dossier}').Texte", actuel=self.tmp / "aucune")
        self.assertIn("le 07/12/2026 à 16:33", r)
        r = self.ps("$env:TZ = 'Europe/Paris'; [TimeZoneInfo]::ClearCachedData(); "
                    "$d = '{\"a\":\"2026-12-07T15:33:12Z\",\"b\":\"2026-12-07T15:32:19.5+00:00\"}' | ConvertFrom-Json; "
                    "@((Format-DateLocaleJed $d.a), (Format-DateLocaleJed $d.b), (Format-DateLocaleJed 'illisible'))")
        self.assertEqual(r, ["07/12/2026 à 16:33", "07/12/2026 à 16:32", ""])

    def test_export_says_when_accounts_were_already_warned(self):
        """2.0.4-rc3 (R9) : « 0 compte(s) prévenu(s) » quand la notification précédente n'était pas encore lue."""
        r = self.exporter(self.MOT, prevenir_texte="0 compte(s) prévenu(s). 1 déjà\nJED-PREVENUS n=0 deja=1")
        self.assertEqual((r["Prevenus"], r["DejaPrevenus"]), (0, 1))
        self.assertIn("1 compte(s) déjà prévenu(s) : leur notification n'est pas encore lue", r["Message"])
        self.assertNotIn("0 compte(s) prévenu(s)", r["Message"])

    def test_import_refuses_a_backup_from_a_newer_version(self):
        dossier = Path(self.exporter(self.MOT)["Dossier"])
        b = self.nouvelle(version="2.0.3")
        avant = (b / ".env").read_bytes()
        r = self.ps(f"$l = Read-DossierMigrationJed '{dossier}'; $c = Read-ClesMigrationJed $l '{self.MOT}'; "
                    f"Import-InstallationJed -Installation (Get-InstallationJed '{b}') -Lecture $l -Cles $c", actuel=self.tmp / "aucune")
        self.assertFalse(r["Ok"])
        self.assertIn("plus récent que cette installation (2.0.3)", r["Message"])
        self.assertEqual((b / ".env").read_bytes(), avant, "rien n'est touché")


from . import test_linux_203 as l203  # noqa: E402  (module importé, pas ses classes)


class MenuExportTests(l203.LinuxTestCase):
    """Menu Linux : Opérations de maintenance → 8 (exporter) ; le dossier de migration est relu par l'import."""

    liste = l203.MenuTests.liste
    ajouter = l203.MenuTests.ajouter

    def setUp(self):
        super().setUp()
        self.install = self.make_install("jed-essai-2.0.4", "jed-essai", port=8001, version="2.0.4")
        with open(self.install / ".env", "a", encoding="utf-8") as f:
            f.write(f"DJANGO_SECRET_KEY={DJANGO_FIXTURE}\nAI_KEYS_ENCRYPTION_KEY={CHIFFREMENT_FIXTURE}\nCOMPOSE_PROFILES=argos\n")
        self.ajouter(self.install)
        self.dest = self.tmp / "cle-usb"
        self.dest.mkdir()
        self.en_marche = json.dumps([{"Name": "jed-essai", "Status": "running(8)",
                                      "ConfigFiles": str(self.install / "docker-compose.yml")}])

    def test_export_from_the_menu_with_a_password(self):
        r = l203.MenuTests.menu(self, "10", "8", str(self.dest), "o", "o", "secret-du-menu-fictif", "autre-saisie",
                                "secret-du-menu-fictif", "secret-du-menu-fictif", "", "0", "0",
                                fake_compose_ls=self.en_marche, FAKE_ACTUEL=str(self.tmp / "aucune"))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("8. Exporter l'installation (vers un autre ordinateur)", self.sortie)
        self.assertIn("Les deux saisies sont différentes : recommencez.", self.sortie)
        self.assertIn("OK — Dossier de migration prêt", self.sortie)
        self.assertIn("2 compte(s) prévenu(s)", self.sortie)
        self.assertNotIn("secret-du-menu-fictif", self.sortie, "le mot de passe n'est jamais réaffiché")
        self.assertNotIn(CHIFFREMENT_FIXTURE, self.sortie)
        dossiers = list(self.dest.glob("J-ed-migration-jed-essai-*"))
        self.assertEqual(len(dossiers), 1)
        self.assertTrue((dossiers[0] / "cles-secretes.jed").exists())
        self.assertTrue((dossiers[0] / "argos-paquets.tar").exists())


class ArchiveTropAncienneTests(l203.LinuxTestCase):
    """2.0.4-rc3 (R12, recette du 07/12) : à l'import, « 1. Télécharger la dernière version (GitHub) » était proposé
    d'office ; la version publiée (2.0.3) ne peut pas recevoir une sauvegarde 2.0.4. L'archive est contrôlée avant
    de créer l'installation, et celle de l'assistant est proposée par défaut."""

    MOT = "secret-du-menu-fictif"
    ps = l203.ModuleLinuxTests.ps
    liste = l203.MenuTests.liste
    ajouter = l203.MenuTests.ajouter

    def setUp(self):
        # Même départ que MenuExportTests, sans en hériter (une classe héritée en reprendrait aussi les tests).
        super().setUp()
        self.install = self.make_install("jed-essai-2.0.4", "jed-essai", port=8001, version="2.0.4")
        with open(self.install / ".env", "a", encoding="utf-8") as f:
            f.write(f"DJANGO_SECRET_KEY={DJANGO_FIXTURE}\nAI_KEYS_ENCRYPTION_KEY={CHIFFREMENT_FIXTURE}\nCOMPOSE_PROFILES=argos\n")
        self.ajouter(self.install)
        self.dest = self.tmp / "cle-usb"
        self.dest.mkdir()
        self.en_marche = json.dumps([{"Name": "jed-essai", "Status": "running(8)",
                                      "ConfigFiles": str(self.install / "docker-compose.yml")}])

    def zip(self, dossier, version, empreinte=True):
        dossier.mkdir(parents=True, exist_ok=True)
        archive = dossier / f"japon-explorateur-{version}.zip"
        exemple = (ROOT / ".env.example").read_text(encoding="utf-8")
        with zipfile.ZipFile(archive, "w") as z:
            z.writestr(f"japon-explorateur-{version}/VERSION", f"{version}\n")
            z.writestr(f"japon-explorateur-{version}/docker-compose.yml", "name: ${COMPOSE_PROJECT_NAME}\n")
            z.writestr(f"japon-explorateur-{version}/.env.example", exemple)
        if empreinte:
            Path(f"{archive}.sha256").write_text(hashlib.sha256(archive.read_bytes()).hexdigest() + f"  {archive.name}\n")
        return archive

    def test_import_from_the_menu_refuses_an_older_archive_before_installing(self):
        r = l203.MenuTests.menu(self, "10", "8", str(self.dest), "o", "o", self.MOT, self.MOT, "", "0", "0",
                                fake_compose_ls=self.en_marche, FAKE_ACTUEL=str(self.tmp / "aucune"))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        dossier = next(self.dest.glob("J-ed-migration-jed-essai-*"))
        vieille = self.zip(self.tmp / "ailleurs", "2.0.3")
        # L'archive de cet assistant : celle de la version du dépôt (2.0.5 depuis la 2.0.5-rc1).
        propre = self.zip(self.home / "Downloads", (ROOT / "VERSION").read_text(encoding="utf-8").strip())
        avant = sorted((self.home / "J-ed").iterdir()) if (self.home / "J-ed").exists() else []
        r = l203.MenuTests.menu(self, "10", "9", str(dossier), self.MOT, "", "2", str(vieille), "0", "", "0", "0",
                                fake_compose_ls=self.en_marche, FAKE_ACTUEL=str(self.tmp / "aucune"))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("La sauvegarde vient de J-ed 2.0.4 : il faut une archive de cette version, ou plus récente.",
                      self.sortie)
        # 2.0.5 (R22) : plus de choix imposé par défaut ; l'archive de l'assistant est proposée au chemin.
        self.assertIn(f"(avec 2, l'archive de cet assistant sera proposée : {propre})", self.sortie)
        self.assertIn("Votre choix (0 : retour) :", self.sortie)
        self.assertNotIn("Votre choix [2] :", self.sortie)
        self.assertIn("Archive trop ancienne pour cette sauvegarde", self.sortie)
        self.assertIn("Cette archive est J-ed 2.0.3, plus ancienne que la sauvegarde (faite par J-ed 2.0.4)", self.sortie)
        after = sorted((self.home / "J-ed").iterdir()) if (self.home / "J-ed").exists() else []
        self.assertEqual(after, avant, "aucune installation créée")
        self.assertFalse(any("installer-j-ed.ps1" in c for c in self.calls()))

    def test_dragged_folder_is_accepted_and_checked(self):
        """2.0.4-rc3 (R14, recette du 07/12) : un dossier glissé depuis Fichiers arrive entre apostrophes (et suivi
        d'une espace) ; il était refusé pour une mauvaise raison (« migration.json absent »)."""
        r = l203.MenuTests.menu(self, "10", "8", str(self.dest), "o", "o", self.MOT, self.MOT, "", "0", "0",
                                fake_compose_ls=self.en_marche, FAKE_ACTUEL=str(self.tmp / "aucune"))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        dossier = next(self.dest.glob("J-ed-migration-jed-essai-*"))
        abime = self.tmp / "copie abîmée"
        shutil.copytree(dossier, abime)
        (abime / "LISEZ-MOI.html").unlink()
        r = l203.MenuTests.menu(self, "10", "9", f"'{abime}' ", "", "0", "0",
                                fake_compose_ls=self.en_marche, FAKE_ACTUEL=str(self.tmp / "aucune"))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("Fichier manquant : LISEZ-MOI.html", self.sortie)
        self.assertNotIn("migration.json absent", self.sortie)
        r = l203.MenuTests.menu(self, "10", "9", f"'{dossier}' ", "mauvais-1", "mauvais-2", "mauvais-3", "", "0", "0",
                                fake_compose_ls=self.en_marche, FAKE_ACTUEL=str(self.tmp / "aucune"))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("Contenu vérifié", self.sortie)
        self.assertIn("Clés secrètes illisibles", self.sortie)
        self.assertNotIn("Nouvelle installation pour y restaurer la sauvegarde", self.sortie)

    def test_version_rule_and_own_archive_search(self):
        regle = self.ps("@((Test-ArchivePourSauvegardeJed '2.0.3' '2.0.4'), (Test-ArchivePourSauvegardeJed '2.0.4' '2.0.4'), "
                        "(Test-ArchivePourSauvegardeJed '2.0.5' '2.0.4'), (Test-ArchivePourSauvegardeJed '2.0.3' ''))")
        self.assertIn("plus ancienne que la sauvegarde", regle[0])
        self.assertEqual(regle[1:], ["", "", ""])
        racine = self.tmp / "telechargements" / "japon-explorateur-2.0.4-rc9" / "japon-explorateur-2.0.4"
        racine.mkdir(parents=True)
        (racine / "VERSION").write_text("2.0.4\n", encoding="utf-8")
        self.zip(racine.parent.parent, "2.0.4", empreinte=False)    # sans .sha256 : ignorée
        self.zip(racine.parent, "2.0.3")                             # autre version : ignorée
        self.assertIsNone(self.ps(f"Find-ArchiveAssistantJed '{racine}'"))
        bonne = self.zip(racine.parent.parent / "copie", "2.0.4")
        bonne = bonne.rename(racine.parent.parent / "japon-explorateur-2.0.4-rc9.zip")
        Path(f"{bonne}.sha256").write_text(hashlib.sha256(bonne.read_bytes()).hexdigest() + f"  {bonne.name}\n")
        trouvee = self.ps(f"Find-ArchiveAssistantJed '{racine}'")
        self.assertEqual((Path(trouvee["Archive"]), trouvee["Version"]), (bonne, "2.0.4"))

    def test_window_checks_the_archive_too(self):
        fenetre = (ROOT / "assistant" / "assistant-j-ed.ps1").read_text(encoding="utf-8-sig")
        self.assertIn("[switch]$PourRestauration, [string]$VersionSauvegarde = ''", fenetre)
        self.assertIn("Test-ArchivePourSauvegardeJed $v $VersionSauvegarde", fenetre)
        self.assertIn("Test-ArchivePourSauvegardeJed $info.Version $VersionSauvegarde", fenetre)
        self.assertIn("Find-ArchiveAssistantJed (Split-Path -Parent $Ici)", fenetre)
        self.assertIn("-PourRestauration -VersionSauvegarde $l.Version", fenetre)
        self.assertIn("-PourRestauration -VersionSauvegarde (Get-OrigineSauvegardeJed $fichier).Version", fenetre)



class RapportMigrationTests(l203.LinuxTestCase):
    """2.0.4-rc3 (R13, recette du 07/12) : le rapport de « Vérifier la migration » se disait « sans nom de compte »,
    mais ses chemins montraient le dossier personnel (/home/<compte>/…) ; il y est écrit « ~ »."""

    def masquer(self, sous_linux, *textes):
        script = (ROOT / "verifier-migration.ps1").read_text(encoding="utf-8-sig")
        debut = script.index("function Masquer-DossierPerso")
        fonction = script[debut:script.index("\nfunction ", debut + 10)]
        code = (f"$SousLinux = ${'true' if sous_linux else 'false'}\n{fonction}\n$h = [Environment]::GetFolderPath('UserProfile')\n"
                + "\n".join(f"Masquer-DossierPerso \"{x}\"" for x in textes))
        fichier = self.tmp / "masquer.ps1"
        fichier.write_text(code, encoding="utf-8-sig")
        r = subprocess.run([l203.PWSH, "-NoProfile", "-NonInteractive", "-File", str(fichier)], capture_output=True,
                           text=True, timeout=60, env=self.env())
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        return r.stdout.splitlines()

    def test_saved_report_hides_the_personal_folder(self):
        self.assertEqual(self.masquer(True, "[OK] Dossier : $h/J-ed/jed-2.0.4-2",
                                      "    Ensuite : cd `\"$h/J-ed/jed-2.0.4-2`\" puis pwsh", "$h", "${h}autre/x"),
                         ["[OK] Dossier : ~/J-ed/jed-2.0.4-2", "    Ensuite : cd ~/\"J-ed/jed-2.0.4-2\" puis pwsh", "~",
                          f"{self.home}autre/x"])
        self.assertEqual(self.masquer(False, "C : $h\\Desktop\\x", "D:\\JaponEssai"),
                         ["C : $env:USERPROFILE\\Desktop\\x", "D:\\JaponEssai"])
        script = (ROOT / "verifier-migration.ps1").read_text(encoding="utf-8-sig")
        self.assertIn("@($script:Lignes | ForEach-Object { Masquer-DossierPerso $_ }) | Set-Content", script)
        self.assertIn("ni celui de l''ordinateur : le dossier personnel y est écrit « ~ » sous Linux", script)


class ImportIaLocaleTests(tal.AssistantTestCase):
    """2.0.4-rc4 (R15, recette du 08/12) : l'import créait une installation avec Argos seul. Les modèles d'IA locale
    emportés étaient alors sautés (« non utilisés… non copiés ») et l'IA locale restait à installer à la main.
    L'import active maintenant les moteurs locaux de l'ancienne installation, puis copie leurs paquets."""

    MOT = "mot-de-passe-fictif-ia-locale"

    def setUp(self):
        super().setUp()
        self.a = self.make_install("jed-essai-2.0.4", "jed-essai", port=8001, version="2.0.4")
        with open(self.a / ".env", "a", encoding="utf-8") as f:
            f.write(f"DJANGO_SECRET_KEY={DJANGO_FIXTURE}\nAI_KEYS_ENCRYPTION_KEY={CHIFFREMENT_FIXTURE}\n"
                    "COMPOSE_PROFILES=argos,ollama\n")
        self.dest = self.tmp / "cle-usb"
        self.dest.mkdir()

    def exporter(self, options):
        r = self.ps(f"Export-InstallationJed -Installation (Get-InstallationJed '{self.a}') -Destination '{self.dest}' "
                    f"-MotDePasse '{self.MOT}' {options}", actuel=self.tmp / "aucune")
        self.assertTrue(r["Ok"], r)
        return Path(r["Dossier"])

    def importer(self, dossier):
        b = self.make_install("jed-import-2.0.4", "jed-import", port=8002, version="2.0.4")
        with open(b / ".env", "a", encoding="utf-8") as f:
            f.write("DJANGO_SECRET_KEY=django-neuve-fictive-0123456789abcdefghijklmnopqrstuvw\n"
                    "AI_KEYS_ENCRYPTION_KEY=neuve-fictive-0123456789abcdefghijklmnopqrs=\nCOMPOSE_PROFILES=argos\n")
        if self.log.exists():
            self.log.unlink()
        r = self.ps(f"$l = Read-DossierMigrationJed '{dossier}'; $c = Read-ClesMigrationJed $l '{self.MOT}'; "
                    f"Import-InstallationJed -Installation (Get-InstallationJed '{b}') -Lecture $l -Cles $c",
                    actuel=self.tmp / "aucune")
        self.assertTrue(r["Ok"], r)
        appels = [l.split(" | ", 1)[-1] for l in self.log.read_text(encoding="utf-8").splitlines()]
        return b, r, appels

    def profils(self, installation):
        lignes = [l for l in (installation / ".env").read_text(encoding="utf-8").splitlines() if l.startswith("COMPOSE_PROFILES=")]
        self.assertEqual(len(lignes), 1, "une seule ligne COMPOSE_PROFILES")
        return lignes[0]

    def test_manifest_notes_the_local_engines(self):
        dossier = self.exporter("-AvecArgos")
        m = json.loads((dossier / "migration.json").read_text(encoding="utf-8"))
        self.assertEqual((m["paquets"], m["profils"]), (["argos"], ["argos", "ollama"]))
        self.assertEqual(self.ps(f"(Read-DossierMigrationJed '{dossier}').Profils"), ["argos", "ollama"])

    def test_models_follow_the_imported_installation(self):
        dossier = self.exporter("-AvecArgos -AvecOllama")
        b, r, appels = self.importer(dossier)
        self.assertEqual(r["Niveau"], "ok", r["Message"])
        self.assertEqual(self.profils(b), "COMPOSE_PROFILES=argos,ollama")
        self.assertIn("IA locale (Ollama) : activée, comme sur l'ancienne installation.", r["Message"])
        self.assertIn("Modèles d'IA locale : copiés.", r["Message"])
        self.assertNotIn("non utilisés", r["Message"])
        self.assertTrue(any("tar -xf /migration/ollama-modeles.tar -C /root/.ollama" in a for a in appels), appels)
        ordre = [next(i for i, a in enumerate(appels) if a.startswith(p)) for p in (
            "compose up -d", "compose exec -T web python manage.py restore_backup", "compose --profile ollama run --rm",
            "compose restart ollama")]
        self.assertEqual(ordre, sorted(ordre), appels)

    def test_engine_is_activated_even_without_its_models(self):
        dossier = self.exporter("-AvecArgos")
        b, r, _ = self.importer(dossier)
        self.assertEqual(self.profils(b), "COMPOSE_PROFILES=argos,ollama")
        self.assertIn("IA locale (Ollama) : activée, comme sur l'ancienne installation ; modèles d'IA locale à "
                      "retélécharger (Traduction → Moteurs locaux).", r["Message"])

    def test_folder_made_by_the_rc3_is_still_read(self):
        """Un dossier de la rc3 ne note pas les moteurs : les modèles emportés suffisent à activer l'IA locale."""
        dossier = self.exporter("-AvecArgos -AvecOllama")
        m = json.loads((dossier / "migration.json").read_text(encoding="utf-8"))
        del m["profils"]
        (dossier / "migration.json").write_text(json.dumps(m), encoding="utf-8")
        b, r, _ = self.importer(dossier)
        self.assertEqual(self.profils(b), "COMPOSE_PROFILES=argos,ollama")
        self.assertIn("Modèles d'IA locale : copiés.", r["Message"])
        m["paquets"] = []
        for nom in ("argos-paquets.tar", "ollama-modeles.tar"):
            (dossier / nom).unlink()
        m["fichiers"] = [f for f in m["fichiers"] if f["nom"] not in ("argos-paquets.tar", "ollama-modeles.tar")]
        (dossier / "migration.json").write_text(json.dumps(m), encoding="utf-8")
        self.assertEqual(self.ps(f"@((Read-DossierMigrationJed '{dossier}').Profils).Count"), 0)

    def test_installation_without_local_ai_stays_without(self):
        with open(self.a / ".env", "a", encoding="utf-8") as f:
            f.write("COMPOSE_PROFILES=argos\n")
        b, r, appels = self.importer(self.exporter("-AvecArgos"))
        self.assertEqual(self.profils(b), "COMPOSE_PROFILES=argos")
        self.assertNotIn("activée", r["Message"])
        self.assertTrue(list(b.glob(".env.avant-import-*")), "copie du .env toujours faite")
