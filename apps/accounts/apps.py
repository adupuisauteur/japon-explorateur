from django.apps import AppConfig


class AccountsConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "apps.accounts"
    verbose_name = "Comptes"

    def ready(self):
        # 2.0.4 (lot 2 bis) : sessions ouvertes (une ligne par connexion ; « une seule session » par défaut).
        from django.contrib.auth.signals import user_logged_in, user_logged_out

        from .sessions import a_la_connexion, a_la_deconnexion

        user_logged_in.connect(a_la_connexion, dispatch_uid="jed_sessions_connexion")
        user_logged_out.connect(a_la_deconnexion, dispatch_uid="jed_sessions_deconnexion")
