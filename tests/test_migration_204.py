"""2.0.4, lot 3a : passer J-ed sur un autre ordinateur (nom et origine des sauvegardes, « Prévenir les utilisateurs »).

Comptes, clés d'API et sauvegardes fictifs.
"""
import io
import json
import shutil
import subprocess
import tarfile
import tempfile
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
