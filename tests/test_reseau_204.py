"""2.0.4 (lot 2) : mode « réseau local » — relais HTTPS Caddy et réglage JED_RESEAU (décision A du 02/12).

Données et jetons fictifs uniquement.
"""
import json
import os
import shutil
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


# --- 2.0.4, lot 2b : menu Linux et verifier-j-ed.ps1 (faux docker, adresses et réseaux fictifs) ---------------

from . import test_linux_203 as l203  # noqa: E402  (module importé, pas ses classes : leurs tests ne tournent qu'une fois)


class MenuReseauTests(l203.LinuxTestCase):
    """Opérations de maintenance → 7 : montrer J-ed sur le réseau local, revenir au mode local, autre installation."""

    liste = l203.MenuTests.liste
    ajouter = l203.MenuTests.ajouter

    def setUp(self):
        super().setUp()
        self.install = self.make_install("jed-essai-2.0.4", "jed-essai", port=8001, version="2.0.4")
        self.ajouter(self.install)

    def menu(self, *reponses, **env):
        env.setdefault("fake_compose_ls", "[]")
        env.setdefault("FAKE_ACTUEL", str(self.install))
        env.setdefault("JED_ESSAI_NOM_ORDINATEUR", "pc-salon")
        env.setdefault("JED_ESSAI_ADRESSES_IP", "192.168.1.20=eth0;10.0.0.5=wlan0")
        return l203.MenuTests.menu(self, *reponses, **env)

    def env_de(self, d):
        return (d / ".env").read_text(encoding="utf-8")

    def test_open_then_back_to_local_mode(self):
        r = self.menu("10", "7", "2", "o", "", "0", "0")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("7. Montrer J-ed sur le réseau local (ou Revenir au mode local)", self.sortie)
        self.assertIn("[2] 10.0.0.5   (carte « wlan0 »)", self.sortie)
        self.assertIn("OK — J-ed est ouvert au réseau local", self.sortie)
        self.assertIn("https://10.0.0.5:8443", self.sortie)
        self.assertIn("https://pc-salon.local:8443", self.sortie)
        self.assertIn("sudo ufw allow 8443/tcp", self.sortie)
        self.assertIn("son propre compte J-ed", self.sortie)
        env = self.env_de(self.install)
        self.assertIn("JED_RESEAU=true\n", env)
        self.assertIn("JED_RESEAU_SNI=10.0.0.5\n", env)
        self.assertNotIn("192.168.1.20", env, "seule l'adresse choisie est donnée")
        jeton = re.search(r"(?m)^JED_RESEAU_JETON=(.+)$", env).group(1)
        self.assertNotIn(jeton, self.sortie)
        self.assertTrue(list(self.home.rglob("J-ed-certificat-reseau-jed-essai.crt")))
        self.assertTrue(list(self.home.rglob("J-ed-reseau-LISEZ-MOI-jed-essai.html")))
        fin = self.sortie.rsplit("OK — J-ed est ouvert au réseau local", 1)[1]
        self.assertIn("Réseau local : « jed-essai » est ouverte aux autres ordinateurs (https://pc-salon.local:8443).", fin,
                      "rappel à l'accueil")
        self.assertIn("Pour revenir au mode local : 10 (Opérations de maintenance), puis 7.", fin)

        r = self.menu("10", "7", "1", "", "0", "0")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("« jed-essai » est ouverte au réseau local", self.sortie)
        self.assertIn("OK — Mode local", self.sortie)
        self.assertNotIn("JED_RESEAU", self.env_de(self.install))
        self.assertNotIn("est ouverte aux autres ordinateurs", self.sortie.rsplit("OK — Mode local", 1)[1])

    def test_one_installation_at_a_time_and_changed_address(self):
        autre = self.make_install("jed-deux-2.0.4", "jed-deux", port=8002, version="2.0.4")
        self.ajouter(self.install, autre)
        with open(self.install / ".env", "a", encoding="utf-8") as f:
            f.write("JED_RESEAU=true\nCOMPOSE_PROFILES=argos,reseau\nJED_RESEAU_PORT=8443\n"
                    "JED_RESEAU_ADRESSES=https://pc-salon.local:8443, https://192.168.1.99:8443, https://localhost:8443\n"
                    "JED_RESEAU_SNI=192.168.1.99\n")
        avant = self.env_de(autre)
        r = self.menu("10", "7", "1", "n", "", "0", "0", JED_ESSAI_ADRESSES_IP="192.168.1.20=eth0")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("L'adresse 192.168.1.99 a changé : 10, puis 7, pour mettre à jour les adresses.", self.sortie)
        self.assertIn("« jed-essai » est déjà montrée sur le réseau. Un seul port réseau", self.sortie)
        self.assertIn("Annulé : rien n'a changé.", self.sortie)
        self.assertEqual(self.env_de(autre), avant)
        self.assertIn("JED_RESEAU=true", self.env_de(self.install))

        r = self.menu("10", "7", "1", "o", "", "0", "0", JED_ESSAI_ADRESSES_IP="192.168.1.20=eth0")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("J-ed est revenu au mode local", self.sortie)
        self.assertNotIn("JED_RESEAU", self.env_de(self.install))
        self.assertIn("COMPOSE_PROFILES=argos\n", self.env_de(self.install))
        self.assertIn("JED_RESEAU_SNI=192.168.1.20\n", self.env_de(autre))
        self.assertIn("Réseau local : « jed-deux » est ouverte", self.sortie.rsplit("J-ed est ouvert au réseau local", 1)[1])

    def test_update_the_addresses_of_an_open_installation(self):
        with open(self.install / ".env", "a", encoding="utf-8") as f:
            f.write("JED_RESEAU=true\nCOMPOSE_PROFILES=reseau\nJED_RESEAU_PORT=8443\nJED_RESEAU_JETON=" + "j" * 32 + "\n"
                    "JED_RESEAU_ADRESSES=https://192.168.1.99:8443, https://localhost:8443\nJED_RESEAU_SNI=192.168.1.99\n")
        r = self.menu("10", "7", "2", "1", "o", "", "0", "0")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("L'adresse 192.168.1.99 n'est plus celle de cet ordinateur", self.sortie)
        self.assertIn("== Mettre à jour les adresses : « jed-essai »", self.sortie)
        env = self.env_de(self.install)
        self.assertIn("JED_RESEAU_SNI=192.168.1.20\n", env)
        self.assertIn("JED_RESEAU_JETON=" + "j" * 32 + "\n", env, "le jeton est gardé")
        self.assertNotIn("192.168.1.99", env)


class VerificationReseauTests(l203.LinuxTestCase):
    """verifier-j-ed.ps1, chapitre « Docker et conteneurs » : lignes du mode réseau local."""

    verifier = l203.ScriptsLinuxTests.verifier

    def ouvrir_env(self, sni="192.168.1.20", profil=True, actif=True):
        self.make_install("installation", "jed-essai", sauvegardes=str(self.tmp / "sauvegardes"))
        lignes = "JED_RESEAU_PORT=8443\nJED_RESEAU_ADRESSES=https://pc-salon.local:8443, https://192.168.1.20:8443, " \
                 f"https://localhost:8443\nJED_RESEAU_SNI={sni}\n"
        if actif:
            lignes += "JED_RESEAU=true\n"
        lignes += "COMPOSE_PROFILES=argos,reseau\n" if profil else "COMPOSE_PROFILES=argos\n"
        with open(self.tmp / "installation" / ".env", "a", encoding="utf-8") as f:
            f.write(lignes)

    def test_local_mode(self):
        r = self.verifier()
        self.assertIn("[OK] Réseau local : mode local : J-ed n'est joignable que depuis cet ordinateur", r.stdout)
        self.assertNotIn("Pare-feu de Windows", r.stdout)
        r = self.verifier(fake_caddy=1)
        self.assertIn("[À surveiller] Réseau local : le relais (caddy) tourne encore", r.stdout)

    def test_open_with_firewall_rule_missing_and_public_network(self):
        self.ouvrir_env()
        r = self.verifier(fake_caddy=1, JED_ESSAI_ADRESSES_IP="192.168.1.20=Wi-Fi;10.0.0.5=eth0",
                          JED_ESSAI_PAREFEU="absent", JED_ESSAI_PROFILS_RESEAU="Wi-Fi=Public;eth0=Public")
        self.assertIn("[OK] Réseau local : ouvert aux autres ordinateurs : https://pc-salon.local:8443 ou "
                      "https://192.168.1.20:8443", r.stdout)
        self.assertIn("[À surveiller] Pare-feu de Windows : la règle « J-ed – réseau local (port 8443) » manque", r.stdout)
        self.assertIn("[À surveiller] Type de réseau : le réseau « Wi-Fi » est de type « public »", r.stdout)
        self.assertNotIn("« eth0 »", r.stdout, "seule la carte de l'adresse donnée compte")
        self.assertNotIn("[À surveiller] Adresse IP", r.stdout)
        self.assertTrue(any("--connect-to localhost:8443:caddy:8443" in c for c in self.calls()))
        r = self.verifier(fake_caddy=1, JED_ESSAI_ADRESSES_IP="192.168.1.20=Wi-Fi", JED_ESSAI_PAREFEU="present",
                          JED_ESSAI_PROFILS_RESEAU="Wi-Fi=Private")
        self.assertIn("[OK] Pare-feu de Windows : règle « J-ed – réseau local (port 8443) » présente", r.stdout)
        self.assertNotIn("Type de réseau", r.stdout)

    def test_open_but_relay_stopped_or_silent(self):
        self.ouvrir_env()
        r = self.verifier(JED_ESSAI_ADRESSES_IP="192.168.1.20=Wi-Fi")
        self.assertIn("[À surveiller] Réseau local : ouvert dans .env, mais le relais (caddy) est arrêté", r.stdout)
        self.assertIn("docker compose logs --tail 100 caddy", r.stdout)
        r = self.verifier(fake_caddy=1, fake_relais="ko", JED_ESSAI_ADRESSES_IP="192.168.1.20=Wi-Fi")
        self.assertIn("[À surveiller] Réseau local : le relais (caddy) tourne, mais ne répond pas en HTTPS", r.stdout)

    def test_changed_ip_and_half_done_setting(self):
        self.ouvrir_env()
        r = self.verifier(fake_caddy=1, JED_ESSAI_ADRESSES_IP="192.168.1.42=Wi-Fi")
        self.assertIn("[À surveiller] Adresse IP : cet ordinateur n'a plus l'adresse 192.168.1.20", r.stdout)
        self.assertIn("« Mettre à jour les adresses »", r.stdout)
        shutil.rmtree(self.tmp / "installation")
        self.ouvrir_env(actif=False)
        r = self.verifier()
        self.assertIn("[À surveiller] Réseau local : réglage à moitié fait dans .env", r.stdout)
