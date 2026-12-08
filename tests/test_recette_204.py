"""2.0.4-rc3 — remarques de la recette du 07/12 sur la page des moteurs de traduction (R4, R5)."""
import importlib
from pathlib import Path

from django.db import migrations
from django.test import TransactionTestCase

from apps.translation.engines.ai import AIEngine
from apps.translation.models import ENGINES, TranslationPreference, TranslationProject
from tests.helpers import AppTestCase

AVERTISSEMENT = "non gardés : ils ne servent qu'avec le moteur « Intelligence artificielle »"


class LibelleMoteurIaTests(AppTestCase):
    """R4 (nom choisi par l'utilisateur) : « en ligne » faisait croire qu'Internet est nécessaire, alors que ce moteur
    sert aussi pour l'IA locale."""

    def test_engine_is_named_without_online(self):
        self.assertEqual(dict(ENGINES)["ai"], "Intelligence artificielle")
        self.assertEqual(AIEngine.label, "Intelligence artificielle")
        page = self.client.get("/traduction/moteurs/").content.decode()
        self.assertNotIn("Intelligence artificielle en ligne", page)
        self.assertIn(">Intelligence artificielle<", page)

    def test_label_migration_changes_no_data(self):
        """Seule la liste des choix change : la migration n'a que des AlterField (aucune instruction SQL)."""
        module = importlib.import_module("apps.translation.migrations.0008_libelle_moteur_ia")
        operations = module.Migration.operations
        self.assertTrue(operations)
        self.assertTrue(all(isinstance(o, migrations.AlterField) for o in operations))
        for o in operations:
            self.assertIn(("ai", "Intelligence artificielle"), o.field.choices)


class ChoixIaIgnoreTests(AppTestCase):
    """R5 : avec un autre moteur que l'IA, fournisseur et modèle IA étaient effacés sans rien dire."""

    def test_engine_settings_say_when_ai_choice_is_dropped(self):
        r = self.client.post("/traduction/moteurs/choix/", {
            "confirmation_threshold": 20000, "default_engine": "argos",
            "default_ai_provider": "ollama", "default_ai_model": "modele-fictif:4b"}, follow=True)
        textes = [str(m) for m in r.context["messages"]]
        self.assertIn("Choix des moteurs enregistré. Aucune traduction n'a été lancée.", textes)
        self.assertTrue(any("moteur par défaut" in t and AVERTISSEMENT in t for t in textes), textes)
        pref = TranslationPreference.objects.get(user=self.admin)
        self.assertEqual((pref.default_engine, pref.default_ai_provider, pref.default_ai_model), ("argos", "", ""))

    def test_no_warning_when_the_ai_engine_is_chosen(self):
        r = self.client.post("/traduction/moteurs/choix/", {
            "confirmation_threshold": 20000, "default_engine": "ai",
            "default_ai_provider": "ollama", "default_ai_model": "modele-fictif:4b"}, follow=True)
        self.assertFalse(any(AVERTISSEMENT in str(m) for m in r.context["messages"]))
        pref = TranslationPreference.objects.get(user=self.admin)
        self.assertEqual((pref.default_engine, pref.default_ai_provider, pref.default_ai_model),
                         ("ai", "ollama", "modele-fictif:4b"))

    def test_project_form_says_it_too(self):
        r = self.client.post("/traduction/projets/nouveau/", {
            "title": "Projet fictif R5", "source_lang": "ja", "target_lang": "fr", "default_engine": "argos",
            "second_engine": "deepl", "second_ai_provider": "ollama", "second_ai_model": "modele-fictif:4b"},
            follow=True)
        textes = [str(m) for m in r.context["messages"]]
        self.assertTrue(any("deuxième moteur" in t and AVERTISSEMENT in t for t in textes), textes)
        projet = TranslationProject.objects.get(title="Projet fictif R5")
        self.assertEqual((projet.second_ai_provider, projet.second_ai_model), ("", ""))


class AideArgosOuIaTests(AppTestCase):
    """R6 (question de l'utilisateur du 07/12) : comment traduire avec l'IA locale, et Argos ou IA ?"""

    def test_help_explains_local_ai_translation_and_the_choice(self):
        from pathlib import Path

        from django.conf import settings

        aide = (Path(settings.BASE_DIR) / "docs" / "aide" / "moteurs-locaux.md").read_text(encoding="utf-8")
        self.assertIn("**Traduire avec l'IA locale**", aide)
        self.assertIn("## Argos ou IA ?", aide)
        for texte in ("Intelligence artificielle", "IA locale (Ollama, sur cet ordinateur)", "fluide et **fausse**",
                      "sans Internet"):
            self.assertIn(texte, aide)
        self.assertNotIn("Intelligence artificielle en ligne", aide)


class DateDernierTestTests(AppTestCase):
    """R7 (recette du 07/12) : « Dernier test » montrait la date d'un essai de l'ancienne clé après son remplacement."""

    def test_new_ai_key_has_no_last_test_date(self):
        from django.utils import timezone

        from apps.ai.models import AIProviderCredential

        self.client.post("/ia/fournisseurs/openai/", {"api_key": "sk-cle-fictive-ancienne-0001"})
        cred = AIProviderCredential.objects.get(user=self.admin, provider="openai")
        cred.status, cred.last_tested_at = "ok", timezone.now()
        cred.save()
        self.client.post("/ia/fournisseurs/openai/", {"api_key": "sk-cle-fictive-nouvelle-0002"})
        cred.refresh_from_db()
        self.assertEqual((cred.status, cred.last_tested_at), ("untested", None))
        self.assertNotIn("Dernier test", self.client.get("/ia/fournisseurs/").content.decode())

    def test_new_translation_key_has_no_last_test_date(self):
        from django.utils import timezone

        from apps.translation.models import EngineSetting

        self.client.post("/traduction/moteurs/deepl/", {"action": "save", "api_key": "cle-deepl-fictive-0001:fx",
                                                         "plan": "free", "enabled": "on"})
        setting = EngineSetting.objects.get(user=self.admin, engine="deepl")
        setting.last_tested_at = timezone.now()
        setting.save()
        self.client.post("/traduction/moteurs/deepl/", {"action": "save", "api_key": "cle-deepl-fictive-0002:fx",
                                                         "plan": "free", "enabled": "on"})
        setting.refresh_from_db()
        self.assertIsNone(setting.last_tested_at)


class ExempleDatePrevueTests(AppTestCase):
    """R8 (recette du 07/12) : l'exemple « 10/12/2026 » passait pour une date remplie."""

    def test_planned_date_example_does_not_look_like_a_value(self):
        from apps.ai.models import AIProviderCredential
        from apps.ai.crypto import encrypt_secret

        AIProviderCredential.objects.create(user=self.researcher, provider="openai", status="untested",
                                            encrypted_key=encrypt_secret("sk-cle-fictive-0003"))
        page = self.client.get("/administration/sauvegardes/").content.decode()
        self.assertIn('placeholder="par exemple : 15 janvier"', page)
        self.assertNotIn('placeholder="10/12/2026"', page)


class DejaPrevenusTests(AppTestCase):
    """R9 (recette du 07/12) : « 0 compte(s) prévenu(s) » quand le compte avait déjà sa notification, non lue."""

    def setUp(self):
        super().setUp()
        from apps.ai.crypto import encrypt_secret
        from apps.ai.models import AIProviderCredential

        AIProviderCredential.objects.create(user=self.researcher, provider="openai", status="untested",
                                            encrypted_key=encrypt_secret("sk-cle-fictive-0004"))

    def test_second_warning_counts_already_warned_accounts(self):
        import io

        from django.core.management import call_command

        from apps.ai import cles

        bilan = {}
        self.assertEqual(cles.prevenir_migration("", bilan), 1)
        self.assertEqual(bilan["deja"], 0)
        r = self.client.post("/administration/sauvegardes/prevenir/", {}, follow=True)
        textes = [str(m) for m in r.context["messages"]]
        self.assertIn("1 compte(s) déjà prévenu(s) : leur notification n'est pas encore lue, elle n'est pas envoyée "
                      "une seconde fois.", textes)
        self.assertFalse(any("0 compte(s) prévenu(s)" in t for t in textes))
        out = io.StringIO()
        call_command("prevenir_migration", stdout=out)
        self.assertIn("JED-PREVENUS n=0 deja=1", out.getvalue())
        from apps.notifications.models import Notification

        Notification.objects.filter(recipient=self.researcher).update(read_at="2026-12-07T16:00:00+00:00")
        bilan = {}
        self.assertEqual(cles.prevenir_migration("", bilan), 1, "une fois lue, une nouvelle notification part")
        self.assertEqual(bilan["deja"], 0)


class AideDossierCompletTests(AppTestCase):
    """Demande de l'utilisateur (recette du 07/12, D6) : dire dans l'aide que tous les fichiers du dossier de migration
    sont nécessaires."""

    def test_help_and_readme_say_every_file_matters(self):
        from pathlib import Path

        from django.conf import settings

        racine = Path(settings.BASE_DIR)
        aide = (racine / "docs" / "aide" / "changer-d-ordinateur.md").read_text(encoding="utf-8")
        self.assertIn("**Tous ces fichiers sont nécessaires.**", aide)
        self.assertIn("« Fichier manquant »", aide)
        self.assertIn("**rien n'est créé**", aide)
        self.assertIn("n'en retirez, ne renommez", aide)
        module = (racine / "assistant" / "AssistantJed.psm1").read_text(encoding="utf-8-sig")
        self.assertIn("<b>tous ses fichiers sont nécessaires</b>, ce mode d'emploi compris", module)


class AideActiverIaLocaleTests(AppTestCase):
    """Recette du 08/12 (question de l'utilisateur : « Comment ajouter Ollama ? Est-ce dans la documentation ? ») :
    l'aide ne donnait que le principe. Pas à pas sous Windows et sous Linux ; ce que devient l'IA locale à l'import."""

    def test_local_ai_activation_is_explained_step_by_step(self):
        from pathlib import Path

        from django.conf import settings

        aide = (Path(settings.BASE_DIR) / "docs" / "aide" / "moteurs-locaux.md").read_text(encoding="utf-8")
        self.assertIn("**Activer l'IA locale**", aide)
        self.assertIn("**Sous Windows**, pas à pas", aide)
        self.assertIn("Ouvrir avec → Bloc-notes", aide)
        self.assertIn("**Sous Linux**, dans un terminal, une commande à la fois", aide)
        self.assertIn("cp .env .env.avant-ollama", aide)
        # La commande accepte une ligne en fins de ligne Windows (cause de l'échec du premier essai, le 08/12).
        self.assertIn(r"sed -i 's/^COMPOSE_PROFILES=\([^\r]*\)/COMPOSE_PROFILES=\1,ollama/' .env", aide)
        self.assertIn("service Ollama démarré", aide)
        page = self.client.get("/aide/moteurs-locaux/").content.decode()
        self.assertIn("<strong>Activer l'IA locale</strong>", page)

    def test_migration_help_says_what_happens_to_local_ai(self):
        from pathlib import Path

        from django.conf import settings

        aide = (Path(settings.BASE_DIR) / "docs" / "aide" / "changer-d-ordinateur.md").read_text(encoding="utf-8")
        self.assertIn("la nouvelle l'a aussi : l'import l'active", aide)
        self.assertIn("« Activer l'IA locale »", aide)
        self.assertIn("« Exporter » peut les emporter", aide)


class RestaurationTraceTests(TransactionTestCase):
    """2.0.4-rc4 (R18) : une restauration laisse une trace datée dans la base restaurée (journal d'audit)."""

    def test_restore_leaves_a_dated_trace(self):
        from django.db import connection

        from apps.backups.services import ACTION_RESTAURATION, create_backup, derniere_restauration, restore_backup
        from apps.core.models import AuditLog

        self.assertIsNone(derniere_restauration())
        job = create_backup("db")
        self.assertEqual(job.status, "done", job.message)
        connection.close()
        restore_backup(job.path, restore_files=False)
        trace = AuditLog.objects.get(action=ACTION_RESTAURATION)
        self.assertIsNone(trace.user)
        self.assertEqual(trace.summary, f"Sauvegarde restaurée : {Path(job.path).name}")
        self.assertEqual(derniere_restauration(), trace.created_at)


class HistoriqueAvantRestaurationTests(AppTestCase):
    """2.0.4-rc4 (R18, recette du 08/12) : sur l'installation importée d'un autre ordinateur, « Installations récentes »
    montrait « Modèle qwen3:4b installé » (tâche faite sous Windows, reprise par la sauvegarde), alors que le modèle
    n'était pas encore sur cet ordinateur."""

    MENTION = "Avant la restauration du 08/12/2026 : faite sur l'installation d'origine de la sauvegarde"

    def tache(self, quand):
        from apps.translation.models import TranslationJob

        job = TranslationJob.objects.create(kind="package", engine="argos", status="done", user=self.admin,
                                            scope_label="IA locale : téléchargement du modèle modele-fictif:4b")
        TranslationJob.objects.filter(pk=job.pk).update(created_at=quand)
        return job

    def test_older_jobs_are_marked(self):
        from datetime import datetime, timezone as tz

        from apps.backups.services import ACTION_RESTAURATION
        from apps.core.audit import log_action
        from apps.core.models import AuditLog

        self.tache(datetime(2026, 11, 16, 12, 9, tzinfo=tz.utc))
        page = self.client.get("/traduction/moteurs/locaux/").content.decode()
        self.assertNotIn("Avant la restauration", page, "jamais sans restauration")
        trace = log_action(None, ACTION_RESTAURATION, summary="Sauvegarde restaurée : sauvegarde-fictive.tar")
        AuditLog.objects.filter(pk=trace.pk).update(created_at=datetime(2026, 12, 8, 6, 30, tzinfo=tz.utc))
        self.tache(datetime(2026, 12, 8, 6, 52, tzinfo=tz.utc))
        page = self.client.get("/traduction/moteurs/locaux/").content.decode()
        self.assertEqual(page.count(self.MENTION), 1, "seule la tâche d'avant la restauration est marquée")
