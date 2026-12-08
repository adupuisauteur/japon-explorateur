<#
.SYNOPSIS
    Vérifie une installation de J-ed : poste, Docker, conteneurs, adresse, réglages, puis chaque fonction
    de l'application avec des données fictives. Ne modifie rien.

.DESCRIPTION
    Partie 1, sur l'ordinateur : Docker (Desktop sous Windows), mémoire accordée à Docker, conteneurs attendus, port publié
    seulement sur l'ordinateur, volumes de données, fichier .env (valeurs à remplacer, nom protégé),
    dossier des sauvegardes visible sur l'ordinateur, pages qui répondent et politique de sécurité.
    Partie 2, dans l'application : « manage.py verifier_fonctionnalites » exerce la recherche, les notices,
    les doublons, l'import, la Bibliothèque, les exports, les projets de traduction, Argos, les tâches de fond,
    la dernière sauvegarde, les pages et les droits d'accès, avec des données FICTIVES, dans une transaction
    annulée : la base n'est pas modifiée.
    Un rapport texte, sans clé ni nom de compte, est enregistré à côté du dossier de l'installation.

.PARAMETER Dossier
    Dossier de l'installation (celui qui contient docker-compose.yml). Par défaut : le dossier du script.

.PARAMETER AvecSources
    Teste aussi chaque source en ligne (une recherche d'essai par source, sur Internet).

.PARAMETER AvecTests
    Lance aussi la suite de tests automatiques dans le conteneur (base de test séparée, 3 à 10 minutes).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\verifier-j-ed.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\verifier-j-ed.ps1 -Dossier C:\J-ed\japon-explorateur-2.0.0 -AvecSources
#>
[CmdletBinding()]
param(
    [string]$Dossier,
    [switch]$AvecSources,
    [switch]$AvecTests
)

$ErrorActionPreference = 'Continue'
# Windows PowerShell 5.1 lit la sortie de docker avec la page de code de la console (850, 437…) : les accents
# arrivaient abîmés (« Terminée » lu « Termin├®e », constaté le 15 novembre 2026). La sortie est lue en UTF-8.
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
$OutputEncoding = [System.Text.Encoding]::UTF8
# 2.0.3 (Linux, décision D1) : ce script sert tel quel sous Windows (Windows PowerShell 5.1) et sous Linux
# (PowerShell 7, lancé par « pwsh -NoProfile -File »). La variable IsLinux n'existe pas sous 5.1 : lue ainsi, elle vaut faux.
$SousLinux = ((Get-Variable -Name IsLinux -ValueOnly -ErrorAction SilentlyContinue) -eq $true)
# Nom affiché et conseils propres au système (2.0.3).
$NomDocker = 'Docker Desktop'
$ConseilDocker = 'ne répond pas : démarrez-le, attendez « Engine running », puis relancez'
$OuSontLesCopies = 'invisibles dans Windows'
# 2.0.3 (Linux, décisions D4 et D5) : jamais en root (les fichiers de J-ed appartiendraient à root) ; le conteneur
# (utilisateur 1000) copie lui-même chaque sauvegarde dans le dossier des sauvegardes : il doit pouvoir y écrire.
# JED_UID_ACTUEL et JED_UID_CONTENEUR : réservés aux tests automatiques.
function Get-UidLinux {
    if ("$env:JED_UID_ACTUEL" -match '^\d+$') { return [int]$env:JED_UID_ACTUEL }
    $u = "$(& id -u 2>$null)".Trim()
    if ($u -match '^\d+$') { return [int]$u }
    return $null
}
function Test-EcritureConteneur([string]$Chemin) {
    # Vrai si l'utilisateur du conteneur peut écrire dans ce dossier, faux sinon, $null si on ne sait pas.
    $uidConteneur = 1000
    if ("$env:JED_UID_CONTENEUR" -match '^\d+$') { $uidConteneur = [int]$env:JED_UID_CONTENEUR }
    if ($uidConteneur -eq 0) { return $true }
    $s = "$(& stat -c '%u %g %a' $Chemin 2>$null)".Trim()
    if ($s -notmatch '^(\d+) (\d+) ([0-7]{3,4})$') { return $null }
    $uid = [int]$Matches[1]; $gid = [int]$Matches[2]
    $mode = [Convert]::ToInt32($Matches[3].Substring($Matches[3].Length - 3), 8)
    if ($uid -eq $uidConteneur) { return (($mode -band 0x80) -ne 0 -and ($mode -band 0x40) -ne 0) }   # u+w, u+x
    if ($gid -eq $uidConteneur) { return (($mode -band 0x10) -ne 0 -and ($mode -band 0x8) -ne 0) }    # g+w, g+x
    return (($mode -band 0x2) -ne 0 -and ($mode -band 0x1) -ne 0)                                      # o+w, o+x
}
$TexteRoot = 'ne lancez pas ce script en administrateur (sudo ou root) : les fichiers de J-ed appartiendraient à root. Relancez-le depuis votre compte, sans sudo.'
if ($SousLinux) {
    $NomDocker = 'Docker'
    $ConseilDocker = 'ne répond pas : vérifiez qu''il est démarré (« sudo systemctl start docker ») et que votre compte est dans le groupe docker, puis relancez'
    $OuSontLesCopies = 'invisibles dans vos dossiers'
}
$NomsProteges = @('japon-explorateur', 'japon-explorateur-essai')
$script:Lignes = New-Object System.Collections.Generic.List[string]
$script:Bilan = @{ ok = 0; warning = 0; error = 0; skipped = 0 }

function Noter([string]$Niveau, [string]$Libelle, [string]$Resume, [string[]]$Details = @()) {
    $etiquettes = @{ ok = 'OK'; warning = 'À surveiller'; error = 'Problème'; skipped = 'Non vérifié' }
    $couleurs = @{ ok = 'Green'; warning = 'Yellow'; error = 'Red'; skipped = 'Gray' }
    $script:Bilan[$Niveau] += 1
    $ligne = "[{0}] {1} : {2}" -f $etiquettes[$Niveau], $Libelle, $Resume
    Write-Host $ligne -ForegroundColor $couleurs[$Niveau]
    $script:Lignes.Add($ligne)
    foreach ($d in $Details) {
        if ($d) {
            Write-Host "    $d" -ForegroundColor Gray
            $script:Lignes.Add("    $d")
        }
    }
}

function Titre([string]$Texte) {
    Write-Host ''
    Write-Host "== $Texte" -ForegroundColor Cyan
    $script:Lignes.Add('')
    $script:Lignes.Add("== $Texte")
}

function Docker-Ici([string[]]$Arguments) {
    # 2.0.3 (essais Windows du 27/11) : sans docker, PowerShell écrivait son propre message d'erreur (en anglais)
    # et $LASTEXITCODE gardait la valeur d'une commande précédente. Docker absent = code 127 et un texte clair.
    if (-not (Get-Command docker -CommandType Application -ErrorAction SilentlyContinue)) {
        $absent = "docker n'est pas reconnu : Docker Desktop n'est pas installé."
        if ($SousLinux) { $absent = "docker n'est pas reconnu : Docker n'est pas installé." }
        return [pscustomobject]@{ Code = 127; Texte = $absent }
    }
    $sortie = & docker @Arguments 2>&1
    $code = $LASTEXITCODE
    # Une ligne de la sortie d'erreur arrive comme ErrorRecord : on garde son texte (voir mettre-a-jour.ps1).
    $lignes = $sortie | ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } }
    return [pscustomobject]@{ Code = $code; Texte = (@($lignes) -join "`n").Trim() }
}

function Lire-Env([string]$Nom) {
    # Comme Docker Compose : si une variable figure plusieurs fois, c'est la DERNIÈRE ligne qui compte.
    $valeur = ''
    foreach ($ligne in $script:EnvLignes) {
        if ($ligne -match "^\s*$Nom\s*=(.*)$") { $valeur = $Matches[1].Trim() }
    }
    return $valeur
}

function Masquer([string]$Texte) {
    return ($Texte -replace '(?i)([a-z]:\\users\\)[^\\\s]+', '$1…')
}

$script:ErreurJson = ''
function Lire-Json([string]$Texte) {
    # 2.0.0 (lot 6) : le JSON est encadré par deux repères ; ce qui est écrit autour (avertissements, journaux) ne
    # peut plus le rendre illisible. Sans repères (version antérieure), on garde l'ancienne lecture.
    $script:ErreurJson = ''
    $m = [regex]::Match($Texte, '<<<JED-JSON\s*(.*?)\s*JED-JSON>>>', 'Singleline')
    if ($m.Success) {
        $json = $m.Groups[1].Value
    } else {
        $debut = $Texte.IndexOf('{')
        $fin = $Texte.LastIndexOf('}')
        if ($debut -lt 0 -or $fin -le $debut) { $script:ErreurJson = 'aucune réponse JSON'; return $null }
        $json = $Texte.Substring($debut, $fin - $debut + 1)
    }
    try { return $json | ConvertFrom-Json } catch { $script:ErreurJson = $_.Exception.Message; return $null }
}

function Docker-Separe([string[]]$Arguments) {
    # Sortie et erreurs séparées. 2.0.3 (essais Windows du 27/11) : plus de fichier temporaire, où Windows
    # PowerShell 5.1 écrivait chaque ligne d'erreur avec sa mise en forme (« At …, CategoryInfo… ») ; chaque ligne
    # d'erreur arrive comme ErrorRecord, dont on garde le seul texte.
    # 2.0.3 (essais Windows du 27/11) : sans docker, PowerShell écrivait son propre message d'erreur (en anglais)
    # et $LASTEXITCODE gardait la valeur d'une commande précédente. Docker absent = code 127 et un texte clair.
    if (-not (Get-Command docker -CommandType Application -ErrorAction SilentlyContinue)) {
        $absent = "docker n'est pas reconnu : Docker Desktop n'est pas installé."
        if ($SousLinux) { $absent = "docker n'est pas reconnu : Docker n'est pas installé." }
        return [pscustomobject]@{ Code = 127; Texte = ''; Erreurs = $absent }
    }
    $sortie = New-Object System.Collections.Generic.List[string]
    $erreurs = New-Object System.Collections.Generic.List[string]
    & docker @Arguments 2>&1 | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) { $erreurs.Add($_.Exception.Message) } else { $sortie.Add("$_") }
    }
    $code = $LASTEXITCODE
    return [pscustomobject]@{ Code = $code; Texte = ($sortie -join "`n").Trim(); Erreurs = ($erreurs -join "`n").Trim() }
}

if (-not $Dossier) { $Dossier = $PSScriptRoot }
if (-not (Test-Path -LiteralPath $Dossier -PathType Container)) {
    Write-Host "ARRÊT : dossier introuvable : $Dossier" -ForegroundColor Red
    exit 1
}
$Dossier = (Resolve-Path -LiteralPath $Dossier).Path
if ($SousLinux -and (Get-UidLinux) -eq 0) {
    Write-Host "ARRÊT : $TexteRoot" -ForegroundColor Red
    exit 1
}
Set-Location -LiteralPath $Dossier
Write-Host "Vérification de J-ed — $Dossier" -ForegroundColor White
$script:Lignes.Add("Vérification de J-ed — $(Get-Date -Format 'dd/MM/yyyy HH:mm')")

# --- 1. Dossier et réglages ---------------------------------------------------------------------------------
Titre '1. Dossier et fichier de réglages .env'

foreach ($f in @('docker-compose.yml', 'VERSION')) {
    if (-not (Test-Path -LiteralPath $f)) {
        Noter 'error' 'Dossier' "« $f » absent : ce n'est pas le dossier d'une installation de J-ed."
        exit 1
    }
}
$Version = (Get-Content -LiteralPath 'VERSION' -Raw).Trim()
Noter 'ok' 'Version du dossier' "J-ed $Version"

if (-not (Test-Path -LiteralPath '.env')) {
    Noter 'error' 'Fichier .env' 'absent : voir le guide d''installation, étape 3'
    exit 1
}
$script:EnvLignes = Get-Content -LiteralPath '.env' -Encoding UTF8
if ($SousLinux) {
    # 2.0.3 : le .env contient les secrets de l'installation ; il ne doit être lisible que par son propriétaire.
    $modeEnv = "$(& stat -c '%a' .env 2>$null)".Trim()
    if ($modeEnv -match '^[0-7]{3,4}$' -and ([Convert]::ToInt32($modeEnv.Substring($modeEnv.Length - 2), 8) -ne 0)) {
        Noter 'warning' 'Fichier .env' "lisible par d'autres comptes de l'ordinateur (droits $modeEnv) : il contient les secrets de l'installation" @(
            "Pour le réserver à votre compte : chmod 600 `"$([System.IO.Path]::Combine($PWD.Path, '.env'))`"")
    }
}
$Projet = Lire-Env 'COMPOSE_PROJECT_NAME'
$Port = Lire-Env 'WEB_PORT'
if (-not $Port) { $Port = '8000' }
$aRemplacer = @()
foreach ($nom in @('DJANGO_SECRET_KEY', 'AI_KEYS_ENCRYPTION_KEY', 'POSTGRES_PASSWORD')) {
    $valeur = Lire-Env $nom
    if (-not $valeur -or $valeur -like 'à-remplacer*') { $aRemplacer += $nom }
}
if (-not $Projet) {
    Noter 'error' 'Nom de l''installation' 'COMPOSE_PROJECT_NAME est vide dans .env'
} elseif ($NomsProteges -contains $Projet) {
    if ((Lire-Env 'AUTORISER_NOM_PROJET') -eq $Projet) {
        Noter 'ok' 'Nom de l''installation' "« $Projet » (nom protégé, mise à jour autorisée)"
    } else {
        Noter 'error' 'Nom de l''installation' "« $Projet » est protégé et AUTORISER_NOM_PROJET=$Projet manque : J-ed refusera de démarrer"
    }
} else {
    Noter 'ok' 'Nom de l''installation' "« $Projet »"
}
if ($aRemplacer.Count) {
    Noter 'error' 'Mots de passe techniques' ("à renseigner dans .env : " + ($aRemplacer -join ', '))
} else {
    Noter 'ok' 'Mots de passe techniques' 'renseignés (valeurs non affichées)'
}
$Profils = Lire-Env 'COMPOSE_PROFILES'
# 16 novembre 2026, poste de l'utilisateur : deux lignes COMPOSE_PROFILES, la dernière (hors-ligne) annulait
# « argos,ollama » sans que rien ne le dise.
$Doublons = @($script:EnvLignes | Where-Object { $_ -match '^\s*([A-Z_][A-Z0-9_]*)\s*=' } |
    ForEach-Object { ($_ -replace '^\s*([A-Z_][A-Z0-9_]*)\s*=.*$', '$1') } | Group-Object | Where-Object { $_.Count -gt 1 })
foreach ($d in $Doublons) {
    Noter 'warning' 'Fichier .env' "la ligne $($d.Name)= figure $($d.Count) fois : seule la dernière compte" @(
        "Valeur retenue par Docker : $($d.Name)=$(Lire-Env $d.Name)",
        'Gardez une seule ligne (celle que vous voulez), supprimez ou mettez # devant les autres, puis : docker compose up -d')
}
# 2.0.0 (lot 7) : profil « argos » (installation standard) ; l'ancien profil « hors-ligne » reste accepté.
$ArgosAttendu = $Profils -match '(^|,)\s*(argos|hors-ligne)\s*(,|$)'
$ArgosDesactive = @($script:EnvLignes | Where-Object { $_ -match '^\s*COMPOSE_PROFILES\s*=' }).Count -gt 0
# 2.0.0 (lot 4) : IA locale facultative (profil « ollama »), jamais attendue par défaut.
$OllamaAttendu = $Profils -match '(^|,)\s*ollama\s*(,|$)'

$DossierSauv = Lire-Env 'DOSSIER_SAUVEGARDES'
if (-not $DossierSauv) {
    Noter 'warning' 'Dossier des sauvegardes' "DOSSIER_SAUVEGARDES absent de .env : les copies restent dans Docker, $OuSontLesCopies"
} elseif (-not (Test-Path -LiteralPath $DossierSauv -PathType Container)) {
    Noter 'warning' 'Dossier des sauvegardes' "$DossierSauv n'existe pas encore (il sera créé à la première sauvegarde)"
} elseif ($SousLinux -and (Test-EcritureConteneur $DossierSauv) -eq $false) {
    # 2.0.3 (Linux) : le conteneur ne peut pas y copier les sauvegardes (« Copie externe » en échec).
    Noter 'warning' 'Dossier des sauvegardes' "$DossierSauv : J-ed (utilisateur 1000 de son conteneur) ne peut pas y écrire" @("Pour le lui permettre : chmod o+rwx `"$DossierSauv`"")
} else {
    $copies = @(Get-ChildItem -LiteralPath $DossierSauv -Filter 'sauvegarde-*.tar' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending)
    if (-not $copies.Count) {
        Noter 'warning' 'Dossier des sauvegardes' "$DossierSauv : aucune sauvegarde copiée pour l'instant"
    } else {
        $age = (Get-Date) - $copies[0].LastWriteTime
        $taille = [math]::Round((($copies | Measure-Object Length -Sum).Sum) / 1GB, 2)
        $detail = @("Dernière : $($copies[0].Name) ($([math]::Round($copies[0].Length / 1MB, 1)) Mo)",
            "$($copies.Count) copie(s), $taille Go au total (J-ed ne supprime jamais ces copies)")
        if ($age.TotalHours -gt 36) {
            Noter 'warning' 'Dossier des sauvegardes' ("dernière copie il y a {0:N0} h" -f $age.TotalHours) $detail
        } else {
            Noter 'ok' 'Dossier des sauvegardes' ("dernière copie il y a {0:N0} h" -f $age.TotalHours) $detail
        }
    }
}

# --- 2. Docker et conteneurs -------------------------------------------------------------------------------
Titre '2. Docker et conteneurs'

$info = Docker-Ici @('info', '--format', '{{.MemTotal}}|{{.NCPU}}|{{.ServerVersion}}')
if ($info.Code -ne 0) {
    Noter 'error' $NomDocker $ConseilDocker
    $script:Lignes | Set-Content -LiteralPath ([System.IO.Path]::Combine((Split-Path -Parent $Dossier), "verification-j-ed-$(Get-Date -Format 'yyyyMMdd-HHmm').txt")) -Encoding UTF8
    exit 1
}
$parts = $info.Texte.Split('|')
$memoire = [math]::Round([double]$parts[0] / 1GB, 1)
$detailsDocker = @("Docker $($parts[2]) ; mémoire accordée : $memoire Go ; cœurs : $($parts[1])")
if ($memoire -lt 4) {
    Noter 'warning' $NomDocker "seulement $memoire Go de mémoire pour Docker" ($detailsDocker + 'Argos et les longues traductions risquent d''en manquer.')
} elseif ($ArgosAttendu -and $memoire -lt 6) {
    Noter 'warning' $NomDocker "$memoire Go de mémoire pour Docker, juste pour Argos" $detailsDocker
} else {
    Noter 'ok' $NomDocker 'en service' $detailsDocker
}

# 2.0.0 (lot 3) : trois workers (travaux courts, longues traductions, demandes « maintenant »)
$attendus = @('db', 'redis', 'web', 'worker', 'worker-traduction', 'worker-maintenant', 'beat')
if ($ArgosAttendu) { $attendus += 'argos' }
if ($OllamaAttendu) { $attendus += 'ollama' }
$enService = Docker-Ici @('compose', 'ps', '--services', '--status', 'running')
$services = @($enService.Texte -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '\s' })
$manquants = @($attendus | Where-Object { $services -notcontains $_ })
if ($enService.Code -ne 0) {
    Noter 'error' 'Conteneurs' "lecture impossible : $($enService.Texte)"
} elseif ($manquants.Count) {
    Noter 'error' 'Conteneurs' ("arrêtés : " + ($manquants -join ', ')) @("Démarrez-les : docker compose up -d", "Détail : docker compose logs --tail 100 $($manquants[0])")
} else {
    Noter 'ok' 'Conteneurs' ("en service : " + ($services -join ', '))
}
if (-not $ArgosAttendu) {
    if ($services -contains 'argos') {
        # Constat du 15 novembre 2026 : Argos démarré par « --profile » mais absent de .env.
        Noter 'warning' 'Argos' 'en service, mais COMPOSE_PROFILES=argos manque dans .env' @(
            'Un simple « docker compose up -d » ne le démarrerait plus. Ajoutez cette ligne à la fin de .env.')
    } elseif ($ArgosDesactive) {
        Noter 'skipped' 'Argos' 'désactivé volontairement (ligne COMPOSE_PROFILES vide dans .env)'
    } else {
        Noter 'warning' 'Argos' 'non démarré : la ligne COMPOSE_PROFILES=argos manque dans .env' @(
            'Argos fait partie de l''installation standard depuis la 2.0.0. Ajoutez cette ligne à la fin de .env,',
            'puis : docker compose up -d --build')
    }
}
if ($OllamaAttendu) {
    if ($services -contains 'ollama') {
        Noter 'ok' 'IA locale' 'service Ollama démarré (modèles : Traduction → Moteurs locaux)'
    }
} elseif ($services -contains 'ollama') {
    Noter 'warning' 'IA locale' 'en service, mais « ollama » manque dans la ligne COMPOSE_PROFILES de .env' @(
        'Un simple « docker compose up -d » ne la démarrerait plus.')
} else {
    Noter 'skipped' 'IA locale' 'non installée (facultative : ajouter ollama à COMPOSE_PROFILES dans .env)'
}

$publie = Docker-Ici @('compose', 'port', 'web', '8000')
if ($publie.Code -ne 0) {
    Noter 'error' 'Port publié' "introuvable : $($publie.Texte)"
} elseif ($publie.Texte -match '^127\.0\.0\.1:') {
    Noter 'ok' 'Port publié' "$($publie.Texte) (accessible seulement depuis cet ordinateur)"
} else {
    Noter 'warning' 'Port publié' "$($publie.Texte) : J-ed est peut-être accessible depuis le réseau"
}

# 2.0.4 (lot 2) : mode « réseau local » (relais HTTPS Caddy, profil « reseau », un seul port : 8443).
# JED_ESSAI_ADRESSES_IP, JED_ESSAI_PAREFEU et JED_ESSAI_PROFILS_RESEAU : réservés aux tests (comme l'assistant).
function Lire-IpsIci {
    # Adresses IPv4 de cet ordinateur, avec leur carte réseau (liste vide si on ne sait pas les lire).
    $l = New-Object System.Collections.Generic.List[object]
    if ($env:JED_ESSAI_ADRESSES_IP) {
        foreach ($m in ("$env:JED_ESSAI_ADRESSES_IP" -split ';')) {
            if ($m -match '^\s*([\d.]+)\s*=\s*(.+?)\s*$') { $l.Add([pscustomobject]@{ Adresse = $Matches[1]; Carte = $Matches[2] }) }
        }
    } elseif ($SousLinux) {
        if (Get-Command ip -ErrorAction SilentlyContinue) {
            foreach ($x in @(& ip -4 -o addr show 2>$null)) {
                if ("$x" -match '^\d+:\s+(\S+)\s+inet\s+([\d.]+)/') { $l.Add([pscustomobject]@{ Adresse = $Matches[2]; Carte = $Matches[1] }) }
            }
        }
    } elseif (Get-Command Get-NetIPAddress -ErrorAction SilentlyContinue) {
        foreach ($a in @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue)) {
            $l.Add([pscustomobject]@{ Adresse = "$($a.IPAddress)"; Carte = "$($a.InterfaceAlias)" })
        }
    }
    return $l.ToArray()
}
function Lire-ProfilsReseau {
    # Type de chaque réseau (Windows) : carte → Public, Private, DomainAuthenticated.
    $t = @{}
    if ($env:JED_ESSAI_PROFILS_RESEAU) {
        foreach ($m in ("$env:JED_ESSAI_PROFILS_RESEAU" -split ';')) { if ($m -match '^\s*(.+?)\s*=\s*(\S+)\s*$') { $t[$Matches[1]] = $Matches[2] } }
    } elseif (-not $SousLinux -and (Get-Command Get-NetConnectionProfile -ErrorAction SilentlyContinue)) {
        foreach ($p in @(Get-NetConnectionProfile -ErrorAction SilentlyContinue)) { $t["$($p.InterfaceAlias)"] = "$($p.NetworkCategory)" }
    }
    return $t
}
function Lire-RegleParefeu([string]$Nom, [string]$PortRegle) {
    # $true : règle active pour ce port (réseaux privés) ; $false : absente ; $null : pas de pare-feu de Windows ici.
    if ($env:JED_ESSAI_PAREFEU) { return ("$env:JED_ESSAI_PAREFEU" -eq 'present') }
    if ($SousLinux -or -not (Get-Command Get-NetFirewallRule -ErrorAction SilentlyContinue)) { return $null }
    foreach ($g in @(Get-NetFirewallRule -DisplayName $Nom -ErrorAction SilentlyContinue)) {
        if ("$($g.Enabled)" -ne 'True' -or "$($g.Direction)" -ne 'Inbound' -or "$($g.Action)" -ne 'Allow') { continue }
        if ("$($g.Profile)" -notmatch 'Private|Any') { continue }
        $f = $g | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue
        if ($f -and "$($f.Protocol)" -eq 'TCP' -and (@($f.LocalPort) -contains $PortRegle)) { return $true }
    }
    return $false
}
$ConseilReseau = 'Assistant J-ed, Opérations de maintenance : « Revenir au mode local », puis « Mettre à jour les adresses ».'
$ReseauActif = ((Lire-Env 'JED_RESEAU').ToLower() -eq 'true')
$ReseauProfil = [bool]($Profils -match '(^|,)\s*reseau\s*(,|$)')
$PortReseau = Lire-Env 'JED_RESEAU_PORT'
if ($PortReseau -notmatch '^\d+$') { $PortReseau = '8443' }
if (-not $ReseauActif -and -not $ReseauProfil) {
    if ($services -contains 'caddy') {
        Noter 'warning' 'Réseau local' 'le relais (caddy) tourne encore alors que le fichier .env est en mode local' @(
            'Pour l''arrêter : docker compose --profile reseau rm -s -f caddy')
    } else {
        Noter 'ok' 'Réseau local' 'mode local : J-ed n''est joignable que depuis cet ordinateur'
    }
} elseif ($ReseauActif -ne $ReseauProfil) {
    Noter 'warning' 'Réseau local' 'réglage à moitié fait dans .env : JED_RESEAU=true et le profil « reseau » de COMPOSE_PROFILES vont ensemble' @(
        'Assistant J-ed, Opérations de maintenance : « Montrer J-ed sur le réseau local » (ou « Revenir au mode local ») remet tout d''aplomb.')
} else {
    $AdressesReseau = @((Lire-Env 'JED_RESEAU_ADRESSES') -split '[,\s]+' | Where-Object { $_ -and $_ -notmatch '^https://localhost[:/]' })
    if ($services -notcontains 'caddy') {
        Noter 'warning' 'Réseau local' 'ouvert dans .env, mais le relais (caddy) est arrêté : les autres ordinateurs ne joignent pas J-ed' @(
            'Démarrez-le : docker compose up -d', 'Détail : docker compose logs --tail 100 caddy')
    } else {
        $relais = Docker-Ici @('compose', 'exec', '-T', 'web', 'curl', '-fsk', '-o', '/dev/null', '--max-time', '10',
            '--connect-to', "localhost:${PortReseau}:caddy:${PortReseau}", "https://localhost:${PortReseau}/sante/")
        if ($relais.Code -eq 0) {
            Noter 'ok' 'Réseau local' ("ouvert aux autres ordinateurs : " + ($AdressesReseau -join ' ou ')) @(
                'Chaque personne se connecte avec son propre compte J-ed.')
        } else {
            Noter 'warning' 'Réseau local' 'le relais (caddy) tourne, mais ne répond pas en HTTPS' @('Détail : docker compose logs --tail 100 caddy')
        }
    }
    $IpsIci = @(Lire-IpsIci)
    $Sni = Lire-Env 'JED_RESEAU_SNI'
    if ($Sni -match '^\d{1,3}(\.\d{1,3}){3}$' -and $IpsIci.Count -gt 0 -and (@($IpsIci | ForEach-Object { $_.Adresse }) -notcontains $Sni)) {
        Noter 'warning' 'Adresse IP' "cet ordinateur n'a plus l'adresse $Sni donnée aux autres ordinateurs (box redémarrée, autre réseau ?)" @(
            'Les adresses par le nom de l''ordinateur marchent encore.', "Pour mettre à jour : $ConseilReseau")
    }
    $NomRegle = "J-ed – réseau local (port $PortReseau)"
    $Regle = Lire-RegleParefeu $NomRegle $PortReseau
    if ($Regle -eq $true) {
        Noter 'ok' 'Pare-feu de Windows' "règle « $NomRegle » présente (réseaux privés seulement)"
    } elseif ($Regle -eq $false) {
        Noter 'warning' 'Pare-feu de Windows' "la règle « $NomRegle » manque : les autres ordinateurs ne joignent pas J-ed" @(
            "Pour la créer (Windows demande son accord) : $ConseilReseau")
    }
    $ProfilsReseau = Lire-ProfilsReseau
    $IpsDonnees = @($AdressesReseau | ForEach-Object { if ($_ -match '^https://(\d{1,3}(\.\d{1,3}){3}):') { $Matches[1] } })
    foreach ($x in $IpsIci) {
        if ($IpsDonnees -notcontains $x.Adresse) { continue }
        if ($ProfilsReseau[$x.Carte] -eq 'Public') {
            Noter 'warning' 'Type de réseau' "le réseau « $($x.Carte) » est de type « public » : le pare-feu de Windows y bloque J-ed (c'est voulu)" @(
                'Si c''est le réseau de votre maison ou de votre bureau : Paramètres, Réseau et Internet, ce réseau, Type de profil réseau : Privé.')
        }
    }
}

$volumes = Docker-Ici @('volume', 'ls', '--format', '{{.Name}}')
$manquantsV = @(@("${Projet}_db-data", "${Projet}_app-data") | Where-Object { ($volumes.Texte -split "`n") -notcontains $_ })
if ($manquantsV.Count) {
    Noter 'error' 'Volumes de données' ("introuvables : " + ($manquantsV -join ', '))
} else {
    Noter 'ok' 'Volumes de données' "${Projet}_db-data et ${Projet}_app-data présents"
}

# --- 3. Adresse de J-ed ----------------------------------------------------------------------------------
Titre "3. Adresse http://localhost:$Port"

$pages = @(@('/comptes/connexion/', 'Page de connexion'), @('/hors-ligne/', 'Page hors ligne'), @('/sw.js', 'Service worker'), @('/manifest.webmanifest', 'Manifeste'))
foreach ($p in $pages) {
    try {
        $r = Invoke-WebRequest -Uri "http://localhost:$Port$($p[0])" -UseBasicParsing -TimeoutSec 15 -ErrorAction Stop
        $csp = $r.Headers['Content-Security-Policy']
        if ($p[0] -eq '/comptes/connexion/' -and -not $csp) {
            Noter 'error' $p[1] 'répond, mais sans politique de sécurité (CSP)'
        } else {
            Noter 'ok' $p[1] "répond (HTTP $($r.StatusCode))"
        }
    } catch {
        Noter 'error' $p[1] "ne répond pas : $($_.Exception.Message)"
    }
}

# 2.0.0 (lot 1) : contrôle de santé utilisé par Docker (le serveur répond et la base est joignable).
try {
    $r = Invoke-WebRequest -Uri "http://localhost:$Port/sante/" -UseBasicParsing -TimeoutSec 15 -ErrorAction Stop
    Noter 'ok' 'Contrôle de santé' "le serveur répond et la base est joignable (HTTP $($r.StatusCode))"
} catch {
    $code = 0
    if ($_.Exception.Response) { try { $code = [int]$_.Exception.Response.StatusCode } catch { $code = 0 } }
    if ($code -eq 404) {
        Noter 'skipped' 'Contrôle de santé' 'adresse /sante/ absente : version antérieure au lot 1 de la 2.0.0'
    } elseif ($code -eq 503) {
        Noter 'error' 'Contrôle de santé' 'le serveur répond, mais la base de données est injoignable (HTTP 503)'
    } else {
        Noter 'error' 'Contrôle de santé' "ne répond pas : $($_.Exception.Message)"
    }
}

# --- 4. Fonctions de l'application ---------------------------------------------------------------------------
Titre '4. Fonctions de l''application (données fictives, base non modifiée)'

$commande = @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'verifier_fonctionnalites', '--json')
if ($AvecSources) { $commande += '--sources' }
Write-Host 'Vérification en cours (une à trois minutes)…' -ForegroundColor Gray
$verif = Docker-Separe $commande
$resultat = Lire-Json $verif.Texte
if (-not $resultat) {
    # Diagnostic complet : la cause, le début et la fin de la sortie, les premières erreurs (sans données personnelles).
    $diag = @("Cause : $($script:ErreurJson)")
    $diag += @($verif.Texte -split "`n" | Select-Object -First 3 | ForEach-Object { "Début : $_" })
    $diag += @($verif.Texte -split "`n" | Select-Object -Last 2 | ForEach-Object { "Fin : $_" })
    $diag += @($verif.Erreurs -split "`n" | Where-Object { $_ } | Select-Object -First 6 | ForEach-Object { "Erreur : $_" })
    Noter 'error' 'Vérification dans l''application' 'réponse illisible' $diag
} else {
    if ($resultat.version -ne $Version) {
        Noter 'error' 'Version en service' "l'application répond en $($resultat.version), le dossier contient la $Version : redémarrez (docker compose up -d --build)"
    }
    foreach ($v in $resultat.verifications) {
        Noter $v.niveau $v.libelle $v.resume @($v.details)
    }
}

if ($AvecTests) {
    Titre '5. Tests automatiques (base de test séparée)'
    Write-Host 'Tests en cours (3 à 10 minutes)…' -ForegroundColor Gray
    $tests = Docker-Ici @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'test', 'tests', '--noinput')
    $ran = [regex]::Match($tests.Texte, 'Ran (\d+) tests?')
    if ($tests.Code -eq 0 -and $tests.Texte -match '(?m)^OK') {
        Noter 'ok' 'Tests automatiques' "$($ran.Groups[1].Value) tests réussis"
    } else {
        $echecs = @($tests.Texte -split "`n" | Where-Object { $_ -match '^(FAIL|ERROR):' } | Select-Object -First 10)
        Noter 'error' 'Tests automatiques' "échec ($($ran.Groups[1].Value) tests lancés)" $echecs
    }
}

# --- Bilan ---------------------------------------------------------------------------------------------
Titre 'Bilan'
$resume = "OK : $($script:Bilan.ok) ; à surveiller : $($script:Bilan.warning) ; problèmes : $($script:Bilan.error) ; non vérifié : $($script:Bilan.skipped)"
Write-Host $resume
$script:Lignes.Add($resume)
$script:Lignes.Add('Rapport sans clé, sans nom de compte et sans texte de recherche ou de traduction.')
$Rapport = [System.IO.Path]::Combine((Split-Path -Parent $Dossier), "verification-j-ed-$(Get-Date -Format 'yyyyMMdd-HHmm').txt")
($script:Lignes | ForEach-Object { Masquer $_ }) | Set-Content -LiteralPath $Rapport -Encoding UTF8
Write-Host "Rapport enregistré : $Rapport"
if ($script:Bilan.error) { exit 1 }
exit 0
