"""2.0.4-rc3 — remarques de la recette du 07/12 sur la page des moteurs de traduction (R4, R5)."""
import importlib

from django.db import migrations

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
