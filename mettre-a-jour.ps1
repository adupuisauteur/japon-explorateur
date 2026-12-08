<#
.SYNOPSIS
    Met à jour une installation de J-ed vers la version de l'archive fournie, en gardant ses données.

.DESCRIPTION
    Étapes, chacune contrôlée ; à la moindre anomalie, le script s'arrête avec un message clair :
      1. contrôles : Docker (Desktop sous Windows), empreinte SHA-256 de l'archive, version de l'archive (jamais plus
         ancienne), dossier actuel, nom du projet Docker et autorisation de mise à jour ;
      2. sauvegarde vérifiée de l'installation actuelle, puis copie hors de Docker (dossier de l'ordinateur)
         et contrôle de l'empreinte de la copie ;
      3. décompression de l'archive dans un NOUVEAU dossier (l'ancien dossier n'est jamais modifié) ;
      4. reprise du fichier .env de l'installation actuelle ;
      5. construction de la nouvelle version PENDANT QUE L'ANCIENNE RESTE EN SERVICE (2.0.1) : si Docker ne
         joint pas Internet, le script s'arrête ici et l'ancienne version n'a pas été touchée ;
      6. arrêt de l'ancienne version (sans effacer aucune donnée : « docker compose down » sans -v), puis
         démarrage de la nouvelle, sans reconstruire ;
      7. contrôle final : version attendue et base de données à jour (manage.py etat_installation), puis le
         serveur web lui-même : sa page de santé (/sante/) doit répondre deux fois de suite, à quelques secondes
         d'intervalle (2.0.1-rc2 : un conteneur qui s'arrête juste après son démarrage n'est plus pris pour un
         succès).
    Si la nouvelle version ne démarre pas ou ne répond pas (étapes 6 et 7), le script revient tout seul à
    l'ancienne version (2.0.1) : arrêt de la nouvelle, redémarrage de l'ancienne depuis l'ancien dossier.
    Les données (base, fichiers, paquets Argos) sont dans les volumes Docker du projet : elles sont reprises
    telles quelles parce que le nom du projet (COMPOSE_PROJECT_NAME) ne change pas.

    Journal (2.0.1) : chaque mise à jour écrit le fichier mise-a-jour-AAAAMMJJ-HHMMSS.log dans le dossier des
    sauvegardes. Chaque ligne commence par la date, l'heure et un repère fixe : ETAPE, INFO, ATTENTION, COMMANDE,
    RESULTAT, ERREUR, QUESTION et REPONSE (2.0.2 : confirmation), FIN ; les lignes de suite commencent par « | ».
    Le contrat suivi par l'assistant J-ed (paramètres, codes, repères) est dans docs/contrat-scripts.md. La configuration complète de Docker (qui
    contient les mots de passe) n'y est jamais écrite.

    Codes de sortie (2.0.1) :
      0  mise à jour réussie ;
      1  arrêt pendant les contrôles, la sauvegarde, la décompression ou la reprise du .env : l'installation
         actuelle n'a pas été modifiée ;
      2  mise à jour annulée à votre demande (pas de « OUI ») : l'ancienne version est toujours en service ;
      3  construction de la nouvelle version impossible : l'ancienne version est toujours en service ;
      4  la nouvelle version n'a pas démarré correctement ; retour à l'ancienne version réussi ;
      5  la nouvelle version n'a pas démarré correctement et le retour à l'ancienne a échoué : intervention
         nécessaire (le message et le journal disent quoi faire).

.PARAMETER Archive
    Chemin de l'archive de la nouvelle version (.zip). Le fichier d'empreinte (.sha256) doit être à côté, sauf si
    -Empreinte est donné.

.PARAMETER Empreinte
    (2.0.2) Fichier d'empreinte SHA-256 de l'archive, s'il n'est pas à côté d'elle (utilisé par l'assistant J-ed).

.PARAMETER Actuel
    Dossier de l'installation actuelle (celui qui contient docker-compose.yml et .env).

.PARAMETER Destination
    Dossier de la nouvelle version. Par défaut : à côté du dossier actuel, nommé comme l'archive.

.PARAMETER DossierSauvegardes
    Dossier de l'ordinateur où copier la sauvegarde faite avant la mise à jour, et où écrire le journal. Par
    défaut : DOSSIER_SAUVEGARDES du fichier .env s'il existe, sinon un dossier « sauvegardes » à côté du dossier
    actuel.

.PARAMETER Oui
    Ne pas demander de confirmation avant l'arrêt de l'ancienne version.

.PARAMETER DelaiControle
    Temps maximal, en secondes, laissé à la nouvelle version pour répondre au contrôle final, et à l'ancienne pour
    répondre de nouveau en cas de retour automatique (300 par défaut).

.PARAMETER DelaiStabilite
    Secondes entre les deux interrogations de la page de santé du serveur web, au contrôle final (15 par défaut).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\mettre-a-jour.ps1 -Archive .\japon-explorateur-2.0.1.zip -Actuel D:\Exemple\japon-explorateur-2.0.0
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Archive,
    [string]$Empreinte,
    [Parameter(Mandatory = $true)][string]$Actuel,
    [string]$Destination,
    [string]$DossierSauvegardes,
    [switch]$Oui,
    [int]$DelaiControle = 300,
    [int]$DelaiStabilite = 15
)

# Les codes de retour de Docker sont contrôlés un par un (compatible Windows PowerShell 5.1).
$ErrorActionPreference = 'Continue'
# Windows PowerShell 5.1 lit la sortie de docker avec la page de code de la console (850, 437…) : les accents
# arrivaient abîmés (« Terminée » lu « Termin├®e », constaté le 15 novembre 2026). La sortie est lue en UTF-8.
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
$OutputEncoding = [System.Text.Encoding]::UTF8
# 2.0.3 (Linux, décision D1) : ce script sert tel quel sous Windows (Windows PowerShell 5.1) et sous Linux
# (PowerShell 7, lancé par « pwsh -NoProfile -File »). La variable IsLinux n'existe pas sous 5.1 : lue ainsi, elle vaut faux.
$SousLinux = ((Get-Variable -Name IsLinux -ValueOnly -ErrorAction SilentlyContinue) -eq $true)
$TexteDockerLinux = 'Docker ne répond pas. Vérifiez qu''il est démarré (« sudo systemctl start docker ») et que votre compte est dans le groupe docker (après l''y avoir ajouté, se déconnecter puis se reconnecter), puis relancez ce script.'
# 2.0.3 (Linux) : pendant une construction, la commande docker elle-même demande un jeton d'accès à Docker Hub ;
# elle ne lit pas le proxy du service Docker (/etc/docker/daemon.json) et attend alors jusqu'à « failed to
# authorize: DeadlineExceeded » (essai du 26/11/2026 sur Ubuntu 26.04). Docker Desktop (Windows) s'en charge seul :
# rien ne change sous Windows. Le proxy n'est donné qu'à ce script et aux commandes qu'il lance ; un proxy déjà
# réglé dans le terminal est gardé tel quel.
function Aligner-ExceptionsProxy([string]$FichierEnv) {
    # 2.0.3 (recette du 30/11, R9) : pour ${NO_PROXY} dans docker-compose.yml, docker compose préfère la valeur du
    # terminal (sous Ubuntu, celle des réglages du proxy : « localhost,127.0.0.0/8,::1 ») à celle du .env. Le service
    # argos perdait ainsi les exceptions de J-ed (db, redis, argos, ollama, web, 127.0.0.1). Elles sont mises en tête.
    if (-not $FichierEnv -or -not (Test-Path -LiteralPath $FichierEnv)) { return }
    $jed = ''
    foreach ($l in [System.IO.File]::ReadAllLines($FichierEnv, [System.Text.Encoding]::UTF8)) {
        if ($l -match '^\s*NO_PROXY\s*=(.*)$') { $jed = $Matches[1].Trim() }
    }
    if (-not $jed) { return }
    $liste = New-Object System.Collections.Generic.List[string]
    foreach ($e in (($jed + ',' + [Environment]::GetEnvironmentVariable('NO_PROXY')) -split ',')) {
        $e = $e.Trim()
        if ($e -and -not ($liste -contains $e)) { $liste.Add($e) }
    }
    [Environment]::SetEnvironmentVariable('NO_PROXY', ($liste -join ','))
}

function Donner-Proxy-A-Docker([string]$Adresse) {
    if (-not $SousLinux -or -not $Adresse) { return }
    foreach ($nom in @('HTTPS_PROXY', 'https_proxy', 'HTTP_PROXY', 'http_proxy')) {
        if ([Environment]::GetEnvironmentVariable($nom)) {
            Dire 'Proxy déjà réglé dans ce terminal : il est gardé pour les commandes docker.'
            return
        }
    }
    [Environment]::SetEnvironmentVariable('HTTP_PROXY', $Adresse)
    [Environment]::SetEnvironmentVariable('HTTPS_PROXY', $Adresse)
    if (-not ([Environment]::GetEnvironmentVariable('NO_PROXY') -or [Environment]::GetEnvironmentVariable('no_proxy'))) {
        [Environment]::SetEnvironmentVariable('NO_PROXY', 'localhost,127.0.0.1')
    }
    Dire "Proxy donné à la commande docker (constructions) : $Adresse"
}
$NomsProteges = @('japon-explorateur', 'japon-explorateur-essai')
$VersionMinimale = [version]'1.3.0'   # première version qui accepte AUTORISER_NOM_PROJET

# 2.0.1 : codes de sortie (voir l'aide du script), lus par l'aide et, plus tard, par l'assistant graphique.
$CodeArret = 1
$CodeAnnule = 2
$CodeConstruction = 3
$CodeRetourReussi = 4
$CodeRetourImpossible = 5

$script:AncienneArretee = $false
$script:SauvegardeLocale = $null
$script:Journal = $null
$script:Tampon = New-Object System.Collections.Generic.List[string]
$script:ImagesAnciennes = [ordered]@{}
$script:Reserves = [ordered]@{}        # 2.0.1-rc3 : nom de réserve des images qui vont être remplacées
$script:RemiseIncomplete = $false
$Utf8SansBom = New-Object System.Text.UTF8Encoding($false)
# 2.0.3 (Linux, décisions D4 et D5) : jamais en root (les fichiers de J-ed appartiendraient à root) ; le conteneur
# (utilisateur 1000) copie lui-même chaque sauvegarde dans le dossier des sauvegardes : il doit pouvoir y écrire.
# JED_UID_ACTUEL et JED_UID_CONTENEUR : réservés aux tests automatiques.
function Proteger-Fichier([string]$Chemin) {
    # 2.0.3 (Linux) : le fichier .env contient les secrets de l'installation ; il est réservé au compte de
    # l'utilisateur (lecture et écriture), comme le ferait « chmod 600 ». Sans effet sous Windows.
    if (-not $SousLinux -or -not (Test-Path -LiteralPath $Chemin)) { return }
    & chmod 600 -- $Chemin 2>$null
}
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

# --- Journal (2.0.1) --------------------------------------------------------------------------------------
function Ecrire-Journal([string]$Repere, [string]$Texte) {
    # Une ligne par événement : « AAAA-MM-JJ HH:MM:SS REPERE texte » ; les lignes de suite commencent par « | ».
    $heure = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $lignes = @(("$Texte" -replace "`r", '') -split "`n")
    $bloc = "$heure $Repere $($lignes[0])`r`n"
    for ($i = 1; $i -lt $lignes.Count; $i++) { $bloc += "    | $($lignes[$i])`r`n" }
    if ($script:Journal) {
        try { [System.IO.File]::AppendAllText($script:Journal, $bloc, $Utf8SansBom) } catch { }
    } else {
        $script:Tampon.Add($bloc)   # journal pas encore ouvert : écrit dès qu'il le sera
    }
}

function Ouvrir-Journal([string]$Dossier) {
    New-Item -ItemType Directory -Force -Path $Dossier -ErrorAction Stop | Out-Null
    $chemin = [System.IO.Path]::Combine($Dossier, "mise-a-jour-$(Get-Date -Format 'yyyyMMdd-HHmmss').log")
    [System.IO.File]::WriteAllText($chemin, ($script:Tampon -join ''), $Utf8SansBom)
    $script:Journal = $chemin
}

function Dire([string]$Message, [string]$Couleur) {
    if ($Couleur) { Write-Host $Message -ForegroundColor $Couleur } else { Write-Host $Message }
    Ecrire-Journal 'INFO' $Message
}

function Avertir([string]$Message) {
    Write-Host $Message -ForegroundColor Yellow
    Ecrire-Journal 'ATTENTION' $Message
}

function Terminer([int]$Code, [string]$Resume) {
    Ecrire-Journal 'FIN' "code=$Code $Resume"
    if ($script:Journal) { Write-Host "Journal de la mise à jour : $script:Journal" }
    exit $Code
}

function Arreter([string]$Message, [int]$Code = $CodeArret) {
    # Arrêt AVANT l'arrêt de l'ancienne version. Après, c'est Revenir qui s'en charge.
    if ($script:AncienneArretee) { Revenir $Message }
    Write-Host ''
    Write-Host "ARRÊT : $Message" -ForegroundColor Red
    Ecrire-Journal 'ERREUR' $Message
    if ($Code -eq $CodeConstruction -or $Code -eq $CodeAnnule) {
        Remettre-Images   # 2.0.1-rc2 : la construction a pu ré-étiqueter des images avant d'échouer
        if ($script:RemiseIncomplete) {
            Write-Host "Avant de redémarrer un jour cette installation, reconstruisez-la : « docker compose build » dans « $Actuel »." -ForegroundColor Yellow
        }
        Write-Host 'L''ancienne version est toujours en service : rien n''a été arrêté.' -ForegroundColor Yellow
        Write-Host "Le dossier de la nouvelle version ($Destination) peut être supprimé avant de relancer le script." -ForegroundColor Yellow
    } else {
        Write-Host 'L''installation actuelle n''a pas été modifiée.' -ForegroundColor Yellow
    }
    Terminer $Code 'arrêt sans changement de l''installation actuelle'
}

function Etape([string]$Message) {
    Write-Host ''
    Write-Host "== $Message" -ForegroundColor Cyan
    Ecrire-Journal 'ETAPE' $Message
}

function Docker-Dans {
    # Exécute docker dans le dossier indiqué et renvoie le code et la sortie (standard et erreurs).
    # -Discret : la sortie n'est pas écrite dans le journal (configuration complète, avec les mots de passe).
    param([string]$Dossier, [string[]]$Arguments, [switch]$Discret)
    Ecrire-Journal 'COMMANDE' "$Dossier > docker $($Arguments -join ' ')"
    # 2.0.3 (essais Windows du 27/11) : sans docker, PowerShell écrivait son propre message d'erreur (en anglais)
    # et $LASTEXITCODE gardait la valeur d'une commande précédente. Docker absent = code 127 et un texte clair.
    if (-not (Get-Command docker -CommandType Application -ErrorAction SilentlyContinue)) {
        $absent = "docker n'est pas reconnu : Docker Desktop n'est pas installé."
        if ($SousLinux) { $absent = "docker n'est pas reconnu : Docker n'est pas installé." }
        Ecrire-Journal 'RESULTAT' "code=127`n$absent"
        return [pscustomobject]@{ Code = 127; Texte = $absent }
    }
    Push-Location -LiteralPath $Dossier
    try {
        $sortie = & docker @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    # 2.0.1-rc2 : une ligne de la sortie d'erreur arrive comme ErrorRecord ; convertie telle quelle, une ligne VIDE
    # donnait « System.Management.Automation.RemoteException » (recette du 20/11/2026). On prend son texte.
    $lignes = $sortie | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" }
    }
    $texte = (@($lignes) -join "`n").Trim()
    if ($Discret) { Ecrire-Journal 'RESULTAT' "code=$code (sortie non journalisée)" }
    elseif ($texte) { Ecrire-Journal 'RESULTAT' "code=$code`n$texte" }
    else { Ecrire-Journal 'RESULTAT' "code=$code" }
    return [pscustomobject]@{ Code = $code; Texte = $texte }
}

function Ajouter-Env([string]$Fichier, [string[]]$Lignes) {
    # 2.0.4-rc4 (R17) : ajoute des lignes à la fin du .env (après une ligne vide), avec les fins de ligne du fichier :
    # Add-Content mêlait « `r`n » et « `n » sous Linux. Fichier sans fin de ligne : celles de l'ordinateur.
    $texte = [System.IO.File]::ReadAllText($Fichier)
    $fin = "`r`n"
    if ($texte -notmatch "`r`n" -and ($texte -match "`n" -or $SousLinux)) { $fin = "`n" }
    $debut = ''
    if ($texte.Length -gt 0 -and -not $texte.EndsWith("`n")) { $debut = $fin }
    [System.IO.File]::AppendAllText($Fichier, $debut + $fin + ($Lignes -join $fin) + $fin, (New-Object System.Text.UTF8Encoding($false)))
}

function Lire-Env([string]$Fichier, [string]$Nom) {
    # Comme Docker Compose : si une variable figure plusieurs fois, c'est la DERNIÈRE ligne qui compte.
    $valeur = ''
    foreach ($ligne in (Get-Content -LiteralPath $Fichier -Encoding UTF8)) {
        if ($ligne -match "^\s*$Nom\s*=(.*)$") { $valeur = $Matches[1].Trim() }
    }
    return $valeur
}

function Version-Archive([string]$Zip) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $z = [System.IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        $entree = $z.Entries | Where-Object { $_.FullName -eq 'VERSION' -or $_.FullName -match '^[^/]+/VERSION$' } |
            Select-Object -First 1
        if (-not $entree) { return $null }
        $lecteur = New-Object System.IO.StreamReader($entree.Open())
        try { return $lecteur.ReadToEnd().Trim() } finally { $lecteur.Close() }
    } finally {
        $z.Dispose()
    }
}

function Script-Different([string]$Zip) {
    # 2.0.0 (lot 6) : le script lancé est-il celui de l'archive ? Un ancien script garde d'anciens défauts
    # (16 novembre 2026 : celui du lot 0 ajoutait une ligne COMPOSE_PROFILES=hors-ligne à chaque mise à jour).
    if (-not $PSCommandPath) { return $false }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $z = [System.IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        $entree = $z.Entries | Where-Object { $_.FullName -match '^([^/]+/)?mettre-a-jour\.ps1$' } | Select-Object -First 1
        if (-not $entree) { return $false }
        $flux = $entree.Open()
        try {
            $sha = [System.Security.Cryptography.SHA256]::Create()
            $dansArchive = [System.BitConverter]::ToString($sha.ComputeHash($flux)).Replace('-', '')
        } finally { $flux.Close() }
    } finally { $z.Dispose() }
    $lance = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash
    return $dansArchive -ne $lance
}

function Images-Du-Dossier([string]$Dossier) {
    # Noms des images utilisées par l'installation du dossier (services des profils actifs du .env).
    $r = Docker-Dans $Dossier @('compose', 'config', '--images')
    if ($r.Code -ne 0) { return $null }
    $liste = @($r.Texte -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)
    return ,$liste   # la virgule garde un tableau, même vide ou d'un seul élément
}

function Id-Image([string]$Dossier, [string]$Nom) {
    # Identifiant de l'image (sha256:…), ou $null si elle n'existe pas sur cet ordinateur.
    # Format sans guillemets : Windows PowerShell 5.1 retire les guillemets doubles des arguments de docker.
    $r = Docker-Dans $Dossier @('image', 'inspect', '--format', '{{.Id}}', $Nom)
    if ($r.Code -ne 0) { return $null }
    return (($r.Texte -split "`n")[0]).Trim()
}

function Nom-Reserve([string]$Nom) {
    # « japon-explorateur:2.0.1 » → « japon-explorateur:2.0.1-avant-maj »
    if ($Nom -match ':[^/:]+$') { return "$Nom-avant-maj" }
    return "$($Nom):avant-maj"
}

function Remettre-Images {
    # Même numéro de version (versions candidates) : la construction reprend l'étiquette des images de l'ancienne
    # version, même si elle échoue ensuite (recette du 20/11/2026 : image Argos ré-étiquetée avant l'échec). On
    # rend à chaque étiquette l'image d'avant la mise à jour, relevée à l'étape 5. Sans relevé : rien à faire.
    # 2.0.1-rc3 : avec le stockage d'images récent de Docker (containerd, Docker 29), une image qui perd son
    # étiquette n'est plus retrouvable par son identifiant (recette du 23/11/2026) : on la remet à partir de son
    # nom de réserve (étape 5), à défaut par son identifiant.
    $script:RemiseIncomplete = $false
    foreach ($nom in @($script:ImagesAnciennes.Keys)) {
        $avant = $script:ImagesAnciennes[$nom]
        if ((Id-Image $Actuel $nom) -ne $avant) {
            $source = $avant
            if ($script:Reserves.Contains($nom)) { $source = $script:Reserves[$nom] }
            $t = Docker-Dans $Actuel @('tag', $source, $nom)
            if ($t.Code -eq 0) { Dire "Image $nom remise comme avant la mise à jour." }
            else {
                Avertir "Image $nom : impossible de remettre l'image d'avant la mise à jour ($($t.Texte))."
                $script:RemiseIncomplete = $true
            }
        }
    }
}

function Sante-Web([string]$Dossier) {
    # 2.0.1-rc2 : le serveur web répond-il ? Page de santé interrogée depuis le conteneur (comme le contrôle de
    # santé de Docker) : elle ne répond que si le serveur web tourne et joint la base (versions 2.0.0 et suivantes).
    return Docker-Dans $Dossier @('compose', 'exec', '-T', 'web', 'curl', '-fsS', 'http://localhost:8000/sante/')
}

function Revenir([string]$Raison) {
    # 2.0.1 : retour automatique à l'ancienne version, sans question. Aucune donnée n'est effacée.
    Write-Host ''
    Write-Host "ARRÊT : $Raison" -ForegroundColor Red
    Ecrire-Journal 'ERREUR' $Raison
    Etape 'Retour automatique à l''ancienne version'
    $arretNouvelle = Docker-Dans $Destination @('compose', 'down')
    if ($arretNouvelle.Code -ne 0) { Avertir "Arrêt de la nouvelle version incomplet : $($arretNouvelle.Texte)" }
    Remettre-Images
    if ($script:RemiseIncomplete) {
        # 2.0.1-rc3 : sans l'image d'avant, l'ancienne version redémarrerait avec le code de la nouvelle. On la
        # reconstruit depuis son propre dossier (le cache de Docker rend cela rapide, en général sans Internet).
        Dire 'Reconstruction de l''ancienne version depuis son dossier (une à quelques minutes)…'
        $reconstruction = Docker-Dans $Actuel @('compose', 'build')
        if ($reconstruction.Code -ne 0) { Avertir "Reconstruction de l'ancienne version impossible : $($reconstruction.Texte)" }
    }
    $relance = Docker-Dans $Actuel @('compose', 'up', '-d')
    $ok = $false
    if ($relance.Code -eq 0) {
        $fin = (Get-Date).AddSeconds($DelaiControle)
        while ($true) {
            if ($vA -ge [version]'2.0.0') {
                # 2.0.1-rc3 : comme au contrôle final, le serveur web doit répondre deux fois.
                if ((Sante-Web $Actuel).Code -eq 0) {
                    Start-Sleep -Seconds $DelaiStabilite
                    if ((Sante-Web $Actuel).Code -eq 0) { $ok = $true; break }
                }
            } else {
                # Versions 1.x : pas de page de santé ; le service web doit être en marche.
                $etatAncien = Docker-Dans $Actuel @('compose', 'ps', '--services', '--status', 'running')
                $enMarche = @($etatAncien.Texte -split "`n" | ForEach-Object { $_.Trim() })
                if ($etatAncien.Code -eq 0 -and $enMarche -contains 'web') { $ok = $true; break }
            }
            $reste = ($fin - (Get-Date)).TotalSeconds
            if ($reste -le 0) { break }
            Start-Sleep -Seconds ([int][Math]::Ceiling([Math]::Min(5, $reste)))
        }
    }
    $PortAncien = Lire-Env $EnvActuel 'WEB_PORT'
    if (-not $PortAncien) { $PortAncien = '8000' }
    Write-Host ''
    if ($ok) {
        Write-Host "Retour réussi : l'ancienne version ($VersionActuelle) est de nouveau en service, http://localhost:$PortAncien" -ForegroundColor Green
        Ecrire-Journal 'INFO' "Retour réussi : ancienne version $VersionActuelle en service."
        Write-Host "Aucune donnée n'a été effacée. Sauvegarde faite avant la mise à jour : $script:SauvegardeLocale"
        Write-Host "Le dossier de la nouvelle version ($Destination) peut être gardé pour comprendre l'échec, puis supprimé."
        Terminer $CodeRetourReussi 'nouvelle version en échec, retour à l''ancienne réussi'
    }
    Write-Host 'Le retour automatique à l''ancienne version n''a pas abouti. Aucune donnée n''a été effacée.' -ForegroundColor Red
    if ($relance.Code -ne 0) { Write-Host $relance.Texte }
    Write-Host 'Pour remettre l''ancienne version en service :' -ForegroundColor Yellow
    Write-Host "  1. dans « $Destination » : docker compose down" -ForegroundColor Yellow
    Write-Host "  2. dans « $Actuel » : docker compose up -d" -ForegroundColor Yellow
    if ($script:SauvegardeLocale) {
        Write-Host "  3. si l'ancienne version ne démarre pas (base déjà mise à jour), restaurez la sauvegarde :" -ForegroundColor Yellow
        Write-Host "     $script:SauvegardeLocale (guide d'installation, « Restaurer une sauvegarde »)" -ForegroundColor Yellow
    }
    Terminer $CodeRetourImpossible 'nouvelle version en échec, retour à l''ancienne impossible : intervention nécessaire'
}

Write-Host 'Mise à jour de J-ed' -ForegroundColor White
Ecrire-Journal 'INFO' "Mise à jour de J-ed ; archive : $Archive ; installation actuelle : $Actuel"

# --- 1. Contrôles ---------------------------------------------------------------------------------
Etape '1/7 Contrôles'

if ($SousLinux -and (Get-UidLinux) -eq 0) { Arreter $TexteRoot }
if (-not (Test-Path -LiteralPath $Archive -PathType Leaf)) { Arreter "archive introuvable : $Archive" }
$Archive = (Resolve-Path -LiteralPath $Archive).Path
if (-not (Test-Path -LiteralPath $Actuel -PathType Container)) { Arreter "dossier de l'installation actuelle introuvable : $Actuel" }
$Actuel = (Resolve-Path -LiteralPath $Actuel).Path
foreach ($f in @('docker-compose.yml', '.env', 'VERSION')) {
    if (-not (Test-Path -LiteralPath ([System.IO.Path]::Combine($Actuel, $f)))) {
        Arreter "« $f » absent de $Actuel : ce n'est pas le dossier d'une installation de J-ed."
    }
}
$EnvActuel = [System.IO.Path]::Combine($Actuel, '.env')

# 2.0.1 : le dossier des sauvegardes est connu dès le début, pour y écrire le journal de la mise à jour.
if (-not $DossierSauvegardes) { $DossierSauvegardes = Lire-Env $EnvActuel 'DOSSIER_SAUVEGARDES' }
if (-not $DossierSauvegardes) { $DossierSauvegardes = [System.IO.Path]::Combine((Split-Path -Parent $Actuel), 'sauvegardes') }
try {
    Ouvrir-Journal $DossierSauvegardes
} catch {
    Arreter "impossible d'écrire dans le dossier des sauvegardes $DossierSauvegardes : $($_.Exception.Message)"
}
Write-Host "Journal de la mise à jour : $script:Journal"
if ($SousLinux -and (Test-EcritureConteneur $DossierSauvegardes) -eq $false) {
    # 2.0.3 (Linux, D5) : pas un arrêt (la sauvegarde est copiée ici par ce script lui-même) ; mais la copie
    # automatique de J-ed (« Copie externe ») échouerait.
    Avertir ("Attention : J-ed (utilisateur 1000 de son conteneur) ne pourra pas écrire dans $DossierSauvegardes. " +
        "Pour le lui permettre : chmod o+rwx `"$DossierSauvegardes`"")
}

# Empreinte : « <archive>.sha256 » ou « <nom sans .zip>.sha256 », à côté de l'archive.
# 2.0.2 : ou le fichier donné par -Empreinte.
if ($Empreinte) {
    if (-not (Test-Path -LiteralPath $Empreinte -PathType Leaf)) {
        Arreter "fichier d'empreinte introuvable : $Empreinte"
    }
    $FichierEmpreinte = $Empreinte
} else {
    $CandidatsEmpreinte = @("$Archive.sha256", ([System.IO.Path]::ChangeExtension($Archive, '.sha256')))
    $FichierEmpreinte = $CandidatsEmpreinte | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $FichierEmpreinte) {
        Arreter "fichier d'empreinte absent (attendu : $($CandidatsEmpreinte[0])). Téléchargez-le avec l'archive."
    }
}
$Attendue = ((Get-Content -LiteralPath $FichierEmpreinte -Raw).Trim() -split '\s+')[0].ToLowerInvariant()
$Calculee = (Get-FileHash -LiteralPath $Archive -Algorithm SHA256).Hash.ToLowerInvariant()
if ($Attendue -ne $Calculee) {
    Arreter "empreinte de l'archive différente de celle attendue (archive incomplète, abîmée ou ancienne).`n  attendue : $Attendue`n  calculée : $Calculee"
}
Dire "Empreinte de l'archive vérifiée : $Calculee"

$VersionNouvelle = Version-Archive $Archive
$ScriptAncien = Script-Different $Archive
if ($ScriptAncien) {
    Avertir ("Attention : ce script de mise à jour n'est pas celui de l'archive ; il peut contenir d'anciens défauts. " +
        "Après la mise à jour, remplacez « $PSCommandPath » par le fichier mettre-a-jour.ps1 du nouveau dossier.")
}
if (-not $VersionNouvelle) { Arreter 'fichier VERSION introuvable dans l''archive : ce n''est pas une archive de J-ed.' }
$VersionActuelle = (Get-Content -LiteralPath ([System.IO.Path]::Combine($Actuel, 'VERSION')) -Raw).Trim()
try {
    $vN = [version]$VersionNouvelle
    $vA = [version]$VersionActuelle
} catch {
    Arreter "numéro de version illisible (actuelle : « $VersionActuelle », archive : « $VersionNouvelle »)."
}
if ($vN -lt $VersionMinimale) {
    Arreter "l'archive contient la version $VersionNouvelle : trop ancienne pour ce script (version $VersionMinimale au moins)."
}
if ($vN -lt $vA) {
    Arreter "l'archive contient la version $VersionNouvelle, plus ancienne que la version installée ($VersionActuelle). Pour revenir en arrière, suivez la procédure de retour de la version installée."
}
if ($vN -eq $vA) {
    Avertir "Attention : l'archive contient la même version que l'installation actuelle ($VersionActuelle) : réinstallation."
}
Dire "Version actuelle : $VersionActuelle ; nouvelle version : $VersionNouvelle"

$Projet = Lire-Env $EnvActuel 'COMPOSE_PROJECT_NAME'
if (-not $Projet) { Arreter 'COMPOSE_PROJECT_NAME absent du fichier .env actuel : impossible de retrouver les données.' }
if ($NomsProteges -contains $Projet) {
    $Autorisation = Lire-Env $EnvActuel 'AUTORISER_NOM_PROJET'
    if ($Autorisation -ne $Projet) {
        Arreter "le projet « $Projet » est protégé. Pour le mettre à jour en gardant ses données, ajoutez d'abord la ligne AUTORISER_NOM_PROJET=$Projet dans $EnvActuel, puis relancez ce script."
    }
    Avertir "Projet protégé « $Projet » : mise à jour autorisée par AUTORISER_NOM_PROJET."
}
Dire "Projet Docker : $Projet (ses volumes de données seront repris)"
# 2.0.3 (Linux) : proxy de l'installation (.env, repris tel quel dans la nouvelle version) donné à la commande docker.
$ProxyInstallation = Lire-Env $EnvActuel 'HTTPS_PROXY'
if (-not $ProxyInstallation) { $ProxyInstallation = Lire-Env $EnvActuel 'HTTP_PROXY' }
Donner-Proxy-A-Docker $ProxyInstallation

if (-not $Destination) {
    $Destination = [System.IO.Path]::Combine((Split-Path -Parent $Actuel), [System.IO.Path]::GetFileNameWithoutExtension($Archive))
}
$Destination = [System.IO.Path]::GetFullPath($Destination)
if ($Destination.TrimEnd('\', '/') -eq $Actuel.TrimEnd('\', '/')) {
    Arreter 'le dossier de destination est le dossier actuel : choisissez un nouveau dossier (-Destination).'
}
if (Test-Path -LiteralPath $Destination) {
    Arreter "le dossier de destination existe déjà : $Destination. Supprimez-le ou choisissez-en un autre (-Destination)."
}
$Parent = Split-Path -Parent $Destination
try {
    $essai = [System.IO.Path]::Combine($Parent, "jed-essai-ecriture-$PID.tmp")
    Set-Content -LiteralPath $essai -Value 'essai' -ErrorAction Stop
    Remove-Item -LiteralPath $essai -Force -ErrorAction Stop
} catch {
    Arreter "impossible d'écrire dans $Parent (dossier verrouillé ou protégé) : $($_.Exception.Message)"
}

if ((Docker-Dans $Actuel @('info') -Discret).Code -ne 0) {
    if ($SousLinux) { Arreter $TexteDockerLinux }
    Arreter 'Docker Desktop ne répond pas. Démarrez-le, attendez « Engine running », puis relancez ce script.'
}
$EnService = Docker-Dans $Actuel @('compose', 'ps', '--services', '--status', 'running')
if ($EnService.Code -ne 0) { Arreter "lecture de l'état des conteneurs impossible : $($EnService.Texte)" }
$Services = @($EnService.Texte -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($Services -notcontains 'web') {
    Arreter "l'installation actuelle n'est pas démarrée (service « web » arrêté). Démarrez-la (docker compose up -d dans $Actuel) pour que la sauvegarde puisse être faite."
}
$AvecArgos = $Services -contains 'argos'

# --- 2. Sauvegarde ----------------------------------------------------------------------------------
Etape '2/7 Sauvegarde de l''installation actuelle'

$Sauvegarde = Docker-Dans $Actuel @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'backup', '--verify')
Write-Host $Sauvegarde.Texte
# Les versions 1.2.0 et 1.3.0 affichent « Échec » sans code d'erreur : le texte est aussi contrôlé.
# Les motifs tolèrent un accent abîmé (1 à 3 caractères à la place de « é » ou « É ») : ceinture et bretelles.
if ($Sauvegarde.Code -ne 0 -or $Sauvegarde.Texte -notmatch 'Termin.{1,3}e : ' -or $Sauvegarde.Texte -notmatch 'Int.{1,3}grit.{1,3} v.{1,3}rifi' -or $Sauvegarde.Texte -cmatch '(?m)^.{1,3}chec :') {
    Arreter 'la sauvegarde a échoué (message ci-dessus) : rien n''a été mis à jour.'
}
if ($Sauvegarde.Texte -notmatch 'Termin.{1,3}e : (\S+\.tar)') { Arreter 'chemin de la sauvegarde introuvable dans la réponse.' }
$CheminDocker = $Matches[1]
$NomSauvegarde = Split-Path -Leaf $CheminDocker

$CopieLocale = [System.IO.Path]::Combine($DossierSauvegardes, $NomSauvegarde)
if (-not (Test-Path -LiteralPath $CopieLocale)) {
    $copie = Docker-Dans $Actuel @('compose', 'cp', "web:$CheminDocker", $CopieLocale)
    if ($copie.Code -ne 0 -or -not (Test-Path -LiteralPath $CopieLocale)) {
        Arreter "copie de la sauvegarde hors de Docker impossible : $($copie.Texte)"
    }
}
$EmpreinteDocker = Docker-Dans $Actuel @('compose', 'exec', '-T', 'web', 'sha256sum', $CheminDocker)
$EmpreinteLocale = (Get-FileHash -LiteralPath $CopieLocale -Algorithm SHA256).Hash.ToLowerInvariant()
if ($EmpreinteDocker.Code -ne 0 -or (($EmpreinteDocker.Texte -split '\s+')[0]).ToLowerInvariant() -ne $EmpreinteLocale) {
    Arreter "la copie de la sauvegarde ($CopieLocale) ne correspond pas à l'original."
}
$script:SauvegardeLocale = $CopieLocale
Dire "Sauvegarde copiée et vérifiée : $CopieLocale" 'Green'

# --- 3. Décompression ---------------------------------------------------------------------------------
Etape '3/7 Décompression de la nouvelle version'

$Partiel = "$Destination.partiel"
if (Test-Path -LiteralPath $Partiel) { Remove-Item -LiteralPath $Partiel -Recurse -Force }
try {
    Expand-Archive -LiteralPath $Archive -DestinationPath $Partiel -ErrorAction Stop
} catch {
    Arreter "décompression impossible : $($_.Exception.Message)"
}
$Racine = $Partiel
if (-not (Test-Path -LiteralPath ([System.IO.Path]::Combine($Partiel, 'docker-compose.yml')))) {
    $sous = @(Get-ChildItem -LiteralPath $Partiel -Directory)
    if ($sous.Count -eq 1 -and (Test-Path -LiteralPath ([System.IO.Path]::Combine($sous[0].FullName, 'docker-compose.yml')))) {
        $Racine = $sous[0].FullName
    } else {
        Arreter 'docker-compose.yml introuvable dans l''archive.'
    }
}
try {
    Move-Item -LiteralPath $Racine -Destination $Destination -ErrorAction Stop
    if (Test-Path -LiteralPath $Partiel) { Remove-Item -LiteralPath $Partiel -Recurse -Force }
} catch {
    Arreter "impossible de créer $Destination : $($_.Exception.Message)"
}
Dire "Nouvelle version dans : $Destination"

# --- 4. Fichier .env ------------------------------------------------------------------------------------
Etape '4/7 Reprise du fichier .env'

$EnvNouveau = [System.IO.Path]::Combine($Destination, '.env')
Copy-Item -LiteralPath $EnvActuel -Destination $EnvNouveau
Proteger-Fichier $EnvNouveau
Aligner-ExceptionsProxy $EnvNouveau
if ($PSBoundParameters.ContainsKey('DossierSauvegardes') -and -not (Lire-Env $EnvNouveau 'DOSSIER_SAUVEGARDES')) {
    $ouVisible = 'visible dans Windows'
    if ($SousLinux) { $ouVisible = 'visible sur l''ordinateur' }   # 2.0.3
    Ajouter-Env $EnvNouveau @("# Ajouté par mettre-a-jour.ps1 : copie des sauvegardes $ouVisible", "DOSSIER_SAUVEGARDES=$DossierSauvegardes")
}
# 2.0.4 (lot 3) : système de l'ordinateur (nom et manifeste des sauvegardes). Écrit ou corrigé à chaque mise à jour :
# un .env venu d'un autre ordinateur (migration) prend ainsi le bon système.
$SystemeIci = 'windows'
if ($SousLinux) { $SystemeIci = 'linux' }
if ((Lire-Env $EnvNouveau 'JED_SYSTEME') -ne $SystemeIci) {
    $TexteEnv = [System.IO.File]::ReadAllText($EnvNouveau)
    if ($TexteEnv -match '(?m)^\s*JED_SYSTEME\s*=') {
        # Ligne présente avec un autre système : seule cette ligne change (fins de ligne gardées).
        $TexteEnv = [regex]::Replace($TexteEnv, '(?m)^\s*JED_SYSTEME\s*=[^\r\n]*', "JED_SYSTEME=$SystemeIci")
        [System.IO.File]::WriteAllText($EnvNouveau, $TexteEnv, (New-Object System.Text.UTF8Encoding($false)))
    } else {
        Ajouter-Env $EnvNouveau @("# Ajouté par mettre-a-jour.ps1 : système de l'ordinateur (nom des sauvegardes)", "JED_SYSTEME=$SystemeIci")
    }
    Proteger-Fichier $EnvNouveau
}
# 2.0.0 (lot 7) : Argos fait partie de l'installation standard. La ligne COMPOSE_PROFILES le démarre avec J-ed ;
# elle n'est ajoutée que si elle manque. Laissée vide (« COMPOSE_PROFILES= »), elle désactive Argos : respecté.
$LigneProfils = @(Get-Content -LiteralPath $EnvNouveau -Encoding UTF8 | Where-Object { $_ -match '^\s*COMPOSE_PROFILES\s*=' })
$Profils = Lire-Env $EnvNouveau 'COMPOSE_PROFILES'
if ($LigneProfils.Count -gt 1) {
    Avertir "Attention : la ligne COMPOSE_PROFILES figure $($LigneProfils.Count) fois dans .env ; seule la dernière compte (COMPOSE_PROFILES=$Profils). Gardez-en une seule."
}
if ($LigneProfils.Count -eq 0) {
    Ajouter-Env $EnvNouveau @('# Ajouté par mettre-a-jour.ps1 : Argos (traduction hors ligne) démarre avec J-ed. Pour ne pas le démarrer',
        '# (poste à mémoire limitée), laissez la ligne vide : COMPOSE_PROFILES=', 'COMPOSE_PROFILES=argos')
    Dire 'Argos fait désormais partie de l''installation standard : ligne COMPOSE_PROFILES=argos ajoutée au nouveau .env.'
    $Profils = 'argos'
} elseif ($Profils -notmatch '(^|,)\s*(argos|hors-ligne)\s*(,|$)') {
    Avertir "Argos reste désactivé (COMPOSE_PROFILES=$Profils dans .env) : il ne sera pas démarré."
    if ($AvecArgos) { Avertir 'Il était pourtant en service : ajoutez « argos » à cette ligne pour le garder.' }
}
# La configuration complète contient les mots de passe du .env : sa sortie n'est pas journalisée.
$Config = Docker-Dans $Destination @('compose', 'config', '--format', 'json') -Discret
if ($Config.Code -ne 0) { Arreter "configuration de la nouvelle version invalide (commande « docker compose config » dans $Destination)." }
$ConfigNouvelle = $null
try { $ConfigNouvelle = $Config.Texte | ConvertFrom-Json } catch { }
$Nom = ''
if ($ConfigNouvelle) { $Nom = [string]$ConfigNouvelle.name }
if ($Nom -ne $Projet) { Arreter "nom de projet inattendu dans la nouvelle configuration (« $Nom » au lieu de « $Projet »)." }
Dire 'Fichier .env repris ; configuration valide.'

# --- 5. Construction, pendant que l'ancienne version reste en service (2.0.1) ----------------------------
Etape '5/7 Construction de la nouvelle version (l''ancienne reste en service)'

# Images de l'ancienne version, relevées pour pouvoir revenir en arrière sans rien reconstruire. Avec le même
# numéro de version (versions candidates), la construction reprend l'étiquette : le retour la remettra.
$ImagesActuelles = Images-Du-Dossier $Actuel
if ($null -eq $ImagesActuelles) {
    Avertir 'Images de la version actuelle impossibles à lister : en cas de retour, Docker devra peut-être les reconstruire.'
} else {
    $absentes = @()
    foreach ($nom in $ImagesActuelles) {
        $id = Id-Image $Actuel $nom
        if ($id) { $script:ImagesAnciennes[$nom] = $id } else { $absentes += $nom }
    }
    if ($absentes.Count -gt 0) {
        Avertir "Image(s) de la version actuelle introuvable(s) sur cet ordinateur : $($absentes -join ', '). En cas de retour, Docker devra les reconstruire ou les télécharger."
    }
}
# 2.0.1-rc3 : images que la construction va remplacer (même nom des deux côtés : même numéro de version). Elles
# reçoivent d'abord un nom de réserve, qui les garde sur l'ordinateur et permet de les remettre en cas de retour.
$Construites = @()
if ($ConfigNouvelle -and $ConfigNouvelle.services) {
    foreach ($service in $ConfigNouvelle.services.PSObject.Properties) {
        if ($service.Value.build -and $service.Value.image) { $Construites += [string]$service.Value.image }
    }
}
foreach ($nom in @($script:ImagesAnciennes.Keys)) {
    if ($Construites -contains $nom) {
        $reserve = Nom-Reserve $nom
        $t = Docker-Dans $Actuel @('tag', $nom, $reserve)
        if ($t.Code -eq 0) {
            $script:Reserves[$nom] = $reserve
            Dire "Même numéro de version : l'image $nom est mise de côté sous le nom $reserve, pour un éventuel retour."
        } else {
            Avertir "Image $nom : nom de réserve impossible ($($t.Texte)). En cas de retour, l'ancienne version sera reconstruite."
        }
    }
}

Dire 'Construction de la nouvelle version (plusieurs minutes la première fois). L''ancienne version reste utilisable pendant ce temps…'
$Construction = Docker-Dans $Destination @('compose', 'build')
if ($Construction.Code -ne 0) {
    $fin = $Construction.Texte
    if ($fin.Length -gt 3000) { $fin = '…' + $fin.Substring($fin.Length - 3000) }
    Write-Host $fin
    Arreter ("construction de la nouvelle version impossible (message ci-dessus). Le plus souvent, Docker ne joint pas " +
        "Internet : essayez « docker pull python:3.12-slim-bookworm » ; derrière un proxy, voyez l'aide « Mettre à jour J-ed ».") $CodeConstruction
}
$ImagesNouvelles = Images-Du-Dossier $Destination
if ($null -eq $ImagesNouvelles) { Arreter 'images de la nouvelle version impossibles à lister (docker compose config --images).' $CodeConstruction }
$Manquantes = @($ImagesNouvelles | Where-Object { -not (Id-Image $Destination $_) })
if ($Manquantes.Count -gt 0) {
    # Images fournies telles quelles (base de données, Redis, IA locale) absentes de cet ordinateur : téléchargées
    # maintenant, avant d'arrêter quoi que ce soit.
    Dire "Téléchargement des images manquantes : $($Manquantes -join ', ')…"
    $null = Docker-Dans $Destination @('compose', 'pull', '--ignore-buildable')
    $Manquantes = @($ImagesNouvelles | Where-Object { -not (Id-Image $Destination $_) })
    if ($Manquantes.Count -gt 0) {
        Arreter ("image(s) introuvable(s) : $($Manquantes -join ', '). Docker ne joint sans doute pas Internet : essayez " +
            "« docker pull python:3.12-slim-bookworm » ; derrière un proxy, voyez l'aide « Mettre à jour J-ed ».") $CodeConstruction
    }
}
Dire 'Nouvelle version prête : toutes ses images sont sur cet ordinateur.' 'Green'

# --- 6. Arrêt de l'ancienne version, démarrage de la nouvelle -------------------------------------------------
Etape '6/7 Arrêt de l''ancienne version et démarrage de la nouvelle'

if (-not $Oui) {
    # 2.0.2 : repère QUESTION dans le journal (l'assistant J-ed affiche alors sa boîte de dialogue), et lecture de
    # la réponse sur l'entrée standard quand un programme la fournit (Read-Host n'y est pas fiable sous Windows
    # PowerShell 5.1).
    $question = "L'ancienne version va être arrêtée (aucune donnée effacée). Taper OUI pour continuer"
    Ecrire-Journal 'QUESTION' 'OUI pour arrêter l''ancienne version et démarrer la nouvelle'
    $viaAssistant = [Console]::IsInputRedirected
    if ($viaAssistant) {
        # 2.0.2-rc5 (R11) : la question est posée par l'assistant J-ed (bouton « Oui ») : ne pas afficher
        # « Taper OUI » ici, l'utilisateur n'a rien à taper.
        $reponse = [Console]::In.ReadLine()
    } else {
        $reponse = Read-Host $question
    }
    if ($null -eq $reponse) { $reponse = '' }
    if ($reponse.Trim() -ne 'OUI') {
        Ecrire-Journal 'REPONSE' 'refus'
        if ($viaAssistant) { Write-Host 'Confirmation refusée dans l''assistant J-ed.' }
        Arreter 'mise à jour annulée à votre demande.' $CodeAnnule
    }
    Ecrire-Journal 'REPONSE' 'OUI'
    if ($viaAssistant) {
        # 2.0.3 : sous Linux, la réponse est tapée dans le menu de l'assistant (« o »), pas un clic.
        if ($SousLinux) { Write-Host 'Confirmation donnée dans l''assistant J-ed (réponse « oui »).' }
        else { Write-Host 'Confirmation donnée dans l''assistant J-ed (clic sur « Oui »).' }
    }
}
$script:AncienneArretee = $true
$arret = Docker-Dans $Actuel @('compose', 'down')
if ($arret.Code -ne 0) { Revenir "arrêt de l'ancienne version incomplet : $($arret.Texte)" }

# Les services démarrés (Argos compris) sont ceux que décide le fichier .env (COMPOSE_PROFILES). Pas de
# reconstruction : les images ont été construites à l'étape 5.
Dire 'Démarrage de la nouvelle version…'
$lancement = Docker-Dans $Destination @('compose', 'up', '-d')
if ($lancement.Code -ne 0) { Revenir "démarrage de la nouvelle version impossible :`n$($lancement.Texte)" }

# --- 7. Contrôle final ------------------------------------------------------------------------------------
Etape '7/7 Contrôle final'

# 2.0.1-rc2 : deux conditions. (1) etat_installation : version attendue et base à jour. (2) le serveur web lui-même
# répond à sa page de santé, deux fois à $DelaiStabilite s d'intervalle. Recette du 20/11/2026 : (1) seule a répondu
# « tout va bien » pendant les secondes où le conteneur préparait la base, juste avant de s'arrêter.
$fin = (Get-Date).AddSeconds($DelaiControle)
$etat = $null
$reussi = $false
$dernier = ''
while ($true) {
    $r = Docker-Dans $Destination @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'etat_installation', '--json')
    $lu = $null
    $debut = $r.Texte.IndexOf('{')
    $finJson = $r.Texte.LastIndexOf('}')
    if ($debut -ge 0 -and $finJson -gt $debut) {
        try { $lu = $r.Texte.Substring($debut, $finJson - $debut + 1) | ConvertFrom-Json } catch { $lu = $null }
    }
    $etatOk = $false
    if ($lu -and $lu.version -eq $VersionNouvelle) {
        $base = $lu.controles | Where-Object { $_.cle -eq 'base' } | Select-Object -First 1
        $etatOk = ($base -and $base.niveau -eq 'ok')
    }
    if (-not $etatOk) {
        $dernier = $r.Texte
    } else {
        $s1 = Sante-Web $Destination
        if ($s1.Code -ne 0) {
            $dernier = "le serveur web ne répond pas (page /sante/) : $($s1.Texte)"
        } else {
            Dire "Le serveur web répond ; nouveau contrôle dans $DelaiStabilite s…"
            Start-Sleep -Seconds $DelaiStabilite
            $s2 = Sante-Web $Destination
            if ($s2.Code -eq 0) { $etat = $lu; $reussi = $true; break }
            $dernier = "le serveur web a cessé de répondre (page /sante/) : $($s2.Texte)"
        }
    }
    $reste = ($fin - (Get-Date)).TotalSeconds
    if ($reste -le 0) { break }
    Start-Sleep -Seconds ([int][Math]::Ceiling([Math]::Min(10, $reste)))
}
if (-not $reussi) { Revenir "la nouvelle version ne répond pas correctement après $DelaiControle s. Dernière réponse :`n$dernier" }

foreach ($c in $etat.controles) {
    $couleur = 'Gray'
    if ($c.niveau -eq 'ok') { $couleur = 'Green' } elseif ($c.niveau -eq 'warning') { $couleur = 'Yellow' } elseif ($c.niveau -eq 'error') { $couleur = 'Red' }
    Dire ("  {0} : {1}" -f $c.libelle, $c.resume) $couleur
}
$Port = Lire-Env $EnvNouveau 'WEB_PORT'
if (-not $Port) { $Port = '8000' }
Write-Host ''
Dire "Mise à jour terminée : J-ed $VersionNouvelle, http://localhost:$Port" 'Green'
Dire "Sauvegarde faite avant la mise à jour : $CopieLocale"
Dire "L'ancien dossier ($Actuel) n'a pas été modifié ; gardez-le jusqu'à ce que la nouvelle version vous convienne."
if ($ScriptAncien) {
    Avertir "Rappel : copiez « $([System.IO.Path]::Combine($Destination, 'mettre-a-jour.ps1')) » à la place de « $PSCommandPath » pour les prochaines mises à jour."
}
Terminer 0 'mise à jour réussie'
