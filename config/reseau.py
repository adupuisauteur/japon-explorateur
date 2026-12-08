"""2.0.4 (lot 2) : mode « réseau local » — lecture des adresses écrites dans .env (sans dépendance à Django).

JED_RESEAU_ADRESSES est la liste des adresses que le relais Caddy accepte, séparées par des virgules, par exemple
« https://pc-salon.local:8443, https://192.168.1.20:8443, https://localhost:8443 ». La même valeur sert à Caddy
(docker/caddy/Caddyfile) et à J-ed : les noms deviennent des hôtes autorisés (ALLOWED_HOSTS) et les adresses des
origines de confiance (CSRF_TRUSTED_ORIGINS).
"""
from urllib.parse import urlsplit


def adresses(valeur):
    """Adresses « https://hôte:port » d'une valeur de JED_RESEAU_ADRESSES (vides et doublons écartés)."""
    vues = []
    for morceau in (valeur or "").replace(" ", ",").split(","):
        morceau = morceau.strip().rstrip("/")
        if morceau and morceau not in vues:
            vues.append(morceau)
    return vues


def hotes_et_origines(valeur):
    """(hôtes, origines) déduits de JED_RESEAU_ADRESSES ; une adresse mal formée est ignorée."""
    hotes, origines = [], []
    for adresse in adresses(valeur):
        try:
            parties = urlsplit(adresse)
            hote, port = parties.hostname, parties.port
        except ValueError:
            continue
        if parties.scheme != "https" or not hote:
            continue
        hote_url = f"[{hote}]" if ":" in hote else hote
        origine = f"https://{hote_url}" + (f":{port}" if port else "")
        if hote_url not in hotes:
            hotes.append(hote_url)
        if origine not in origines:
            origines.append(origine)
    return hotes, origines
