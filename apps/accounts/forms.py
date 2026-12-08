from django import forms
from django.conf import settings
from django.contrib.auth.forms import UserCreationForm

from apps.core.forms import BootstrapMixin
from apps.core.models import AppSettings

from .models import ReglageSession, User
from .sessions import CHOIX_INACTIVITE


class FirstRunForm(BootstrapMixin, UserCreationForm):
    display_name = forms.CharField(label="Nom affiché", required=False)
    default_search_mode = forms.ChoiceField(label="Mode d'enregistrement par défaut", choices=AppSettings.SEARCH_MODES,
                                            initial="selective",
                                            help_text="Le mode « Sélectif » est recommandé pour limiter l'encombrement.")
    backup_enabled = forms.BooleanField(label="Activer la sauvegarde quotidienne automatique", required=False, initial=True)
    # 2.0.0 (lot 3, D7) : sert seulement au conseil du profil de machine (page « État »)
    computer_memory_gb = forms.IntegerField(
        label="Mémoire totale de cet ordinateur (Go), facultatif", required=False, min_value=1, max_value=1024,
        help_text="Sous Windows : Paramètres → Système → Informations système. J-ed s'en sert pour vous conseiller ; "
                  "il ne modifie rien d'office.")
    # 2.0.0 (lot 7) : décoché par défaut — rien n'est téléchargé sans choix explicite (« plus tard » possible).
    install_argos = forms.BooleanField(
        label="Installer maintenant la traduction hors ligne japonais → français (Argos)", required=False,
        initial=False,
        help_text="Téléchargement unique d'environ 200 Mo depuis Internet (paquets japonais → anglais et anglais → "
                  "français). Vous pourrez aussi le faire plus tard, dans Traduction → Moteurs locaux.")
    setup_token = forms.CharField(label="Jeton de configuration (SETUP_TOKEN du fichier .env)", required=False,
                                  widget=forms.PasswordInput(render_value=False),
                                  help_text="Exigé lorsque l'application est accessible en HTTPS par d'autres personnes.")

    class Meta:
        model = User
        fields = ["username", "display_name", "email"]

    def __init__(self, *args, token_required=False, **kwargs):
        super().__init__(*args, **kwargs)
        if token_required:
            self.fields["setup_token"].required = True
        else:
            del self.fields["setup_token"]
        # 2.0.2-rc6 (N7) : installation faite sans Argos (case décochée dans l'assistant) : ne pas proposer de
        # télécharger ses paquets, que rien ne pourrait utiliser.
        if getattr(settings, "ARGOS_SERVICE_INSTALLE", None) is False:
            del self.fields["install_argos"]
            self.argos_absent = True
        else:
            self.argos_absent = False


class UserCreateForm(BootstrapMixin, UserCreationForm):
    class Meta:
        model = User
        fields = ["username", "display_name", "email", "role"]


class UserEditForm(BootstrapMixin, forms.ModelForm):
    class Meta:
        model = User
        fields = ["display_name", "email", "role", "is_active"]


class ProfileForm(BootstrapMixin, forms.ModelForm):
    preferred_sources = forms.MultipleChoiceField(label="Catalogues interrogés par défaut", required=False,
                                                  widget=forms.CheckboxSelectMultiple)

    class Meta:
        model = User
        fields = ["display_name", "email", "default_search_mode", "preferred_sources"]

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        from apps.catalog.models import Catalogue

        self.fields["preferred_sources"].choices = [(c.code, c.name) for c in Catalogue.objects.all() if c.is_searchable]


class ReglageSessionForm(BootstrapMixin, forms.Form):
    """2.0.4 (lot 2 bis, D11 et D12) : règle particulière d'un compte ; « comme l'installation » par défaut."""

    sessions = forms.ChoiceField(label="Sessions", choices=ReglageSession.SESSIONS, required=False)
    inactivite_reseau = forms.TypedChoiceField(
        label="Déconnexion sans activité (postes du réseau local)", required=False, coerce=int, empty_value=None,
        choices=[("", "Comme l'installation")] + [(str(v), t) for v, t in CHOIX_INACTIVITE],
        help_text="Jamais sur l'ordinateur où J-ed est installé.")

    def __init__(self, *args, user=None, **kwargs):
        self.user = user
        existant = ReglageSession.objects.filter(user=user).first()
        if existant and not kwargs.get("initial"):
            kwargs["initial"] = {"sessions": existant.sessions,
                                 "inactivite_reseau": "" if existant.inactivite_reseau is None
                                 else str(existant.inactivite_reseau)}
        super().__init__(*args, **kwargs)

    def save(self):
        sessions = self.cleaned_data.get("sessions") or ""
        inactivite = self.cleaned_data.get("inactivite_reseau")
        if not sessions and inactivite is None:
            ReglageSession.objects.filter(user=self.user).delete()  # « comme l'installation » : aucune ligne
            return
        ReglageSession.objects.update_or_create(user=self.user, defaults={"sessions": sessions,
                                                                         "inactivite_reseau": inactivite})
