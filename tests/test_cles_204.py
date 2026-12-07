"""2.0.4 (lot 1) : clés d'API « à ressaisir » après une restauration sur une autre installation.

Clés d'API et clés de chiffrement fictives uniquement. Aucune clé n'est jamais affichée : les tests le vérifient.
"""
import io
import json
import tarfile
from pathlib import Path
from unittest import mock

from cryptography.fernet import Fernet
from django.conf import settings
from django.core.management import call_command
from django.db import connection
from django.test import TransactionTestCase, override_settings

from apps.accounts.models import User
from apps.ai import cles
from apps.ai.models import AIProviderCredential
from apps.backups.services import create_backup, restore_backup
from apps.notifications.models import Notification
from apps.translation.models import EngineSetting

from .helpers import TMP, AppTestCase

ROOT = Path(settings.BASE_DIR)
#: clé de chiffrement des tests (helpers.AppTestCase) et clé d'une « autre installation », fictives
LOCALE = "0cVdN3wJ3LPWRYZaWXkkGKs3MQs8Z1Ev3YyqHw2pTqU="
AUTRE = "8mk6KDqvYsDNh4au_5tJQ0pyDuAIt0RlDn5At8DqP7E="
TROISIEME = "-A_uCc994wA-JU4RUohg6XHHRD0M6pU7fDKaNhdeKWk="
CLE_IA = "sk-fictif-cles204-0123456789"
CLE_DEEPL = "deepl-fictif-cles204:fx"


def chiffre(secret, cle):
    return Fernet(cle.encode()).encrypt(secret.encode()).decode()


class EtatTests(AppTestCase):
    def test_a_ressaisir_is_neither_configured_nor_proposed(self):
        cred = AIProviderCredential.objects.create(user=self.researcher, provider="openai", status="a_ressaisir",
                                                   encrypted_key=chiffre(CLE_IA, AUTRE))
        setting = EngineSetting.objects.create(user=self.researcher, engine="deepl", plan="free",
                                               status="a_ressaisir", encrypted_key=chiffre(CLE_DEEPL, AUTRE))
        self.assertFalse(cred.is_configured)
        self.assertFalse(setting.has_key)
        self.assertEqual(cred.get_status_display(), "À ressaisir")
        from apps.ai.services import configured_providers

        self.assertNotIn("openai", [c.provider for c in configured_providers(self.researcher)])
        from apps.translation.engines.registry import get_engine

        st = get_engine("deepl", self.researcher).status()
        self.assertFalse(st.usable)
        self.assertEqual(st.label, "À ressaisir")

    def test_migrations_only_change_lists_of_choices(self):
        """D5 : « ni table ni donnée modifiée » ; les trois migrations n'ont que des AlterField (aucun SQL)."""
        for chemin in ("apps/ai/migrations/0005_etat_a_ressaisir.py",
                       "apps/translation/migrations/0007_etat_a_ressaisir.py",
                       "apps/notifications/migrations/0002_type_cles_api.py"):
            texte = (ROOT / chemin).read_text(encoding="utf-8")
            operations = texte.split("operations = [", 1)[1]
            self.assertIn("migrations.AlterField(", operations, chemin)
            for interdit in ("AddField", "RemoveField", "RunSQL", "RunPython", "CreateModel", "DeleteModel"):
                self.assertNotIn(interdit, operations, chemin)
        out = io.StringIO()
        call_command("sqlmigrate", "ai", "0005", stdout=out)
        call_command("sqlmigrate", "translation", "0007", stdout=out)
        call_command("sqlmigrate", "notifications", "0002", stdout=out)
        self.assertNotIn("ALTER TABLE", out.getvalue().upper())
        self.assertNotIn("UPDATE ", out.getvalue().upper())


class ControleTests(AppTestCase):
    def setUp(self):
        super().setUp()
        self.ia = AIProviderCredential.objects.create(user=self.researcher, provider="openai", status="ok",
                                                      encrypted_key=chiffre(CLE_IA, AUTRE))
        self.deepl = EngineSetting.objects.create(user=self.researcher, engine="deepl", plan="free", status="untested",
                                                  encrypted_key=chiffre(CLE_DEEPL, AUTRE))
        self.locale = AIProviderCredential.objects.create(user=self.admin, provider="anthropic", status="ok",
                                                          encrypted_key=chiffre("sk-ant-fictif-lisible", LOCALE))
        AIProviderCredential.objects.create(user=self.admin, provider="gemini", status="revoked", encrypted_key="")

    def test_unreadable_keys_are_marked_never_erased_and_owner_notified_once(self):
        avant = AIProviderCredential.objects.get(pk=self.ia.pk).encrypted_key
        r = cles.verifier_et_marquer()
        self.assertEqual(len(r.marquees), 2)
        self.ia.refresh_from_db()
        self.deepl.refresh_from_db()
        self.locale.refresh_from_db()
        self.assertEqual((self.ia.status, self.deepl.status, self.locale.status), ("a_ressaisir", "a_ressaisir", "ok"))
        self.assertEqual(self.ia.encrypted_key, avant, "jamais effacée")
        notes = Notification.objects.filter(event_type="api_keys")
        self.assertEqual(notes.count(), 1, "une notification par titulaire")
        note = notes.get()
        self.assertEqual(note.recipient, self.researcher)
        self.assertIn("DeepL", note.title)
        self.assertIn("OpenAI", note.title)
        self.assertIn("ne réaffiche jamais", note.body)
        for secret in (CLE_IA, CLE_DEEPL, AUTRE, LOCALE):
            self.assertNotIn(secret, note.title + note.body)
        self.assertFalse(Notification.objects.filter(recipient=self.admin, event_type="api_keys").exists())
        # Au redémarrage suivant : rien de nouveau, personne n'est prévenu deux fois (même si la note a été lue).
        notes.update(read_at="2026-12-02T12:00:00Z")
        r = cles.verifier_et_marquer()
        self.assertEqual((len(r.marquees), r.notifies), (0, 0))
        self.assertEqual(Notification.objects.filter(event_type="api_keys").count(), 1)

    def test_keys_become_usable_again_when_the_old_encryption_key_is_copied(self):
        cles.verifier_et_marquer()
        with override_settings(AI_KEYS_ENCRYPTION_KEY=AUTRE):
            r = cles.verifier_et_marquer()
        self.assertEqual(len(r.retablies), 2)
        self.ia.refresh_from_db()
        self.deepl.refresh_from_db()
        self.assertEqual((self.ia.status, self.deepl.status), ("untested", "untested"))
        self.assertTrue(self.ia.is_configured)
        # …et la clé lisible avec l'ancienne clé passe à « à ressaisir » à son tour (elle n'est jamais effacée).
        self.locale.refresh_from_db()
        self.assertEqual(self.locale.status, "a_ressaisir")

    def test_nothing_changes_without_a_valid_local_encryption_key(self):
        for valeur in ("", "pas-une-cle"):
            with override_settings(AI_KEYS_ENCRYPTION_KEY=valeur):
                r = cles.verifier_et_marquer()
            self.assertTrue(r.bilan.cle_absente)
            self.assertEqual(r.marquees, [])
        self.assertEqual(AIProviderCredential.objects.filter(status="a_ressaisir").count(), 0)

    def test_startup_command_marks_and_counting_mode_changes_nothing(self):
        out = io.StringIO()
        call_command("verifier_cles_api", "--compter", "--json", stdout=out)
        compte = json.loads(out.getvalue())
        self.assertEqual((compte["total"], compte["illisibles"], compte["a_ressaisir"]), (3, 2, 0))
        self.assertEqual(AIProviderCredential.objects.filter(status="a_ressaisir").count(), 0)
        out = io.StringIO()
        call_command("verifier_cles_api", stdout=out)
        self.assertIn("2 marquée(s) « à ressaisir » (1 utilisateur(s) prévenu(s))", out.getvalue())
        for secret in (CLE_IA, CLE_DEEPL, AUTRE, LOCALE):
            self.assertNotIn(secret, out.getvalue())

    def test_entrypoint_runs_the_check_after_migrations_without_blocking_startup(self):
        texte = (ROOT / "docker/entrypoint.sh").read_text(encoding="utf-8")
        migrate = texte.index("python manage.py migrate --noinput")
        controle = texte.index("python manage.py verifier_cles_api ||")
        self.assertLess(migrate, controle)
        self.assertIn("J-ed démarre quand même", texte)

    def test_trial_of_candidate_keys_reads_stdin_and_shows_no_key(self):
        out = io.StringIO()
        with mock.patch("sys.stdin", io.StringIO(f"{TROISIEME}\n{AUTRE}\npas-une-cle\n\n")):
            call_command("essayer_cle_chiffrement", stdout=out)
        lignes = out.getvalue().splitlines()
        self.assertEqual(lignes, ["JED-CLE-CANDIDATE 0 0 3", "JED-CLE-CANDIDATE 1 2 3", "JED-CLE-CANDIDATE 2 0 3"])
        self.assertEqual(AIProviderCredential.objects.filter(status="a_ressaisir").count(), 0, "rien n'est modifié")

    def test_installation_state_and_verification_count_keys_to_reenter(self):
        from apps.core import health

        c = health.check_keys()
        self.assertEqual(c.level, health.WARNING, "à surveiller, jamais « problème »")
        self.assertIn("2 clé(s) d'API à ressaisir", c.summary)
        self.assertIn("AI_KEYS_ENCRYPTION_KEY", " ".join(c.details))
        self.assertEqual(AIProviderCredential.objects.filter(status="a_ressaisir").count(), 0, "lecture seule")
        cles.verifier_et_marquer()
        c = health.check_keys()
        self.assertIn("2 clé(s) d'API à ressaisir", c.summary)
        self.assertIn("à ressaisir", " ".join(c.details))

    def test_test_button_never_overwrites_the_state(self):
        cles.verifier_et_marquer()
        self.client.force_login(self.researcher)
        r = self.client.post("/ia/fournisseurs/openai/", {"action": "test"}, follow=True)
        self.assertContains(r, "ne peut pas être relue sur cette installation")
        self.ia.refresh_from_db()
        self.assertEqual(self.ia.status, "a_ressaisir")
        r = self.client.post("/traduction/moteurs/deepl/", {"action": "test"}, follow=True)
        self.deepl.refresh_from_db()
        self.assertEqual(self.deepl.status, "a_ressaisir")

    def test_settings_pages_show_a_ressaisir_and_saving_a_new_key_clears_it(self):
        cles.verifier_et_marquer()
        self.client.force_login(self.researcher)
        page = self.client.get("/ia/fournisseurs/").content.decode()
        self.assertIn("À ressaisir", page)
        self.assertIn("Ressaisir la clé", page)
        self.assertIn("Gardez une copie de vos clés d'API en lieu sûr", page)
        page = self.client.get("/traduction/moteurs/").content.decode()
        self.assertIn("À ressaisir", page)
        self.assertIn("Gardez une copie de vos clés d'API en lieu sûr", page)
        self.assertNotIn(CLE_IA, page)
        r = self.client.post("/ia/fournisseurs/openai/", {"action": "save", "api_key": "sk-fictif-nouvelle-01234"},
                             follow=True)
        self.assertContains(r, "Gardez-en une copie en lieu sûr")
        self.ia.refresh_from_db()
        self.assertEqual(self.ia.status, "untested")
        self.assertTrue(self.ia.is_configured)

    def test_saving_an_engine_key_reminds_to_keep_a_copy(self):
        self.client.force_login(self.researcher)
        r = self.client.post("/traduction/moteurs/deepl/", {"action": "save", "api_key": "deepl-fictif-autre:fx",
                                                             "plan": "free", "enabled": "on"}, follow=True)
        self.assertContains(r, "Gardez-en une copie en lieu sûr")

    def test_notification_type_is_always_delivered(self):
        from apps.notifications.models import CONFIGURABLE

        self.assertNotIn("api_keys", CONFIGURABLE, "seul le titulaire peut ressaisir : jamais désactivable")

    def test_restoration_sentences(self):
        bilan = cles.analyser()
        texte = " ".join(cles.phrases_restauration(bilan, marquees=False))
        self.assertIn("2 clé(s) sur 3 ne sont pas lisibles ici", texte)
        self.assertIn("« Arrêter » puis « Démarrer »", texte)
        self.assertIn("seront marquées « à ressaisir » au redémarrage", texte)
        with override_settings(AI_KEYS_ENCRYPTION_KEY=LOCALE):
            AIProviderCredential.objects.exclude(pk=self.locale.pk).delete()
            EngineSetting.objects.all().delete()
            self.assertIn("toutes lisibles", " ".join(cles.phrases_restauration(cles.analyser(), marquees=False)))


class ManifesteTests(AppTestCase):
    def test_backup_manifest_has_the_fingerprint_never_the_key(self):
        with mock.patch("apps.backups.services.shutil.which", return_value=None):
            job = create_backup("db", user=self.admin)
        self.assertEqual(job.status, "done", job.message)
        with tarfile.open(job.path) as tar:
            manifeste = json.loads(tar.extractfile("manifest.json").read().decode("utf-8"))
        self.assertEqual(manifeste["cle_chiffrement_empreinte"], cles.empreinte(LOCALE))
        self.assertEqual(len(manifeste["cle_chiffrement_empreinte"]), 16)
        self.assertNotIn(LOCALE, json.dumps(manifeste))


@override_settings(MEDIA_ROOT=TMP + "/files-cles204", BACKUP_DIR=Path(TMP) / "backups-cles204",
                   AI_KEYS_ENCRYPTION_KEY=AUTRE)
class RestaurationAilleursTests(TransactionTestCase):
    """Restauration réelle (pg_restore) d'une sauvegarde « faite ailleurs » : sa clé de chiffrement est AUTRE, celle
    de l'installation où l'on restaure est LOCALE."""

    def setUp(self):
        self.titulaire = User.objects.create_user("chercheur-cles", password="motdepasse-solide-9", role="researcher")
        AIProviderCredential.objects.create(user=self.titulaire, provider="openai", status="ok",
                                            encrypted_key=chiffre(CLE_IA, AUTRE))
        self.job = create_backup("db")
        self.assertEqual(self.job.status, "done", self.job.message)

    def restaurer(self, **kw):
        connection.close()
        with override_settings(AI_KEYS_ENCRYPTION_KEY=LOCALE):
            return restore_backup(self.job.path, restore_files=False, **kw)

    def test_command_path_reports_without_marking_so_the_assistant_can_take_over_the_key(self):
        log = self.restaurer()
        texte = " ".join(log)
        self.assertIn("1 clé(s) sur 1 ne sont pas lisibles ici", texte)
        self.assertEqual(AIProviderCredential.objects.get().status, "ok", "marquée seulement au redémarrage")
        self.assertFalse(Notification.objects.filter(event_type="api_keys").exists(), "personne prévenu pour rien")
        self.assertNotIn(CLE_IA, texte)

    def test_backups_page_path_marks_and_notifies(self):
        log = self.restaurer(marquer_cles=True)
        self.assertIn("chaque utilisateur concerné est prévenu", " ".join(log))
        self.assertEqual(AIProviderCredential.objects.get().status, "a_ressaisir")
        self.assertEqual(Notification.objects.filter(event_type="api_keys",
                                                     recipient__username="chercheur-cles").count(), 1)

    def test_restore_command_writes_the_marker_read_by_the_assistant(self):
        connection.close()
        out = io.StringIO()
        with override_settings(AI_KEYS_ENCRYPTION_KEY=LOCALE):
            call_command("restore_backup", self.job.path, "--yes", "--sans-securite", "--db-only", stdout=out)
        self.assertIn("JED-CLES total=1 illisibles=1", out.getvalue())
        self.assertNotIn("Pensez à réintroduire", out.getvalue())
        self.assertNotIn(CLE_IA, out.getvalue())

    def test_a_failing_key_check_never_fails_the_restoration(self):
        with mock.patch("apps.ai.cles.analyser", side_effect=RuntimeError("base pas encore mise à niveau")):
            log = self.restaurer()
        self.assertIn("Clés d'API : contrôle fait au prochain démarrage de J-ed.", log)


class PageMoteursTests(AppTestCase):
    def test_online_engines_are_not_presented_as_local(self):
        """Défaut trouvé en 2.0.3 pendant le lot 1 : DeepL et Google étaient décrits comme « Moteur local »."""
        self.client.force_login(self.researcher)
        page = self.client.get("/traduction/moteurs/").content.decode()
        for code in ("deepl", "google_basic"):
            carte = page.split(f'id="moteur-{code}"', 1)[1].split('id="moteur-', 1)[0]
            self.assertIn("Service en ligne : le texte est envoyé au fournisseur", carte, code)
            self.assertNotIn("aucun texte ne quitte votre ordinateur", carte, code)
        carte = page.split('id="moteur-argos"', 1)[1].split('id="moteur-', 1)[0]
        self.assertIn("Moteur local : aucun texte ne quitte votre ordinateur", carte)

    def test_ai_table_and_test_button_for_a_key_to_reenter(self):
        AIProviderCredential.objects.create(user=self.researcher, provider="openai", status="a_ressaisir",
                                            encrypted_key=chiffre(CLE_IA, AUTRE))
        EngineSetting.objects.create(user=self.researcher, engine="deepl", plan="free", status="a_ressaisir",
                                     encrypted_key=chiffre(CLE_DEEPL, AUTRE))
        from apps.translation.models import TranslationPreference

        TranslationPreference.objects.update_or_create(user=self.researcher, defaults={
            "default_engine": "ai", "default_ai_provider": "openai", "default_ai_model": "gpt-fictif"})
        self.client.force_login(self.researcher)
        page = self.client.get("/traduction/moteurs/").content.decode()
        carte = page.split('id="moteur-deepl"', 1)[1].split('id="moteur-', 1)[0]
        self.assertNotIn('value="test"', carte, "pas de bouton « Tester » pour une clé illisible")
        self.assertIn("Effacer la clé", carte)
        from apps.translation.engines.registry import get_engine

        st = get_engine("ai", self.researcher, ai_provider="openai", ai_model="gpt-fictif").status()
        self.assertEqual(st.label, "À ressaisir")


class IaLocaleSansCleTests(AppTestCase):
    """2.0.4-rc2 (recette du 07/12, Windows et Ubuntu) : l'IA locale (Ollama) n'a pas de clé ; son marqueur en clair
    passait « à ressaisir » à la mise à jour en 2.0.4-rc1, son titulaire était prévenu à tort, et l'IA locale devenait
    inutilisable (« fournisseur non configuré »)."""

    def test_local_ai_is_never_counted_marked_or_notified(self):
        from apps.ai.local import NO_KEY, credential_for
        from apps.ai.services import configured_providers

        cred = credential_for(self.admin)
        self.assertEqual(cred.encrypted_key, NO_KEY)
        bilan = cles.analyser()
        self.assertEqual(bilan.total, 0, "pas une clé d'API")
        r = cles.verifier_et_marquer()
        cred.refresh_from_db()
        self.assertEqual(cred.status, "ok")
        self.assertEqual((len(r.marquees), r.notifies), (0, 0))
        self.assertFalse(Notification.objects.filter(event_type="api_keys").exists())
        self.assertIn("ollama", [c.provider for c in configured_providers(self.admin)])
        self.assertNotIn(self.admin, cles.comptes_avec_cles(), "« Prévenir » ne compte pas l'IA locale")

    def test_access_marked_by_the_rc1_is_repaired_without_notification(self):
        from apps.ai.local import NO_KEY
        from apps.ai.services import configured_providers

        cred = AIProviderCredential.objects.create(user=self.researcher, provider="ollama", status="a_ressaisir",
                                                   encrypted_key=NO_KEY)
        self.assertNotIn("ollama", [c.provider for c in configured_providers(self.researcher)])
        r = cles.verifier_et_marquer()
        cred.refresh_from_db()
        self.assertEqual(cred.status, "ok")
        self.assertEqual(r.ia_locale_reparee, 1)
        self.assertFalse(Notification.objects.filter(event_type="api_keys").exists())
        self.assertIn("ollama", [c.provider for c in configured_providers(self.researcher)])

    def test_repaired_even_without_encryption_key_and_on_use(self):
        from apps.ai.local import NO_KEY, credential_for

        cred = AIProviderCredential.objects.create(user=self.researcher, provider="ollama", status="a_ressaisir",
                                                   encrypted_key=NO_KEY)
        with override_settings(AI_KEYS_ENCRYPTION_KEY=""):
            cles.verifier_et_marquer()
        cred.refresh_from_db()
        self.assertEqual(cred.status, "ok")
        cred.status = "a_ressaisir"
        cred.save(update_fields=["status"])
        self.assertEqual(credential_for(self.researcher).status, "ok")
        cred.refresh_from_db()
        self.assertEqual(cred.status, "ok")

    def test_other_keys_of_the_same_account_are_still_checked(self):
        from apps.ai.local import credential_for

        credential_for(self.researcher)
        ia = AIProviderCredential.objects.create(user=self.researcher, provider="openai", status="ok",
                                                 encrypted_key=chiffre(CLE_IA, AUTRE))
        r = cles.verifier_et_marquer()
        self.assertEqual([c.pk for c in r.marquees], [ia.pk])
        note = Notification.objects.get(event_type="api_keys")
        self.assertIn("OpenAI", note.title)
        self.assertNotIn("Ollama", note.title)
