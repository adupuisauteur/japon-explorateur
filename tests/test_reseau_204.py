"""2.0.4 (lot 2) : mode « réseau local » — relais HTTPS Caddy et réglage JED_RESEAU (décision A du 02/12).

Données et jetons fictifs uniquement.
"""
import os
import re
import subprocess
import sys
from pathlib import Path

from django.conf import settings
from django.test import RequestFactory, SimpleTestCase, override_settings

from apps.core.middleware import ReseauLocalMiddleware
from config.reseau import adresses, hotes_et_origines

from .helpers import AppTestCase

ROOT = Path(settings.BASE_DIR)
JETON = "jeton-fictif-reseau-0123456789abcdef"
ADRESSES = "https://pc-salon.local:8443, https://192.168.1.20:8443, https://localhost:8443"
FORT = "x7!" + "k" * 30 + "Qz9-" + "p" * 20


class AdressesTests(SimpleTestCase):
    def test_hosts_and_origins_from_the_env_value(self):
        hotes, origines = hotes_et_origines(ADRESSES)
        self.assertEqual(hotes, ["pc-salon.local", "192.168.1.20", "localhost"])
        self.assertEqual(origines, ["https://pc-salon.local:8443", "https://192.168.1.20:8443",
                                    "https://localhost:8443"])

    def test_bad_or_plain_http_addresses_are_ignored(self):
        hotes, origines = hotes_et_origines("http://pc:8000, pas-une-adresse, https://[fd00::5]:8443, ,https://pc:8443")
        self.assertEqual(hotes, ["[fd00::5]", "pc"])
        self.assertEqual(origines, ["https://[fd00::5]:8443", "https://pc:8443"])
        self.assertEqual(adresses("https://a:1,https://a:1 https://b:2"), ["https://a:1", "https://b:2"])


@override_settings(JED_RESEAU=True, JED_RESEAU_JETON=JETON)
class FiltreTests(SimpleTestCase):
    def passer(self, **meta):
        from django.http import HttpResponse

        vu = {}

        def vue(request):
            vu["reseau"], vu["securise"] = request.jed_reseau, request.is_secure()
            vu["adresse"], vu["jeton"] = request.jed_adresse_reseau, request.META.get("HTTP_X_JED_RESEAU")
            r = HttpResponse("ok")
            r.set_cookie("sessionid", "fictif")
            return r

        requete = RequestFactory().get("/", **meta)
        reponse = ReseauLocalMiddleware(vue)(requete)
        return vu, reponse

    def test_request_through_caddy_is_https_from_the_network_with_secure_cookies(self):
        vu, r = self.passer(HTTP_X_JED_RESEAU=JETON, HTTP_X_FORWARDED_PROTO="https",
                            HTTP_X_FORWARDED_FOR="192.168.1.31")
        self.assertEqual((vu["reseau"], vu["securise"], vu["adresse"]), (True, True, "192.168.1.31"))
        self.assertIsNone(vu["jeton"], "le jeton est retiré avant tout le reste")
        self.assertTrue(r.cookies["sessionid"]["secure"])

    def test_local_request_is_unchanged(self):
        vu, r = self.passer()
        self.assertEqual((vu["reseau"], vu["securise"]), (False, False))
        self.assertFalse(r.cookies["sessionid"]["secure"], "http://localhost doit rester utilisable")

    def test_forged_headers_without_the_right_token_change_nothing(self):
        for meta in ({"HTTP_X_FORWARDED_PROTO": "https"},
                     {"HTTP_X_JED_RESEAU": "mauvais-jeton", "HTTP_X_FORWARDED_PROTO": "https"},
                     {"HTTP_X_JED_RESEAU": "absent", "HTTP_X_FORWARDED_PROTO": "https"}):
            vu, r = self.passer(**meta)
            self.assertEqual((vu["reseau"], vu["securise"]), (False, False), meta)
            self.assertIsNone(vu["jeton"])

    @override_settings(JED_RESEAU=False)
    def test_nothing_happens_when_the_mode_is_closed(self):
        vu, _r = self.passer(HTTP_X_JED_RESEAU=JETON, HTTP_X_FORWARDED_PROTO="https")
        self.assertEqual((vu["reseau"], vu["securise"]), (False, False))


@override_settings(JED_RESEAU=True, JED_RESEAU_JETON=JETON, ALLOWED_HOSTS=["localhost", "testserver", "192.168.1.20"],
                   CSRF_TRUSTED_ORIGINS=["https://192.168.1.20:8443"])
class ParcoursTests(AppTestCase):
    def setUp(self):
        self.client.logout()  # pages vues par une personne pas encore connectée

    def test_login_page_over_the_network_sets_secure_cookies_and_no_hsts_locally(self):
        r = self.client.get("/comptes/connexion/", HTTP_HOST="192.168.1.20:8443", HTTP_X_JED_RESEAU=JETON,
                            HTTP_X_FORWARDED_PROTO="https")
        self.assertEqual(r.status_code, 200)
        self.assertTrue(r.cookies["csrftoken"]["secure"])
        r = self.client.get("/comptes/connexion/")
        self.assertEqual(r.status_code, 200, "pas de redirection vers HTTPS sur l'ordinateur")
        self.assertFalse(r.cookies["csrftoken"]["secure"])
        self.assertNotIn("Strict-Transport-Security", r.headers)

    def test_login_over_the_network_passes_the_https_csrf_checks(self):
        from django.test import Client

        c = Client(enforce_csrf_checks=True)
        net = {"HTTP_HOST": "192.168.1.20:8443", "HTTP_X_JED_RESEAU": JETON, "HTTP_X_FORWARDED_PROTO": "https"}
        page = c.get("/comptes/connexion/", **net)
        jeton_csrf = page.cookies["csrftoken"].value
        r = c.post("/comptes/connexion/", {"username": "chercheur", "password": "motdepasse-solide-9",
                                           "csrfmiddlewaretoken": jeton_csrf},
                   HTTP_ORIGIN="https://192.168.1.20:8443", HTTP_REFERER="https://192.168.1.20:8443/comptes/connexion/",
                   **net)
        self.assertNotEqual(r.status_code, 403, "contrôle CSRF en HTTPS accepté")


class ReglagesTests(SimpleTestCase):
    def _check(self, **env):
        base = {k: v for k, v in os.environ.items()
                if not k.startswith(("DJANGO_", "DATABASE_URL", "SECURE_", "SETUP_", "JED_RESEAU"))}
        base.update(DJANGO_DEBUG="false", DJANGO_SECRET_KEY=FORT, **env)
        return subprocess.run([sys.executable, "manage.py", "check"], cwd=ROOT, env=base,
                              capture_output=True, text=True, timeout=120)

    def test_network_mode_requires_its_token_and_the_setup_token(self):
        r = self._check(JED_RESEAU="true", SETUP_TOKEN="jeton-config-fictif-42")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("JED_RESEAU_JETON", r.stderr)
        r = self._check(JED_RESEAU="true", JED_RESEAU_JETON=JETON)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("SETUP_TOKEN", r.stderr)
        r = self._check(JED_RESEAU="true", JED_RESEAU_JETON=JETON, SETUP_TOKEN="jeton-config-fictif-42",
                        JED_RESEAU_ADRESSES=ADRESSES)
        self.assertEqual(r.returncode, 0, r.stderr[-800:])

    def test_network_mode_never_turns_on_redirect_or_hsts(self):
        texte = (ROOT / "config/settings.py").read_text(encoding="utf-8")
        bloc = texte.split("JED_RESEAU = env.bool", 1)[1].split("if SECURE_HTTPS:", 1)[0]
        for interdit in ("SECURE_SSL_REDIRECT", "SECURE_HSTS_SECONDS", "SESSION_COOKIE_SECURE", "SECURE_PROXY_SSL_HEADER"):
            self.assertNotIn(interdit, bloc)
        self.assertEqual(settings.MIDDLEWARE[0], "apps.core.middleware.ReseauLocalMiddleware")


class CaddyTests(SimpleTestCase):
    def test_caddyfile(self):
        texte = (ROOT / "docker/caddy/Caddyfile").read_text(encoding="utf-8")
        for attendu in ("admin off", "auto_https disable_redirects", "local_certs", "skip_install_trust", "tls internal",
                        "@hors_reseau_prive not remote_ip private_ranges", "abort @hors_reseau_prive",
                        "reverse_proxy web:8000", "header_up X-Jed-Reseau {$JED_RESEAU_JETON:absent}",
                        "{$JED_RESEAU_ADRESSES:https://localhost:8443} {", "default_sni {$JED_RESEAU_SNI:localhost}"):
            self.assertIn(attendu, texte)
        self.assertNotRegex(texte, r"(?m)^\s*(http://|:80\b)")

    def test_compose_service(self):
        texte = (ROOT / "docker-compose.yml").read_text(encoding="utf-8")
        bloc = texte.split("\n  caddy:\n", 1)[1].split("\nvolumes:", 1)[0]
        self.assertIn('profiles: ["reseau"]', bloc)
        self.assertIn("logging: *journaux", bloc)
        self.assertRegex(bloc, r"image: caddy:\$\{CADDY_VERSION:-2\.\d+\}-alpine")
        self.assertIn('- "${JED_RESEAU_PORT:-8443}:${JED_RESEAU_PORT:-8443}"', bloc)
        self.assertIn("./docker/caddy/Caddyfile:/etc/caddy/Caddyfile:ro", bloc)
        self.assertIn("caddy-data:/data", bloc)
        self.assertIn("JED_RESEAU_SNI: ${JED_RESEAU_SNI:-localhost}", bloc)
        self.assertNotIn("env_file", bloc, "Caddy ne reçoit aucun secret de J-ed")
        self.assertRegex(texte, r"(?m)^  caddy-data:$")
        web = texte.split("\n  web:\n", 1)[1].split("\n  worker:", 1)[0]
        self.assertIn('"127.0.0.1:${WEB_PORT:-8000}:8000"', web, "web reste sur la boucle locale")
        self.assertIsNone(re.search(r"(?m)^\s+profiles:.*reseau", texte.split("\n  caddy:\n", 1)[0]),
                          "aucun autre service dans le profil reseau")
