import hmac

from django.conf import settings
from django.shortcuts import redirect
from django.urls import reverse

_EXEMPT_PREFIXES = ("/static/", "/comptes/premier-demarrage", "/sw.js", "/manifest.webmanifest", "/hors-ligne",
                    "/sante/")


class ReseauLocalMiddleware:
    """2.0.4 (lot 2) : demandes venues du réseau local par le relais HTTPS Caddy (mode « réseau local »).

    Caddy ajoute à chaque demande l'en-tête X-Jed-Reseau = JED_RESEAU_JETON (et remplace celui qu'enverrait un
    navigateur). Seule une demande qui porte ce jeton est :
    - marquée « venue du réseau » (``request.jed_reseau``, avec ``request.jed_adresse_reseau`` quand Caddy la donne) ;
    - traitée comme HTTPS si Caddy l'indique (X-Forwarded-Proto) : vérifications CSRF en HTTPS, cookies protégés.
    Le jeton est retiré de la demande avant tout le reste : il n'apparaît ni dans les pages ni dans les journaux.
    Sur l'ordinateur lui-même (http://localhost, sans Caddy), rien ne change.
    """

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        recu = request.META.pop("HTTP_X_JED_RESEAU", "")
        jeton = getattr(settings, "JED_RESEAU_JETON", "")
        request.jed_reseau = bool(getattr(settings, "JED_RESEAU", False) and jeton and recu
                                  and hmac.compare_digest(recu.encode(), jeton.encode()))
        request.jed_adresse_reseau = ""
        if request.jed_reseau:
            if request.META.get("HTTP_X_FORWARDED_PROTO", "").split(",")[0].strip().lower() == "https":
                request.META["wsgi.url_scheme"] = "https"
            request.jed_adresse_reseau = request.META.get("HTTP_X_FORWARDED_FOR", "").split(",")[0].strip()
        response = self.get_response(request)
        if request.jed_reseau and request.is_secure():
            for morsel in response.cookies.values():
                morsel["secure"] = True
        return response


class FirstRunMiddleware:
    """Redirige vers l'assistant de première configuration tant qu'aucun compte n'existe."""

    def __init__(self, get_response):
        self.get_response = get_response
        self._has_users = False

    def __call__(self, request):
        if not self._has_users and not request.path.startswith(_EXEMPT_PREFIXES):
            from django.contrib.auth import get_user_model

            if get_user_model().objects.exists():
                self._has_users = True
            else:
                return redirect(reverse("accounts:first_run"))
        return self.get_response(request)


CONTENT_SECURITY_POLICY = "; ".join([
    "default-src 'self'",
    "script-src 'self'",
    "style-src 'self' 'unsafe-inline'",  # attributs style= et styles injectés par HTMX (pas de script)
    "img-src 'self' data:",
    "font-src 'self'",
    "connect-src 'self'",
    "manifest-src 'self'",
    "worker-src 'self'",
    "object-src 'none'",
    "frame-ancestors 'none'",
    "base-uri 'self'",
    "form-action 'self'",
])


class ContentSecurityPolicyMiddleware:
    """En-tête Content-Security-Policy : aucun script en ligne ni ressource externe ne peut s'exécuter."""

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        response = self.get_response(request)
        response.headers.setdefault("Content-Security-Policy", CONTENT_SECURITY_POLICY)
        response.headers.setdefault("Cross-Origin-Opener-Policy", "same-origin")
        response.headers.setdefault("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
        return response
