from django.contrib.auth.models import AbstractUser
from django.db import models


class User(AbstractUser):
    """Compte utilisateur. Les rôles sont prévus dès la V1 (§13)."""

    ROLE_ADMIN = "admin"
    ROLE_RESEARCHER = "researcher"
    ROLE_READER = "reader"
    ROLES = [
        (ROLE_ADMIN, "Administrateur"),
        (ROLE_RESEARCHER, "Chercheur"),
        (ROLE_READER, "Lecteur"),
    ]

    role = models.CharField("Rôle", max_length=20, choices=ROLES, default=ROLE_RESEARCHER)
    display_name = models.CharField("Nom affiché", max_length=150, blank=True)
    default_search_mode = models.CharField(
        "Mode d'enregistrement préféré", max_length=20, blank=True,
        choices=[("", "Réglage de l'instance"), ("auto", "Automatique"),
                 ("selective", "Sélectif"), ("manual", "Manuel / temporaire")],
    )
    preferred_sources = models.JSONField("Catalogues interrogés par défaut", default=list, blank=True)

    class Meta:
        verbose_name = "Utilisateur"

    def __str__(self):
        return self.display_name or self.get_full_name() or self.username

    @property
    def is_admin_role(self):
        return self.role == self.ROLE_ADMIN or self.is_superuser

    @property
    def can_edit(self):
        """Chercheurs et administrateurs peuvent créer bibliothèque, dossiers et annotations."""
        return self.role in (self.ROLE_ADMIN, self.ROLE_RESEARCHER) or self.is_superuser

    def effective_search_mode(self):
        if self.default_search_mode:
            return self.default_search_mode
        from apps.core.models import AppSettings

        return AppSettings.get().default_search_mode


class SessionOuverte(models.Model):
    """2.0.4 (lot 2 bis, décision D9) : une ligne par connexion ouverte, pour « Mes sessions ouvertes ».

    Remplie à la connexion (ou à la première demande d'une session ouverte avant la 2.0.4), mise à jour au plus une
    fois par minute, effacée à la déconnexion. Une session fermée par J-ed (autre connexion, temps sans activité,
    fermeture demandée) garde sa ligne quelques heures, avec la raison : la page de connexion peut ainsi la dire.
    La clé de session n'est jamais affichée ; elle est déjà dans la table des sessions de Django.
    Hors des sauvegardes de secours (JSON) et vidée après une restauration.
    """

    RAISON_AILLEURS = "ailleurs"
    RAISON_INACTIVITE = "inactivite"
    RAISON_PAR_VOUS = "par_vous"
    RAISON_ADMIN = "admin"
    RAISONS = [
        (RAISON_AILLEURS, "Ce compte s'est connecté ailleurs"),
        (RAISON_INACTIVITE, "Temps sans activité dépassé"),
        (RAISON_PAR_VOUS, "Fermée depuis une autre session"),
        (RAISON_ADMIN, "Fermée par l'administrateur"),
    ]

    user = models.ForeignKey(User, on_delete=models.CASCADE, related_name="sessions_ouvertes")
    session_key = models.CharField(max_length=40, unique=True)
    navigateur = models.CharField("Navigateur", max_length=120, blank=True)
    reseau = models.BooleanField("Depuis le réseau local", default=False)
    adresse = models.CharField("Adresse", max_length=64, blank=True)
    connexion = models.DateTimeField("Connexion")
    derniere_activite = models.DateTimeField("Dernière activité")
    fermee = models.DateTimeField(null=True, blank=True)
    raison = models.CharField(max_length=20, blank=True, choices=RAISONS)
    inactivite_minutes = models.PositiveSmallIntegerField(default=0)

    class Meta:
        verbose_name = "Session ouverte"
        ordering = ["-derniere_activite"]

    def __str__(self):
        return f"{self.user} — {self.navigateur or 'navigateur inconnu'}"


class ReglageSession(models.Model):
    """2.0.4 (lot 2 bis, décisions D11 et D12) : règle particulière d'un compte. Pas de ligne = « comme
    l'installation ». La table des comptes n'est pas touchée."""

    SESSIONS = [("", "Comme l'installation"), ("une", "Une seule session à la fois"),
                ("plusieurs", "Plusieurs sessions à la fois")]

    user = models.OneToOneField(User, on_delete=models.CASCADE, related_name="reglage_session")
    sessions = models.CharField("Sessions", max_length=12, blank=True, choices=SESSIONS)
    #: Temps sans activité avant déconnexion, depuis le réseau local seulement (jamais sur l'ordinateur de J-ed) :
    #: None = comme l'installation, 0 = jamais.
    inactivite_reseau = models.PositiveSmallIntegerField("Déconnexion sans activité (postes du réseau local)",
                                                         null=True, blank=True)

    class Meta:
        verbose_name = "Règle de session d'un compte"
