"""2.0.4 (lot 4) — numéro de version et documents de la version (réseau local, sessions, migration)."""
from pathlib import Path

from django.conf import settings
from django.test import SimpleTestCase

ROOT = Path(settings.BASE_DIR)


def read(name):
    return (ROOT / name).read_text(encoding="utf-8")


class Version204Tests(SimpleTestCase):
    def test_version_is_204(self):
        self.assertEqual(read("VERSION").strip(), "2.0.4")
        self.assertEqual(settings.APP_VERSION, "2.0.4")
        compose = read("docker-compose.yml")
        self.assertIn("image: japon-explorateur:2.0.4", compose)
        self.assertIn("image: japon-explorateur-argos:2.0.4", compose)

    def test_changelog_and_history_describe_204_first(self):
        changelog = read("CHANGELOG.md")
        self.assertLess(changelog.index("## 2.0.4"), changelog.index("## 2.0.3"), "la 2.0.4 en tête")
        history = read("docs/aide/historique-des-versions.md")
        self.assertLess(history.index("## Version 2.0.4"), history.index("## Version 2.0.3"))
        for text in (changelog, history):
            for mot in ("réseau local", "session", "Exporter", "Importer", "à ressaisir"):
                self.assertIn(mot, text)

    def test_whats_new_warns_about_a_second_browser(self):
        """Accord de l'utilisateur du 02/12 (D10) : « Quoi de neuf » dit qu'un deuxième navigateur du même
        ordinateur ferme la session du premier, et comment l'éviter."""
        history = read("docs/aide/historique-des-versions.md")
        v204 = history[history.index("## Version 2.0.4"):history.index("## Version 2.0.3")]
        self.assertIn("deuxième navigateur", v204)
        self.assertIn("ferme la session du premier", v204)
        self.assertIn("plusieurs sessions", v204)
        self.assertIn("Jamais sur l'ordinateur où\n  J-ed est installé", v204)   # décision du 02/12 : postes clients seulement

    def test_readme(self):
        readme = read("README.md")
        self.assertIn("**Version 2.0.4", readme)
        for texte in ("Montrer J-ed depuis un autre PC", "Passer J-ed sur un autre ordinateur",
                      "Exporter / Importer l'installation"):
            self.assertIn(texte, readme)

    def test_help_pages_named_in_the_history_exist(self):
        for page in ("montrer-j-ed-sur-le-reseau.md", "changer-d-ordinateur.md", "sessions-ouvertes.md"):
            self.assertTrue((ROOT / "docs" / "aide" / page).is_file(), page)


class EssaisDepuis203Tests(SimpleTestCase):
    """2.0.4 (lot 4) : Essais Docker depuis la 2.0.3 publiée, mise à jour par le menu (le chemin de l'utilisateur)."""

    def test_workflow_has_the_203_scenarios(self):
        flux = read(".github/workflows/essais-docker.yml")
        self.assertIn("scenario: depuis-2.0.3", flux)
        bloc = flux[flux.index("fichier: ubuntu-26.04-depuis-2.0.3-proxy-ubuntu"):]
        bloc = bloc[:bloc.index("\n\n")]
        self.assertIn("scenario: depuis-2.0.3", bloc)
        self.assertIn("ubuntu: true", bloc)                 # proxy des réglages d'Ubuntu, comme sur la machine réelle
        self.assertIn("scenario: depuis-2.0.2", flux)       # la 2.0.2 reste essayée

    def test_tool_accepts_both_published_versions(self):
        source = (ROOT / "tests" / "outils" / "essai-docker.ps1").read_bytes().decode("utf-8-sig")
        self.assertIn("[ValidateSet('complet', 'depuis-2.0.2', 'depuis-2.0.3')]", source)
        self.assertIn("$Ancienne = $Scenario.Substring('depuis-'.Length)", source)
        # Le proxy « exporté » ne sert qu'à la 2.0.2, qui ne le donnait pas à la commande docker.
        self.assertIn("if ($Proxy -and $Ancienne -eq '2.0.2')", source)
        self.assertIn("'JED_SYSTEME=linux'", source)


class ProxyDeLAutreOrdinateurTests(SimpleTestCase):
    """2.0.4-rc1 : le mode d'emploi du réseau et l'aide parlent du proxy de l'autre ordinateur (cas de la recette :
    machines derrière le proxy d'un réseau d'entreprise)."""

    def test_guide_and_help_explain_proxy_exceptions(self):
        module = (ROOT / "assistant" / "AssistantJed.psm1").read_text(encoding="utf-8-sig")
        lisez = module[module.index("function New-LisezMoiReseauJed"):]
        lisez = lisez[:lisez.index("\nfunction ")]
        aide = read("docs/aide/montrer-j-ed-sur-le-reseau.md")
        for texte in (lisez, aide):
            self.assertIn("proxy", texte)
            self.assertIn("192.168.1.20;*.local", texte)
            self.assertIn("Pas de proxy pour", texte)
            self.assertIn("Hôtes à ignorer", texte)
        self.assertIn("## Si l'autre ordinateur passe par un proxy", aide)
