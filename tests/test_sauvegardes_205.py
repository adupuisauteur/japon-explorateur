"""2.0.5, lot 1 : sauvegarde automatique rattrapée (D1), « auto » dans le nom (D2a), seules les sauvegardes
automatiques effacées par la rotation (D2b).

Sauvegardes et comptes fictifs.
"""
import json
import tarfile
from datetime import timedelta
from pathlib import Path
from unittest import mock

from django.conf import settings
from django.test import override_settings
from django.urls import reverse
from django.utils import timezone

from apps.backups import tasks
from apps.backups.models import BackupJob
from apps.backups.services import _rotate, create_backup, nom_sauvegarde, sauvegarde_a_faire
from apps.core.forms import AppSettingsForm
from apps.core.models import AppSettings

from .helpers import AppTestCase


class NomAutoTests(AppTestCase):
    @override_settings(APP_VERSION="2.0.5", JED_SYSTEME="windows")
    def test_automatic_backup_has_auto_after_its_kind(self):
        self.assertEqual(nom_sauvegarde("20261209-022300", "full", automatique=True),
                         "sauvegarde-20261209-022300-full-auto-2.0.5-windows.tar")

    @override_settings(APP_VERSION="2.0.5", JED_SYSTEME="windows")
    def test_manual_backup_keeps_its_name(self):
        self.assertEqual(nom_sauvegarde("20261209-101500", "full"), "sauvegarde-20261209-101500-full-2.0.5-windows.tar")

    @override_settings(APP_VERSION="2.0.5", JED_SYSTEME="linux")
    def test_name_and_manifest_of_real_backups(self):
        with mock.patch("apps.backups.services.shutil.which", return_value=None):  # sauvegarde de secours (JSON)
            auto = create_backup("full", scheduled=True)
            manuelle = create_backup("full", user=self.admin)
        for job, attendu in ((auto, True), (manuelle, False)):
            self.assertEqual(job.status, "done", job.message)
            nom = Path(job.path).name
            # Les scripts, y compris ceux des versions publiées, cherchent « sauvegarde-*.tar ».
            self.assertTrue(nom.startswith("sauvegarde-") and nom.endswith(".tar"), nom)
            self.assertEqual("-full-auto-" in nom, attendu, nom)
            with tarfile.open(job.path) as tar:
                manifest = json.load(tar.extractfile("manifest.json"))
            self.assertIs(manifest["automatique"], attendu)


def _faux_job(dossier, nom, scheduled, il_y_a):
    chemin = Path(dossier) / nom
    chemin.parent.mkdir(parents=True, exist_ok=True)
    chemin.write_bytes(b"sauvegarde fictive")
    job = BackupJob.objects.create(kind="full", status="done", path=str(chemin), scheduled=scheduled, size=18)
    BackupJob.objects.filter(pk=job.pk).update(created_at=timezone.now() - il_y_a)
    job.refresh_from_db()
    return job


class RotationTests(AppTestCase):
    def test_only_automatic_backups_are_counted_and_removed(self):
        d = settings.BACKUP_DIR / "rotation"
        manuelles = [_faux_job(d, f"m{i}.tar", False, timedelta(days=30 + i)) for i in range(3)]
        autos = [_faux_job(d, f"a{i}.tar", True, timedelta(days=i)) for i in range(4)]
        _rotate(2)
        # Les 2 automatiques les plus récentes restent ; les 2 plus anciennes sont effacées (fichier et ligne).
        for job in autos[:2]:
            self.assertTrue(BackupJob.objects.filter(pk=job.pk).exists())
            self.assertTrue(Path(job.path).exists())
        for job in autos[2:]:
            self.assertFalse(BackupJob.objects.filter(pk=job.pk).exists())
            self.assertFalse(Path(job.path).exists())
        # Les manuelles, pourtant plus anciennes, ne sont jamais effacées.
        for job in manuelles:
            self.assertTrue(BackupJob.objects.filter(pk=job.pk).exists())
            self.assertTrue(Path(job.path).exists())

    def test_rotation_after_a_real_automatic_backup_keeps_manual_ones(self):
        d = settings.BACKUP_DIR / "rotation-reelle"
        manuelle = _faux_job(d, "avant-mise-a-jour.tar", False, timedelta(days=90))
        AppSettings.objects.update(backup_retention=1)
        with mock.patch("apps.backups.services.shutil.which", return_value=None):
            create_backup("full", scheduled=True)
            create_backup("full", scheduled=True)
        self.assertEqual(BackupJob.objects.filter(status="done", scheduled=True).count(), 1)
        self.assertTrue(Path(manuelle.path).exists())


class MemeSecondeTests(AppTestCase):
    """Défaut vu par les Essais Docker du 09/12 (présent depuis la 2.0.0) : deux sauvegardes commencées dans la même
    seconde avaient le même nom ; la seconde écrasait la première, puis la rotation effaçait le fichier commun."""

    def test_two_backups_in_the_same_second_get_two_files_and_rotation_keeps_the_last(self):
        fige = timezone.localtime()
        with mock.patch("apps.backups.services.shutil.which", return_value=None), \
                mock.patch("apps.backups.services.timezone.localtime", return_value=fige):
            manuelle = create_backup("full", user=self.admin)
            a = create_backup("full", scheduled=True)
            b = create_backup("full", scheduled=True)
        noms = [Path(j.path).name for j in (manuelle, a, b)]
        self.assertEqual(len(set(noms)), 3, noms)
        # La deuxième automatique prend « -2 » avant « .tar » (la manuelle a déjà un autre nom, sans « auto »).
        self.assertRegex(noms[2], r"^sauvegarde-\d{8}-\d{6}-full-auto-.*-2\.tar$")
        self.assertEqual(noms[2], noms[1][:-len(".tar")] + "-2.tar")
        _rotate(1)
        self.assertEqual(list(BackupJob.objects.filter(status="done", scheduled=True)), [b])
        self.assertTrue(Path(b.path).exists())
        self.assertTrue(Path(manuelle.path).exists())
        self.assertFalse(Path(a.path).exists())

    def test_rotation_never_removes_a_file_used_by_another_backup(self):
        d = settings.BACKUP_DIR / "partage"
        garde = _faux_job(d, "commun.tar", True, timedelta(hours=1))
        vieux = _faux_job(d, "commun.tar", True, timedelta(days=3))
        _rotate(1)
        self.assertFalse(BackupJob.objects.filter(pk=vieux.pk).exists())
        self.assertTrue(Path(garde.path).exists())


@mock.patch("apps.backups.services.create_backup")
class RattrapageTests(AppTestCase):
    def lancer(self, depuis_demarrage=3600):
        with mock.patch.object(tasks, "DEMARRAGE", tasks.time.monotonic() - depuis_demarrage):
            return tasks.catch_up_backup()

    def test_catch_up_when_no_backup_at_all(self, create):
        self.assertEqual(self.lancer(), "faite")
        create.assert_called_once_with("full", scheduled=True)

    def test_catch_up_when_the_last_full_backup_is_older_than_24_hours(self, create):
        _faux_job(settings.BACKUP_DIR / "r", "vieille.tar", True, timedelta(hours=25))
        self.assertEqual(self.lancer(), "faite")

    def test_nothing_when_a_recent_backup_exists_even_manual(self, create):
        _faux_job(settings.BACKUP_DIR / "r", "recente.tar", False, timedelta(hours=23))
        self.assertEqual(self.lancer(), "à jour")
        create.assert_not_called()

    def test_a_database_only_backup_does_not_count(self, create):
        BackupJob.objects.create(kind="db", status="done", scheduled=False)
        self.assertEqual(self.lancer(), "faite")

    def test_never_during_the_first_minutes_after_start(self, create):
        self.assertEqual(self.lancer(depuis_demarrage=5 * 60), "démarrage")
        create.assert_not_called()

    def test_never_while_another_backup_runs(self, create):
        BackupJob.objects.create(kind="full", status="running")
        self.assertEqual(self.lancer(), "à jour")
        create.assert_not_called()

    def test_an_interrupted_backup_does_not_block_forever(self, create):
        job = BackupJob.objects.create(kind="full", status="running")
        BackupJob.objects.filter(pk=job.pk).update(created_at=timezone.now() - timedelta(hours=4))
        self.assertEqual(self.lancer(), "faite")

    def test_nothing_when_automatic_backup_is_disabled(self, create):
        AppSettings.objects.update(backup_enabled=False)
        self.assertEqual(self.lancer(), "désactivée")
        create.assert_not_called()

    def test_night_backup_does_not_double_a_recent_one(self, create):
        _faux_job(settings.BACKUP_DIR / "r", "rattrapage.tar", True, timedelta(hours=2))
        self.assertEqual(tasks.scheduled_backup(), "déjà faite")
        create.assert_not_called()

    def test_night_backup_otherwise(self, create):
        _faux_job(settings.BACKUP_DIR / "r", "hier.tar", True, timedelta(hours=8))
        self.assertEqual(tasks.scheduled_backup(), "faite")
        create.assert_called_once_with("full", scheduled=True)

    def test_criterion_helper(self, create):
        self.assertTrue(sauvegarde_a_faire(timedelta(hours=24)))


class PlanningEtPagesTests(AppTestCase):
    def test_catch_up_is_tried_every_hour(self):
        entree = settings.CELERY_BEAT_SCHEDULE["sauvegarde-rattrapage"]
        self.assertEqual(entree["task"], "apps.backups.tasks.catch_up_backup")
        self.assertEqual(entree["schedule"].minute, {37})
        self.assertEqual(len(entree["schedule"].hour), 24)
        self.assertEqual(settings.CELERY_BEAT_SCHEDULE["sauvegarde-quotidienne"]["task"],
                         "apps.backups.tasks.scheduled_backup")

    def test_backups_page_says_automatic_or_manual(self):
        _faux_job(settings.BACKUP_DIR / "p", "a.tar", True, timedelta(hours=1))
        _faux_job(settings.BACKUP_DIR / "p", "m.tar", False, timedelta(hours=2))
        self.client.force_login(self.admin)
        page = self.client.get(reverse("backups:list")).content.decode()
        self.assertIn("automatique", page)
        self.assertIn("manuelle", page)
        self.assertIn("rattrapée dans l", page)
        self.assertIn("les sauvegardes manuelles ne sont jamais effacées par J-ed", page)

    def test_settings_label_says_automatic(self):
        form = AppSettingsForm(instance=AppSettings.get())
        self.assertEqual(form.fields["backup_retention"].label, "Nombre de sauvegardes automatiques conservées")
        self.assertIn("jamais effacées", form.fields["backup_retention"].help_text)
