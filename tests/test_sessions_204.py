"""2.0.4 (lot 2 bis) : sessions ouvertes (D9 à D12). Comptes, navigateurs et adresses fictifs.

Deux navigateurs sont simulés par deux clients de test ; « depuis le réseau local » = demande qui porte le jeton
du relais (comme Caddy), avec l'adresse de l'autre ordinateur.
"""
from datetime import timedelta

from django.contrib.sessions.models import Session
from pathlib import Path

from django.test import Client, TransactionTestCase, override_settings
from django.utils import timezone

from apps.accounts.models import ReglageSession, SessionOuverte, User
from apps.accounts.sessions import decrire_navigateur
from apps.core.models import AppSettings

from .helpers import TMP, AppTestCase

JETON = "jeton-fictif-reseau-0123456789abcdef"
FIREFOX = "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:133.0) Gecko/20100101 Firefox/133.0"
EDGE = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 "
        "Safari/537.36 Edg/131.0.0.0")
UBUNTU = "Mozilla/5.0 (X11; Ubuntu; Linux x86_64; rv:133.0) Gecko/20100101 Firefox/133.0"
RESEAU = {"HTTP_HOST": "192.168.1.20:8443", "HTTP_X_JED_RESEAU": JETON, "HTTP_X_FORWARDED_PROTO": "https",
          "HTTP_X_FORWARDED_FOR": "192.168.1.31", "HTTP_USER_AGENT": UBUNTU}
MOT = "motdepasse-solide-2"


@override_settings(JED_RESEAU=True, JED_RESEAU_JETON=JETON, ALLOWED_HOSTS=["localhost", "testserver", "192.168.1.20"],
                   CSRF_TRUSTED_ORIGINS=["https://192.168.1.20:8443"])
class SessionsTests(AppTestCase):
    def setUp(self):
        self.client.logout()

    def connecter(self, agent=FIREFOX, reseau=False, user="chercheur", mot=MOT):
        c = Client()
        extra = dict(RESEAU) if reseau else {"HTTP_USER_AGENT": agent}
        r = c.post("/comptes/connexion/", {"username": user, "password": mot}, **extra)
        self.assertEqual(r.status_code, 302, r.content[:400])
        c.entetes = extra  # pas « extra » : le client de Django se sert de cet attribut
        return c

    def get(self, c, url="/", **kw):
        return c.get(url, **{**c.entetes, **kw})

    def lignes(self, user=None):
        return SessionOuverte.objects.filter(user=user or self.researcher, fermee__isnull=True)

    # --- Liste et description ---------------------------------------------------------------------------

    def test_browser_description(self):
        self.assertEqual(decrire_navigateur(FIREFOX), "Firefox sous Windows")
        self.assertEqual(decrire_navigateur(EDGE), "Edge sous Windows")
        self.assertEqual(decrire_navigateur(UBUNTU), "Firefox sous Ubuntu")
        self.assertEqual(decrire_navigateur(""), "Navigateur inconnu")

    def test_my_sessions_page_lists_the_sessions_without_secrets(self):
        AppSettings.objects.update_or_create(pk=1, defaults={"sessions_multiples": True})
        a = self.connecter(FIREFOX)
        b = self.connecter(reseau=True)
        r = self.get(a, "/comptes/mon-compte/sessions/")
        page = r.content.decode()
        self.assertIn("Firefox sous Windows", page)
        self.assertIn("sur l'ordinateur de J-ed", page)
        self.assertIn("Firefox sous Ubuntu", page)
        self.assertIn("depuis le réseau local (192.168.1.31)", page)
        self.assertEqual(page.count("cette session"), 1)
        for cle in Session.objects.values_list("session_key", flat=True):
            self.assertNotIn(cle, page, "aucune clé de session dans la page")
        self.assertNotIn(JETON, page)
        self.assertEqual(self.get(b, "/").status_code, 200)

    # --- Une seule session (D10) --------------------------------------------------------------------------

    def test_one_session_by_default_closes_the_previous_one_with_a_message(self):
        a = self.connecter(FIREFOX)
        self.assertEqual(self.get(a).status_code, 200)
        b = self.connecter(EDGE)  # autre navigateur du même ordinateur
        self.assertEqual(self.lignes().count(), 1)
        r = self.get(a, "/bibliotheque/")
        self.assertEqual(r.status_code, 302)
        self.assertIn("/comptes/connexion/", r["Location"])
        page = a.get(r["Location"], **a.entetes).content.decode()
        self.assertIn("Votre session a été fermée : ce compte s&#x27;est connecté ailleurs.", page)
        self.assertNotIn("connecté ailleurs", a.get("/comptes/connexion/", **a.entetes).content.decode(),
                         "le message n'est dit qu'une fois")
        self.assertEqual(self.get(b).status_code, 200, "la nouvelle session reste ouverte")

    def test_several_sessions_allowed_by_setting_or_by_account(self):
        AppSettings.objects.update_or_create(pk=1, defaults={"sessions_multiples": True})
        a = self.connecter(FIREFOX)
        self.connecter(EDGE)
        self.assertEqual(self.lignes().count(), 2)
        self.assertEqual(self.get(a).status_code, 200)
        # Règle particulière d'un compte : une seule session, malgré la règle de l'installation.
        ReglageSession.objects.create(user=self.researcher, sessions="une")
        self.connecter(UBUNTU)
        self.assertEqual(self.lignes().count(), 1)
        # Et l'inverse.
        AppSettings.objects.filter(pk=1).update(sessions_multiples=False)
        ReglageSession.objects.filter(user=self.researcher).update(sessions="plusieurs")
        self.connecter(FIREFOX)
        self.assertEqual(self.lignes().count(), 2)

    def test_close_others_and_close_one(self):
        AppSettings.objects.update_or_create(pk=1, defaults={"sessions_multiples": True})
        a = self.connecter(FIREFOX)
        b = self.connecter(EDGE)
        c = self.connecter(UBUNTU)
        autre = SessionOuverte.objects.get(user=self.researcher, navigateur="Edge sous Windows")
        r = a.post("/comptes/mon-compte/sessions/", {"fermer": autre.pk}, **a.entetes)
        self.assertEqual(r.status_code, 302)
        self.assertIn("fermée depuis une autre session", b.get("/", follow=True, **b.entetes).content.decode())
        a.post("/comptes/mon-compte/sessions/", {"fermer_autres": "1"}, **a.entetes)
        self.assertEqual(self.lignes().count(), 1)
        self.assertEqual(self.get(c, "/bibliotheque/").status_code, 302)
        self.assertEqual(self.get(a).status_code, 200, "la session en cours reste")
        moi = self.lignes().get()
        a.post("/comptes/mon-compte/sessions/", {"fermer": moi.pk}, **a.entetes)
        self.assertEqual(self.get(a).status_code, 200, "on ne ferme pas sa propre session par ce bouton")

    def test_cannot_close_someone_elses_session(self):
        AppSettings.objects.update_or_create(pk=1, defaults={"sessions_multiples": True})
        self.connecter(FIREFOX, user="admin", mot="motdepasse-solide-1")
        a = self.connecter(FIREFOX)
        sienne = SessionOuverte.objects.get(user=self.admin)
        r = a.post("/comptes/mon-compte/sessions/", {"fermer": sienne.pk}, **a.entetes)
        self.assertEqual(r.status_code, 404)
        self.assertIsNone(SessionOuverte.objects.get(pk=sienne.pk).fermee)

    def test_password_change_closes_the_other_sessions(self):
        AppSettings.objects.update_or_create(pk=1, defaults={"sessions_multiples": True})
        a = self.connecter(FIREFOX)
        b = self.connecter(EDGE)
        r = a.post("/comptes/mon-compte/", {"change_password": "1", "pw-old_password": MOT,
                                            "pw-new_password1": "nouveau-mot-tres-solide-7",
                                            "pw-new_password2": "nouveau-mot-tres-solide-7"}, **a.entetes)
        self.assertEqual(r.status_code, 302)
        self.assertEqual(self.get(a).status_code, 200)
        self.assertEqual(self.get(b, "/bibliotheque/").status_code, 302)
        self.assertEqual(self.lignes().count(), 1)

    # --- Administrateur (D11) -----------------------------------------------------------------------------

    def test_admin_sees_and_closes_sessions_and_sets_a_rule(self):
        AppSettings.objects.update_or_create(pk=1, defaults={"sessions_multiples": True})
        a = self.connecter(reseau=True)
        adm = self.connecter(FIREFOX, user="admin", mot="motdepasse-solide-1")
        url = f"/comptes/utilisateurs/{self.researcher.pk}/"
        page = self.get(adm, url).content.decode()
        self.assertIn("Sessions ouvertes de ce compte", page)
        self.assertIn("depuis le réseau local (192.168.1.31)", page)
        ligne = self.lignes().get()
        adm.post(url, {"fermer_session": ligne.pk}, **adm.entetes)
        r = a.get("/", follow=True, **a.entetes)
        self.assertIn("fermée par l&#x27;administrateur", r.content.decode())
        r = adm.post(url, {"display_name": "", "email": "", "role": "researcher", "is_active": "on",
                           "s-sessions": "plusieurs", "s-inactivite_reseau": "60"}, **adm.entetes)
        self.assertEqual(r.status_code, 302)
        regle = ReglageSession.objects.get(user=self.researcher)
        self.assertEqual((regle.sessions, regle.inactivite_reseau), ("plusieurs", 60))
        adm.post(url, {"display_name": "", "email": "", "role": "researcher", "is_active": "on",
                       "s-sessions": "", "s-inactivite_reseau": ""}, **adm.entetes)
        self.assertFalse(ReglageSession.objects.filter(user=self.researcher).exists(), "« comme l'installation »")

    def test_deactivating_an_account_closes_its_sessions(self):
        a = self.connecter(FIREFOX)
        adm = self.connecter(FIREFOX, user="admin", mot="motdepasse-solide-1")
        adm.post(f"/comptes/utilisateurs/{self.researcher.pk}/", {"display_name": "", "email": "",
                                                                  "role": "researcher"}, **adm.entetes)
        self.assertEqual(self.lignes().count(), 0)
        self.assertEqual(self.get(a, "/bibliotheque/").status_code, 302)

    def test_settings_page_has_the_two_session_settings(self):
        adm = self.connecter(FIREFOX, user="admin", mot="motdepasse-solide-1")
        page = self.get(adm, "/administration/parametres/").content.decode()
        self.assertIn("Plusieurs sessions à la fois par compte", page)
        self.assertIn("Déconnexion sans activité (postes du réseau local)", page)
        reglages = AppSettings.get()
        self.assertEqual((reglages.sessions_multiples, reglages.inactivite_reseau_minutes), (False, 30))

    # --- Sans activité (D12), postes du réseau local seulement ---------------------------------------------

    def vieillir(self, minutes):
        SessionOuverte.objects.filter(user=self.researcher).update(
            derniere_activite=timezone.now() - timedelta(minutes=minutes))

    def test_network_session_closes_after_the_idle_time(self):
        a = self.connecter(reseau=True)
        self.vieillir(31)
        r = self.get(a, "/bibliotheque/")
        self.assertEqual(r.status_code, 302)
        self.assertIn("/comptes/connexion/?next=/bibliotheque/", r["Location"])
        page = a.get(r["Location"], **a.entetes).content.decode()
        self.assertIn("Session fermée après 30 minutes sans activité", page)
        self.assertEqual(SessionOuverte.objects.filter(user=self.researcher).count(), 0)

    def test_never_on_the_computer_where_jed_is_installed(self):
        a = self.connecter(FIREFOX)
        self.vieillir(24 * 60)
        self.assertEqual(self.get(a, "/bibliotheque/").status_code, 200)
        page = self.get(a, "/notifications/fenetres/", HTTP_HX_REQUEST="true").content.decode()
        self.assertNotIn("Rester connecté", page, "aucun avertissement sur l'ordinateur de J-ed")

    def test_account_rule_and_never(self):
        ReglageSession.objects.create(user=self.researcher, inactivite_reseau=0)
        a = self.connecter(reseau=True)
        self.vieillir(500)
        self.assertEqual(self.get(a, "/bibliotheque/").status_code, 200, "« Jamais » pour ce compte")
        ReglageSession.objects.filter(user=self.researcher).update(inactivite_reseau=60)
        self.vieillir(45)
        self.assertEqual(self.get(a, "/bibliotheque/").status_code, 200)
        self.vieillir(61)
        self.assertEqual(self.get(a, "/bibliotheque/").status_code, 302)

    def test_automatic_requests_do_not_count_as_activity(self):
        a = self.connecter(reseau=True)
        self.vieillir(10)
        avant = SessionOuverte.objects.get(user=self.researcher).derniere_activite
        self.get(a, "/notifications/fenetres/", HTTP_HX_REQUEST="true")
        self.get(a, "/bibliotheque/", HTTP_X_JED_AUTO="1", HTTP_HX_REQUEST="true")
        self.assertEqual(SessionOuverte.objects.get(user=self.researcher).derniere_activite, avant)
        self.get(a, "/bibliotheque/")
        self.assertGreater(SessionOuverte.objects.get(user=self.researcher).derniere_activite, avant)

    def test_warning_five_minutes_before_and_stay_connected(self):
        a = self.connecter(reseau=True)
        url = "/notifications/fenetres/"
        self.assertNotIn("Rester connecté", self.get(a, url, HTTP_HX_REQUEST="true").content.decode())
        self.vieillir(26)
        page = self.get(a, url, HTTP_HX_REQUEST="true").content.decode()
        self.assertIn('id="avertissement-inactivite" hx-swap-oob="true"', page)
        self.assertIn("Vous serez déconnecté dans 4 minutes sans activité.", page)
        self.assertIn("Rester connecté", page)
        from apps.notifications.models import Notification

        self.assertFalse(Notification.objects.filter(recipient=self.researcher).exists(), "rien d'enregistré")
        r = a.post("/comptes/mon-compte/sessions/rester/", **{**a.entetes, "HTTP_HX_REQUEST": "true"})
        self.assertEqual(r.status_code, 200)
        self.assertNotIn("Rester connecté", r.content.decode())
        self.assertNotIn("Rester connecté", self.get(a, url, HTTP_HX_REQUEST="true").content.decode())

    def test_htmx_poll_after_the_idle_time_redirects_the_whole_page(self):
        a = self.connecter(reseau=True)
        self.vieillir(31)
        r = self.get(a, "/notifications/fenetres/", HTTP_HX_REQUEST="true",
                     HTTP_HX_CURRENT_URL="https://192.168.1.20:8443/bibliotheque/")
        self.assertEqual(r.status_code, 204)
        self.assertEqual(r["HX-Redirect"], "/comptes/connexion/?next=/bibliotheque/")

    # --- Déconnexion, restauration, sessions d'avant la 2.0.4 ----------------------------------------------

    def test_logout_removes_the_line(self):
        a = self.connecter(FIREFOX)
        a.post("/comptes/deconnexion/", **a.entetes)
        self.assertEqual(SessionOuverte.objects.filter(user=self.researcher).count(), 0)

    def test_session_opened_before_2_0_4_gets_its_line(self):
        a = self.connecter(FIREFOX)
        SessionOuverte.objects.all().delete()  # comme après une mise à jour, ou une restauration
        self.assertEqual(self.get(a).status_code, 200)
        self.assertEqual(self.lignes().get().navigateur, "Firefox sous Windows")

    def test_dead_sessions_are_tidied_in_the_list(self):
        a = self.connecter(FIREFOX)
        Session.objects.all().delete()  # expirée ou disparue
        adm = Client()
        adm.force_login(self.admin)
        adm.entetes = {}
        page = self.get(adm, f"/comptes/utilisateurs/{self.researcher.pk}/").content.decode()
        self.assertNotIn("Firefox sous Windows", page)
        self.assertEqual(self.lignes().count(), 0)
        self.assertEqual(self.get(a, "/bibliotheque/").status_code, 302)


@override_settings(MEDIA_ROOT=TMP + "/files-s204", BACKUP_DIR=Path(TMP) / "backups-s204")
class SessionsSauvegardeTests(TransactionTestCase):
    def setUp(self):
        self.admin = User.objects.create_user("admin", password="motdepasse-solide-1", role="admin")

    def test_open_sessions_are_not_in_the_json_backup(self):
        from apps.backups.services import EXCLUDED_MODELS

        self.assertIn("accounts.sessionouverte", EXCLUDED_MODELS)
        self.assertNotIn("accounts.reglagesession", EXCLUDED_MODELS, "les règles des comptes voyagent")

    def test_restore_empties_the_open_sessions(self):
        from unittest import mock

        from apps.backups.services import create_backup, restore_backup

        maintenant = timezone.now()
        SessionOuverte.objects.create(user=self.admin, session_key="cle-fictive-1", connexion=maintenant,
                                      derniere_activite=maintenant)
        with mock.patch("apps.backups.services.shutil.which", return_value=None):  # sauvegarde de secours (JSON)
            job = create_backup("full", user=self.admin)
        self.assertEqual(job.status, "done", job.message)
        SessionOuverte.objects.create(user=self.admin, session_key="cle-fictive-2", connexion=maintenant,
                                      derniere_activite=maintenant)
        restore_backup(job.path, restore_files=False)
        self.assertEqual(SessionOuverte.objects.count(), 0)
