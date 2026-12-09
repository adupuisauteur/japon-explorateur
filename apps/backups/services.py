"""
Sauvegarde et restauration (§15).

Une sauvegarde = une archive .tar contenant :
  - la base (pg_dump au format custom si PostgreSQL, sinon export JSON Django compressé) ;
  - les fichiers (imports, archives sources, exports) en tar.gz ;
  - un manifeste avec empreintes SHA-256, versions de schéma et d'application.
Les clés API y figurent uniquement chiffrées ; la clé de chiffrement (variable
d'environnement) n'y figure jamais et doit être conservée séparément.
2.0.4 : le manifeste note seulement son empreinte (reconnaître la clé, jamais la retrouver) ; en fin de
restauration, les clés d'API illisibles ici sont signalées (apps.ai.cles).
"""
import gzip
import hashlib
import io
import json
import logging
import os
import shutil
import subprocess
import tarfile
import tempfile
from datetime import timedelta
from pathlib import Path

from django.conf import settings
from django.core import management
from django.db import connection, transaction
from django.utils import timezone

from apps.core.audit import log_action

from .models import BackupJob

logger = logging.getLogger(__name__)

EXCLUDED_MODELS = ["contenttypes", "auth.permission", "sessions", "admin.logentry",
                   "accounts.sessionouverte"]  # 2.0.4 (lot 2 bis) : sessions ouvertes, propres à une installation


def _sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 16), b""):
            h.update(chunk)
    return h.hexdigest()


def _dump_database(target_dir, notes):
    db = settings.DATABASES["default"]
    if settings.IS_POSTGRES and shutil.which("pg_dump"):
        out = target_dir / "database.dump"
        env = dict(os.environ, PGPASSWORD=str(db.get("PASSWORD") or ""))
        cmd = ["pg_dump", "-Fc", "-f", str(out), "-h", str(db.get("HOST") or "localhost"),
               "-p", str(db.get("PORT") or 5432), "-U", str(db.get("USER") or "postgres"), str(db["NAME"])]
        result = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=3600)
        if result.returncode == 0:
            return out, "pg_dump"
        notes.append("pg_dump en échec (" + result.stderr.strip()[-300:] + ") : export JSON de secours utilisé.")
        out.unlink(missing_ok=True)
    elif settings.IS_POSTGRES:
        notes.append("pg_dump introuvable : export JSON de secours utilisé.")
    out = target_dir / "database.json.gz"
    buffer = io.StringIO()
    management.call_command("dumpdata", exclude=EXCLUDED_MODELS, natural_foreign=True, indent=None, stdout=buffer)
    with gzip.open(out, "wt", encoding="utf-8") as fh:
        fh.write(buffer.getvalue())
    return out, "dumpdata"


def _archive_files(target_dir):
    media = Path(settings.MEDIA_ROOT)
    out = target_dir / "files.tar.gz"
    with tarfile.open(out, "w:gz") as tar:
        if media.exists():
            tar.add(media, arcname="files")
    return out


def nom_sauvegarde(stamp, kind, automatique=False):
    """2.0.4 (lot 3, décision du 01/12) : « sauvegarde-20261203-061000-full-2.0.4-windows.tar ».

    2.0.5 (décision D2a du 08/12) : une sauvegarde automatique (nuit ou rattrapage) porte « auto » après son type :
    « sauvegarde-20261209-022300-full-auto-2.0.5-windows.tar ». Les sauvegardes manuelles gardent leur nom.

    La date reste au début (l'ordre alphabétique reste l'ordre des dates) et le nom commence toujours par
    « sauvegarde- » : les scripts, y compris ceux des versions déjà publiées, cherchent « sauvegarde-*.tar ».
    Le système manque tant que l'installation n'a pas été mise à jour (pas de ligne JED_SYSTEME dans le .env).
    """
    import re

    morceaux = [f"sauvegarde-{stamp}-{kind}" + ("-auto" if automatique else ""), re.sub(r"[^0-9A-Za-z.]", "", settings.APP_VERSION)]
    if settings.JED_SYSTEME:
        morceaux.append(settings.JED_SYSTEME)
    return "-".join(m for m in morceaux if m) + ".tar"


def create_backup(kind="full", user=None, scheduled=False):
    from apps.core.models import AppSettings

    job = BackupJob.objects.create(kind=kind, triggered_by=user, scheduled=scheduled)
    stamp = timezone.localtime().strftime("%Y%m%d-%H%M%S")
    settings.BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    try:
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            parts, method, notes = [], "", []
            if kind in ("full", "db"):
                db_file, method = _dump_database(tmp, notes)
                parts.append(db_file)
            if kind in ("full", "files"):
                parts.append(_archive_files(tmp))
            manifest = {
                # Champ technique du manifeste : valeur inchangée en 2.0.0 (lecture des anciennes sauvegardes).
                "application": "Japon — Explorateur documentaire",
                "application_version": settings.APP_VERSION,
                "data_schema_version": settings.DATA_SCHEMA_VERSION,
                "created_at": timezone.now().isoformat(),
                "kind": kind,
                "database_method": method,
                "database_vendor": connection.vendor,
                "files": {p.name: {"sha256": _sha256(p), "size": p.stat().st_size} for p in parts},
                "secrets": "Non inclus. Conserver séparément DJANGO_SECRET_KEY et AI_KEYS_ENCRYPTION_KEY.",
                # 2.0.4 : empreinte de la clé de chiffrement des clés d'API (16 caractères, SHA-256) ; elle ne
                # permet pas de retrouver la clé.
                "cle_chiffrement_empreinte": _empreinte_cle(),
                # 2.0.4 (lot 3) : origine de la sauvegarde (vide si inconnue : installation pas encore mise à jour).
                "systeme": settings.JED_SYSTEME,
                "installation": settings.JED_INSTALLATION,
                # 2.0.5 (D2a) : sauvegarde automatique (nuit ou rattrapage) ou manuelle.
                "automatique": bool(scheduled),
            }
            (tmp / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
            archive = chemin_libre(settings.BACKUP_DIR / nom_sauvegarde(stamp, kind, automatique=scheduled))
            with tarfile.open(archive, "w") as tar:
                for p in parts + [tmp / "manifest.json"]:
                    tar.add(p, arcname=p.name)
        job.path = str(archive)
        job.size = archive.stat().st_size
        job.sha256 = _sha256(archive)
        job.method = method
        job.status = "done"
        warning = _external_copy(job, archive)
        job.message = " ".join(["Sauvegarde terminée."] + notes + ([warning] if warning else []))
    except Exception as exc:
        # 2.0.0 : le type d'erreur réel est conservé (jamais masqué) et l'incident est journalisé.
        job.status = "failed"
        job.message = f"Échec : {exc.__class__.__name__} : {exc}"[:2000]
        _record_failure(exc, "Sauvegarde")
    job.finished_at = timezone.now()
    job.save()
    _rotate(AppSettings.get().backup_retention)
    return job


def _external_copy(job, archive):
    """Copie dans BACKUP_EXTERNAL_DIR (dossier visible dans Windows en 2.0.0).

    Un échec de la copie ne rend pas la sauvegarde invalide : l'archive principale est créée et vérifiable.
    Il est signalé dans le message de la sauvegarde et journalisé. Retourne le texte d'avertissement ou "".
    """
    if not settings.BACKUP_EXTERNAL_DIR:
        return ""
    try:
        ext = Path(settings.BACKUP_EXTERNAL_DIR)
        ext.mkdir(parents=True, exist_ok=True)
        shutil.copy2(archive, ext / archive.name)
        if _sha256(ext / archive.name) != job.sha256:
            raise OSError("empreinte de la copie différente de celle de l'archive")
        job.external_copy = str(ext / archive.name)
        return ""
    except Exception as exc:  # noqa: BLE001 — signalé, jamais masqué
        _record_failure(exc, "Copie externe d'une sauvegarde", severity="warning")
        return f"Attention : copie externe impossible ({exc.__class__.__name__} : {exc})."[:1000]


def _record_failure(exc, operation, severity="error"):
    from apps.incidents.services import record_exception

    record_exception(exc, module="application", operation=operation, severity=severity)


def chemin_libre(archive):
    """2.0.5 : deux sauvegardes commencées dans la même seconde avaient le même nom ; la seconde écrasait la
    première (défaut présent depuis la 2.0.0, vu par les Essais Docker du 09/12). Si le nom est pris (fichier ou
    sauvegarde connue), « -2 », « -3 »… est ajouté avant « .tar » : le nom reste « sauvegarde-*.tar »."""
    archive = Path(archive)
    candidat, n = archive, 1
    while candidat.exists() or BackupJob.objects.filter(path=str(candidat)).exists():
        n += 1
        candidat = archive.with_name(f"{archive.stem}-{n}{archive.suffix}")
    return candidat


def _rotate(keep):
    """Garde les `keep` dernières sauvegardes automatiques réussies et efface les plus anciennes.

    2.0.5 (décision D2b du 08/12) : seules les sauvegardes **automatiques** sont comptées et effacées. Une sauvegarde
    manuelle (bouton, assistant, avant une mise à jour ou une restauration) n'est jamais effacée par J-ed.
    """
    done = list(BackupJob.objects.filter(status="done", scheduled=True).order_by("-created_at"))
    for old in done[keep:]:
        try:
            # Jamais un fichier dont une autre sauvegarde gardée se sert (garde-fou, voir chemin_libre).
            partage = BackupJob.objects.filter(path=old.path).exclude(pk=old.pk).exists()
            if old.path and os.path.exists(old.path) and not partage:
                os.remove(old.path)
        except OSError:
            continue
        old.delete()


def verify_backup(job):
    """Vérifie l'intégrité : empreinte de l'archive et des éléments, lisibilité du manifeste."""
    problems = []
    if not job.path or not os.path.exists(job.path):
        return False, "Archive introuvable."
    if _sha256(job.path) != job.sha256:
        problems.append("empreinte de l'archive différente")
    with tarfile.open(job.path) as tar, tempfile.TemporaryDirectory() as tmp:
        tar.extractall(tmp, filter="data")
        manifest = json.loads(Path(tmp, "manifest.json").read_text(encoding="utf-8"))
        for name, meta in manifest["files"].items():
            if _sha256(Path(tmp, name)) != meta["sha256"]:
                problems.append(f"empreinte différente pour {name}")
        if "database.json.gz" in manifest["files"]:
            with gzip.open(Path(tmp, "database.json.gz"), "rt", encoding="utf-8") as fh:
                json.load(fh)
        if "files.tar.gz" in manifest["files"]:
            with tarfile.open(Path(tmp, "files.tar.gz")) as ft:
                ft.getmembers()
    job.verified_at = timezone.now()
    job.save(update_fields=["verified_at"])
    return (not problems), ("Intégrité vérifiée." if not problems else "Problèmes : " + ", ".join(problems))


def _empreinte_cle():
    from apps.ai.cles import empreinte

    return empreinte()


def bilan_cles_restauration(*, marquer):
    """2.0.4 : clés d'API après une restauration. Renvoie (lignes à afficher, bilan ou None).

    Une erreur ici ne fait jamais échouer la restauration (par exemple une base venue d'une version plus ancienne,
    pas encore mise à niveau) : le contrôle est alors fait au redémarrage de J-ed (docker/entrypoint.sh).
    """
    from apps.ai import cles

    try:
        bilan = cles.verifier_et_marquer().bilan if marquer else cles.analyser()
    except Exception as exc:  # noqa: BLE001 — type réel journalisé, la restauration reste réussie
        logger.warning("Contrôle des clés d'API après restauration impossible (%s) : fait au démarrage.",
                       exc.__class__.__name__)
        return ["Clés d'API : contrôle fait au prochain démarrage de J-ed."], None
    return cles.phrases_restauration(bilan, marquees=marquer), bilan


def _restore_json(archive_dir):
    """Restauration depuis l'export JSON de secours, tout ou rien.

    Le fichier est lu et validé AVANT toute suppression ; la base n'est vidée puis
    rechargée qu'à l'intérieur d'une transaction : en cas d'échec, rien n'est perdu.
    """
    fixture_dir = archive_dir / "chargement"
    fixture_dir.mkdir()
    fixture = fixture_dir / "sauvegarde.json"
    with gzip.open(archive_dir / "database.json.gz", "rb") as src, open(fixture, "wb") as dst:
        shutil.copyfileobj(src, dst)
    with open(fixture, encoding="utf-8") as fh:
        objects = json.load(fh)
    if not isinstance(objects, list) or not objects:
        raise ValueError("Export JSON vide ou illisible : restauration annulée, base inchangée.")
    with transaction.atomic():
        management.call_command("flush", interactive=False, verbosity=0)
        management.call_command("loaddata", str(fixture), verbosity=0)


def _restore_pg(dump):
    """Remplace TOUTE la base par celle de la sauvegarde, en une seule transaction (tout ou rien).

    2.0.5 (constat du 09/12) : jusqu'à la 2.0.4, « pg_restore --clean » ne remplaçait que les tables présentes dans la
    sauvegarde. Une sauvegarde d'une version plus ancienne (2.0.2, 2.0.3) ne se restaurait donc plus dans une 2.0.4 :
    les tables ajoutées depuis (sessions) dépendent de la table des comptes, que PostgreSQL refusait de remplacer ;
    sans ce lien, J-ed aurait buté au démarrage en voulant recréer des tables déjà là. Désormais, le schéma est vidé
    puis la sauvegarde rechargée telle quelle, dans la même transaction (psql --single-transaction) ; la mise à niveau
    (« migrate ») suit, dans restore_backup.
    """
    db = settings.DATABASES["default"]
    env = dict(os.environ, PGPASSWORD=str(db.get("PASSWORD") or ""))
    connexion = ["-h", str(db.get("HOST") or "localhost"), "-p", str(db.get("PORT") or 5432),
                 "-U", str(db.get("USER") or "postgres")]
    with tempfile.TemporaryDirectory() as tmp:
        script = Path(tmp) / "restauration.sql"
        with open(script, "wb") as out:
            # Schéma « public » remis comme celui d'une base neuve (propriétaire et droits par défaut), pour que les
            # sauvegardes suivantes restent identiques à celles d'avant.
            out.write(b"DROP SCHEMA IF EXISTS public CASCADE;\n"
                      b"CREATE SCHEMA public;\n"
                      b"ALTER SCHEMA public OWNER TO pg_database_owner;\n"
                      b"GRANT USAGE ON SCHEMA public TO PUBLIC;\n"
                      b"COMMENT ON SCHEMA public IS 'standard public schema';\n")
            out.flush()
            lu = subprocess.run(["pg_restore", "--no-owner", "-f", "-", str(dump)], stdout=out, stderr=subprocess.PIPE,
                                text=False, timeout=3600)
        if lu.returncode != 0:
            raise RuntimeError("Sauvegarde illisible (pg_restore), base inchangée : "
                               + lu.stderr.decode("utf-8", "replace")[-1500:])
        connection.close()
        cmd = ["psql", "-X", "-q", "--single-transaction", "-v", "ON_ERROR_STOP=1", *connexion,
               "-d", str(db["NAME"]), "-f", str(script)]
        result = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=3600)
    if result.returncode != 0:
        raise RuntimeError("pg_restore a échoué, base inchangée : " + result.stderr[-1500:])


def _version_tuple(texte):
    """« 2.0.4-rc1 » → (2, 0, 4) ; None si illisible."""
    import re

    m = re.match(r"\s*(\d+)\.(\d+)(?:\.(\d+))?", str(texte or ""))
    return tuple(int(x or 0) for x in m.groups()) if m else None


def verifier_version_sauvegarde(manifest):
    """2.0.5 : refuse une sauvegarde faite par une version PLUS RÉCENTE de J-ed que celle-ci (sa base contiendrait
    des tables et des étapes de mise à niveau inconnues ici). Une sauvegarde plus ancienne est acceptée : la base est
    mise à niveau juste après la restauration. Lève ValueError, avant toute modification."""
    origine = _version_tuple(manifest.get("application_version"))
    ici = _version_tuple(settings.APP_VERSION)
    if origine and ici and origine > ici:
        raise ValueError(
            f"Cette sauvegarde vient de J-ed {manifest.get('application_version')}, plus récent que cette installation "
            f"(J-ed {settings.APP_VERSION}) : mettez d'abord cette installation à jour. Rien n'a été modifié.")


def mettre_a_niveau_base(log):
    """2.0.5 : après la restauration d'une sauvegarde plus ancienne, ajoute les tables et colonnes des versions
    suivantes (les mêmes étapes qu'une mise à jour). Sans effet pour une sauvegarde de la même version."""
    from django.db.migrations.executor import MigrationExecutor

    connection.close()
    executor = MigrationExecutor(connection)
    a_faire = executor.migration_plan(executor.loader.graph.leaf_nodes())
    if not a_faire:
        return
    management.call_command("migrate", interactive=False, verbosity=0)
    log.append(f"Base mise au niveau de cette version de J-ed ({len(a_faire)} étape(s) : la sauvegarde vient d'une "
               "version plus ancienne).")


def restore_backup(path, *, restore_db=True, restore_files=True, stdout=None, marquer_cles=False):
    """Restauration complète. Remplace la base ; restaure les fichiers de la sauvegarde.

    Les fichiers de la sauvegarde sont ajoutés ou remplacent ceux du même nom ; les fichiers créés depuis la
    sauvegarde sont conservés (décision D10 de l'audit 2.0.0). Vérifie l'intégrité de l'archive avant toute modification ; la base est restaurée
    en une seule transaction ; les fichiers ne sont copiés qu'après réussite de la base.

    2.0.4 : les clés d'API illisibles ici sont signalées ; avec ``marquer_cles``, elles sont aussi marquées
    « à ressaisir » et leurs titulaires prévenus (page des sauvegardes, qui ne redémarre pas J-ed). Sinon
    (commande restore_backup, suivie d'un redémarrage), c'est le contrôle du démarrage qui les marque : l'assistant
    peut entre-temps reprendre l'ancienne clé de chiffrement, et personne n'est prévenu pour rien.
    """
    log = []
    with tarfile.open(path) as tar, tempfile.TemporaryDirectory() as tmp:
        tar.extractall(tmp, filter="data")
        tmp = Path(tmp)
        manifest = json.loads((tmp / "manifest.json").read_text(encoding="utf-8"))
        for name, meta in manifest["files"].items():
            if _sha256(tmp / name) != meta["sha256"]:
                raise ValueError(f"Archive corrompue : {name}")
        if restore_db:
            verifier_version_sauvegarde(manifest)
        if restore_files and (tmp / "files.tar.gz").exists():
            with tarfile.open(tmp / "files.tar.gz") as ft:  # extraction préalable : contrôle de lisibilité
                ft.extractall(tmp / "media", filter="data")
        if restore_db:
            if (tmp / "database.dump").exists():
                _restore_pg(tmp / "database.dump")
                log.append("Base restaurée (pg_restore, transaction unique).")
            elif (tmp / "database.json.gz").exists():
                _restore_json(tmp)
                log.append("Base restaurée (export JSON de secours, transaction unique).")
        if restore_files and (tmp / "media" / "files").exists():
            media = Path(settings.MEDIA_ROOT)
            media.mkdir(parents=True, exist_ok=True)
            shutil.copytree(tmp / "media" / "files", media, dirs_exist_ok=True)
            log.append("Fichiers de la sauvegarde restaurés (ajoutés ou remplacés ; les fichiers créés depuis "
                       "la sauvegarde sont conservés).")
    if restore_db:
        # 2.0.5 : une sauvegarde plus ancienne arrive avec la base de sa version ; la mettre à niveau avant de s'en
        # servir (ci-dessous : tables des sauvegardes et des sessions, journal).
        mettre_a_niveau_base(log)
    BackupJob.objects.filter(path=str(path)).update(restored_at=timezone.now())
    if restore_db:
        # 2.0.4 (lot 2 bis) : les sessions ouvertes d'une autre installation (ou d'un autre moment) n'ont pas de sens
        # ici ; les lignes des sessions encore valables se recréent à leur prochaine demande.
        from apps.accounts.models import SessionOuverte

        SessionOuverte.objects.all().delete()
        # 2.0.4-rc4 (R18) : trace datée dans la base restaurée. L'historique qui la précède (tâches, installations de
        # modèles…) vient de l'installation d'origine de la sauvegarde, peut-être un autre ordinateur : les pages le
        # signalent (« Installations récentes »). Sans utilisateur : le compte qui restaure n'existe plus forcément.
        log_action(None, ACTION_RESTAURATION, summary=f"Sauvegarde restaurée : {Path(path).name}")
        log.extend(bilan_cles_restauration(marquer=marquer_cles)[0])
    return log


ACTION_RESTAURATION = "backup.restored"


def derniere_restauration():
    """2.0.4-rc4 (R18) : date de la dernière restauration de la base (None s'il n'y en a pas eu)."""
    from apps.core.models import AuditLog

    return AuditLog.objects.filter(action=ACTION_RESTAURATION).values_list("created_at", flat=True).first()


#: 2.0.5 (D1) : âge au-delà duquel J-ed rattrape la sauvegarde automatique manquée.
RATTRAPAGE_APRES = timedelta(hours=24)
#: La sauvegarde de la nuit ne double pas une sauvegarde complète réussie depuis moins longtemps que ceci.
NUIT_SAUF_SI_MOINS_DE = timedelta(hours=6)
#: Une sauvegarde « en cours » depuis plus longtemps est considérée comme interrompue (redémarrage pendant la copie).
EN_COURS_AU_PLUS = timedelta(hours=3)


def derniere_complete_reussie():
    """Date de la dernière sauvegarde complète réussie (automatique ou manuelle), ou None."""
    job = BackupJob.objects.filter(status="done", kind="full").order_by("-created_at").first()
    return job.created_at if job else None


def sauvegarde_en_cours(maintenant=None):
    maintenant = maintenant or timezone.now()
    return BackupJob.objects.filter(status="running", created_at__gte=maintenant - EN_COURS_AU_PLUS).exists()


def sauvegarde_a_faire(age_max, maintenant=None):
    """2.0.5 (D1) : vrai si aucune sauvegarde complète n'a réussi depuis `age_max` et si aucune n'est en cours."""
    maintenant = maintenant or timezone.now()
    if sauvegarde_en_cours(maintenant):
        return False
    derniere = derniere_complete_reussie()
    return derniere is None or maintenant - derniere >= age_max
