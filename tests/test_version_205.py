"""2.0.5-rc1 (lot 5) — numéro de version et documents de la version (« pur débutant » : l'entretien)."""
from pathlib import Path

from django.conf import settings
from django.test import SimpleTestCase

ROOT = Path(settings.BASE_DIR)


def read(name):
    return (ROOT / name).read_text(encoding="utf-8")


class Version205Tests(SimpleTestCase):
    def test_version_is_205(self):
        self.assertEqual(read("VERSION").strip(), "2.0.5")
        self.assertEqual(settings.APP_VERSION, "2.0.5")
        compose = read("docker-compose.yml")
        self.assertIn("image: japon-explorateur:2.0.5", compose)
        self.assertIn("image: japon-explorateur-argos:2.0.5", compose)

    def test_changelog_and_history_describe_205_first(self):
        changelog = read("CHANGELOG.md")
        self.assertLess(changelog.index("## 2.0.5"), changelog.index("## 2.0.4"), "la 2.0.5 en tête")
        history = read("docs/aide/historique-des-versions.md")
        self.assertLess(history.index("## Version 2.0.5"), history.index("## Version 2.0.4"))
        v205 = history[history.index("## Version 2.0.5"):history.index("## Version 2.0.4")]
        for mot in ("Sauvegarde automatique", "Place occupée", "Faire du ménage", "IA locale", "Désinstaller",
                    "SUPPRIMER", "version plus ancienne", "Démarrer avec l'ordinateur"):
            self.assertIn(mot, v205)
        self.assertIn("Aucune\nmigration de la base", changelog[:changelog.index("## 2.0.4")])

    def test_readme(self):
        readme = read("README.md")
        self.assertIn("**Version 2.0.5", readme)
        self.assertIn("**2.0.4** du 8 décembre 2026", readme)
        for texte in ("Place occupée", "Faire du ménage", "IA locale : ajouter ou retirer", "Désinstaller…"):
            self.assertIn(texte, readme)

    def test_help_pages_of_the_version_exist(self):
        for page in ("place-occupee.md", "faire-du-menage.md", "demarrer-avec-l-ordinateur.md", "desinstaller.md"):
            self.assertTrue((ROOT / "docs" / "aide" / page).is_file(), page)


class EssaisDepuis204Tests(SimpleTestCase):
    """2.0.5-rc1 : Essais Docker depuis la 2.0.4 publiée, mise à jour par le menu (la version de l'utilisateur)."""

    def test_workflow_has_the_204_scenarios(self):
        flux = read(".github/workflows/essais-docker.yml")
        bloc = flux[flux.index("fichier: ubuntu-26.04-depuis-2.0.4-proxy-ubuntu"):]
        bloc = bloc[:bloc.index("\n\n")]
        self.assertIn("scenario: depuis-2.0.4", bloc)
        self.assertIn("ubuntu: true", bloc)                 # proxy des réglages d'Ubuntu, comme sur la machine réelle
        for ancienne in ("2.0.2", "2.0.3", "2.0.4"):        # D5 : leurs sauvegardes restaurées dans la 2.0.5
            self.assertIn(f"scenario: depuis-{ancienne}", flux)

    def test_tool_accepts_the_three_published_versions(self):
        source = (ROOT / "tests" / "outils" / "essai-docker.ps1").read_bytes().decode("utf-8-sig")
        self.assertIn("[ValidateSet('complet', 'depuis-2.0.2', 'depuis-2.0.3', 'depuis-2.0.4')]", source)
