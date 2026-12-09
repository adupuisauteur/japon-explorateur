"""2.0.5 (constat du 09/12) : restaurer une sauvegarde faite par une version plus ancienne de J-ed.

Jusqu'à la 2.0.4, « pg_restore --clean » ne remplaçait que les tables présentes dans la sauvegarde : une sauvegarde
2.0.2 ou 2.0.3 ne se restaurait plus dans une 2.0.4 (les tables des sessions, ajoutées en 2.0.4, dépendent de la
table des comptes ; « cannot drop constraint accounts_user_pkey… », base inchangée). Constat refait le 09/12 avec une
vraie sauvegarde de la 2.0.2. Ici, la version plus ancienne est imitée en défaisant les étapes de mise à niveau des
sessions avant la sauvegarde. Données fictives.
"""
import io
import json
import tarfile
import tempfile
from pathlib import Path

from django.conf import settings
from django.core.management import call_command
from django.db import connection
from django.test import SimpleTestCase, TransactionTestCase

from apps.accounts.models import SessionOuverte, User
from apps.backups.services import (_dump_database, _sha256, _version_tuple, create_backup, restore_backup,
                                   verifier_version_sauvegarde)
from apps.catalog.models import Catalogue, Record
from apps.catalog.services import upsert_record


def tables():
    with connection.cursor() as c:
        c.execute("SELECT tablename FROM pg_tables WHERE schemaname = 'public'")
        return {r[0] for r in c.fetchall()}


class RestaurationVersionAncienneTests(TransactionTestCase):
    def setUp(self):
        call_command("seed_sources", verbosity=0)
        self.admin = User.objects.create_user("admin-essai", password="motdepasse-solide-1", role="admin")
        cat = Catalogue.objects.get(code="codh-pmjt")
        upsert_record(cat, {"source_id": "R1", "original_title": "平家物語"})
        upsert_record(cat, {"source_id": "R2", "original_title": "太平記"})

    def tearDown(self):
        # Quoi qu'il arrive, la base de test retrouve toutes ses tables pour les tests suivants.
        connection.close()
        call_command("migrate", interactive=False, verbosity=0)
        super().tearDown()

    def archive_ancienne(self):
        """Sauvegarde de la base telle qu'elle est (pg_dump, comme dans Docker), avec le manifeste d'une 2.0.3 : le
        code de create_backup d'aujourd'hui ne sait pas lire une base d'une version plus ancienne."""
        dossier = Path(tempfile.mkdtemp(dir=settings.DATA_DIR))
        dump, methode = _dump_database(dossier, [])
        self.assertEqual(methode, "pg_dump", "sauvegarde PostgreSQL, comme dans Docker")
        manifeste = {"application": "Japon — Explorateur documentaire", "application_version": "2.0.3",
                     "kind": "db", "database_method": methode,
                     "files": {dump.name: {"sha256": _sha256(dump), "size": dump.stat().st_size}}}
        (dossier / "manifest.json").write_text(json.dumps(manifeste), encoding="utf-8")
        archive = dossier / "sauvegarde-20261201-101500-full-2.0.3-linux.tar"
        with tarfile.open(archive, "w") as tar:
            tar.add(dump, arcname=dump.name)
            tar.add(dossier / "manifest.json", arcname="manifest.json")
        return archive

    def test_backup_of_an_older_version_is_restored_then_brought_up_to_date(self):
        # Base « 2.0.3 » : sans les étapes des sessions (accounts 0002, core 0007), donc sans leurs tables.
        call_command("migrate", "core", "0006", interactive=False, verbosity=0)
        call_command("migrate", "accounts", "0001", interactive=False, verbosity=0)
        self.assertNotIn("accounts_sessionouverte", tables())
        archive = self.archive_ancienne()
        # Installation « 2.0.5 » : toutes les tables, et une notice de plus qui disparaîtra à la restauration.
        call_command("migrate", interactive=False, verbosity=0)
        self.assertIn("accounts_sessionouverte", tables())
        upsert_record(Catalogue.objects.get(code="codh-pmjt"), {"source_id": "R3", "original_title": "方丈記"})
        connection.close()
        log = restore_backup(str(archive), restore_files=False)
        self.assertEqual(set(Record.objects.values_list("source_id", flat=True)), {"R1", "R2"})
        self.assertTrue(User.objects.filter(username="admin-essai").exists())
        self.assertIn("accounts_sessionouverte", tables(), "tables des versions suivantes ajoutées")
        self.assertEqual(SessionOuverte.objects.count(), 0)
        self.assertTrue(any("mise au niveau" in l for l in log), log)
        # Plus aucune étape de mise à niveau en attente : J-ed démarrera sans rien recréer.
        from django.db.migrations.executor import MigrationExecutor

        executor = MigrationExecutor(connection)
        self.assertEqual(executor.migration_plan(executor.loader.graph.leaf_nodes()), [])

    def test_tables_absent_from_the_backup_never_block_the_restoration(self):
        """Le cas exact de la 2.0.4 : une table de plus, liée à la table des comptes."""
        job = create_backup("full", user=self.admin)
        self.assertEqual(job.status, "done", job.message)
        with connection.cursor() as c:
            c.execute("CREATE TABLE essai_table_recente (id serial PRIMARY KEY, "
                      "user_id bigint REFERENCES accounts_user (id))")
            c.execute("INSERT INTO essai_table_recente (user_id) VALUES (%s)", [self.admin.pk])
        connection.close()
        log = restore_backup(job.path, restore_files=False)
        self.assertNotIn("essai_table_recente", tables(), "toute la base est remplacée par celle de la sauvegarde")
        self.assertEqual(Record.objects.count(), 2)
        self.assertFalse(any("mise au niveau" in l for l in log), "même version : rien à mettre à niveau")

    def test_backup_of_a_newer_version_is_refused_before_any_change(self):
        job = create_backup("full", user=self.admin)
        recente = Path(job.path).with_name("sauvegarde-20261209-120000-full-9.0.0-linux.tar")
        with tarfile.open(job.path) as src, tarfile.open(recente, "w") as dst:
            for membre in src.getmembers():
                donnees = src.extractfile(membre).read()
                if membre.name == "manifest.json":
                    manifeste = json.loads(donnees)
                    manifeste["application_version"] = "9.0.0"
                    donnees = json.dumps(manifeste).encode("utf-8")
                    membre.size = len(donnees)
                dst.addfile(membre, io.BytesIO(donnees))
        upsert_record(Catalogue.objects.get(code="codh-pmjt"), {"source_id": "R3", "original_title": "方丈記"})
        connection.close()
        with self.assertRaisesRegex(ValueError, "plus récent que cette installation"):
            restore_backup(str(recente), restore_files=False)
        self.assertEqual(Record.objects.count(), 3, "rien n'a été modifié")


class VersionTests(SimpleTestCase):
    def test_versions_are_compared_by_number(self):
        self.assertEqual(_version_tuple("2.0.4-rc1"), (2, 0, 4))
        self.assertEqual(_version_tuple("2.1"), (2, 1, 0))
        self.assertIsNone(_version_tuple(""))
        verifier_version_sauvegarde({"application_version": "2.0.2"})   # plus ancienne : acceptée
        verifier_version_sauvegarde({})                                  # inconnue : acceptée
        verifier_version_sauvegarde({"application_version": settings.APP_VERSION})
        with self.assertRaises(ValueError):
            verifier_version_sauvegarde({"application_version": "2.1.0"})
