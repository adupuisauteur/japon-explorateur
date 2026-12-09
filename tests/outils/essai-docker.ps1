<#
.SYNOPSIS
    Essai complet de J-ed avec le VRAI Docker, sous Linux (outil de recette, pas une fonction de J-ed).

.DESCRIPTION
    Sert aux « Essais Docker » de GitHub (.github/workflows/essais-docker.yml) : une machine Ubuntu de GitHub, avec
    Docker et PowerShell 7, sous un compte ordinaire. Données fictives uniquement ; aucun secret.

    Déroulé (chaque étape vérifie un code de sortie ou un état réel) :
      E1  installation par installer-j-ed.ps1 (sans Argos) ; .env réservé au compte, journaux limités ;
      E2  compte administrateur fictif et jeu d'essai (notices fictives) ;
      E3  vérification par verifier-j-ed.ps1 ;
      E4  sauvegarde par le module de l'assistant (copiée dans le dossier des sauvegardes) ;
      E5  mise à jour « construction impossible » : code 3, l'ancienne version répond toujours ;
      E6  mise à jour « démarrage impossible » : code 4 (retour automatique), mêmes notices ;
      E7  mise à jour réussie : code 0, nouvelle version en service, mêmes notices, mêmes protections ;
      E8  restauration de la sauvegarde dans une NOUVELLE installation : mêmes notices ;
      E9  vérification après migration (verifier-migration.ps1) de cette nouvelle installation ;
      E10 réinitialisation de cette installation d'essai : base vide ;
      E11 menu texte (j-ed.sh) : les installations sont listées, en marche.

    Scénarios « depuis-2.0.2 » et « depuis-2.0.3 » (-Scenario depuis-2.0.3), comme sur la machine de l'utilisateur :
      D1  la version publiée est téléchargée depuis sa page de version GitHub (empreinte contrôlée) ;
      D2  elle est installée par SON installer-j-ed.ps1, avec un compte et le jeu d'essai fictifs ;
      D3  elle est mise à jour dans la version du dépôt PAR LE MENU (j-ed.sh), réponses données comme au clavier ;
      D4  nouvelle version en service, mêmes notices, .env réservé au compte, journaux limités, système de
          l'ordinateur écrit dans le .env (2.0.4), « Vérifier ».

    Avec -Proxy (scénario « proxy ») : les installations reçoivent ce proxy (comme le menu le fait), et rien
    d'autre ne le connaît (le terminal n'a pas de proxy, comme dans la recette). L'accès direct à Internet doit
    avoir été coupé avant (tests/outils/reseau-proxy-essai.sh) : l'outil le vérifie d'abord.

    Par sécurité, l'outil refuse de tourner ailleurs que sur GitHub (variable GITHUB_ACTIONS), sauf avec
    -MachineDEssai : il crée des installations et en réinitialise une.

.PARAMETER Dossier
    Dossier de travail (installations, sauvegardes, archives, journaux).

.PARAMETER Scenario
    complet (par défaut : E1 à E11), depuis-2.0.2 ou depuis-2.0.3 (D1 à D4).

.PARAMETER Proxy
    Adresse du proxy d'essai (http://adresse:port) ; vide : aucun proxy.

.PARAMETER ProxyDansUbuntu
    Avec -Proxy : le proxy est réglé dans les réglages d'Ubuntu (gsettings, mode « Manuel », comme Paramètres →
    Réseau → Proxy réseau) et le menu doit le trouver seul. Il faut une session D-Bus (dbus-run-session).

.PARAMETER Port
    Premier port utilisé (le suivant sert à la seconde installation).
#>
[CmdletBinding()]
param(
    [string]$Dossier,
    [int]$Port = 8061,
    [ValidateSet('complet', 'depuis-2.0.2', 'depuis-2.0.3', 'depuis-2.0.4')][string]$Scenario = 'complet',
    [string]$Proxy = '',
    [switch]$ProxyDansUbuntu,
    [switch]$MachineDEssai
)

$ErrorActionPreference = 'Continue'
if ($env:GITHUB_ACTIONS -ne 'true' -and -not $MachineDEssai) {
    Write-Host 'ARRÊT : cet outil crée des installations et en réinitialise une ; il tourne sur GitHub, ou avec -MachineDEssai sur une machine d''essai.' -ForegroundColor Red
    exit 2
}
$Racine = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (-not $Dossier) {
    $base = $env:RUNNER_TEMP
    if (-not $base) { $base = [System.IO.Path]::GetTempPath() }
    $Dossier = [System.IO.Path]::Combine($base, 'essai-docker')
}
New-Item -ItemType Directory -Force -Path $Dossier | Out-Null
$Dossier = (Resolve-Path -LiteralPath $Dossier).Path
$Journaux = [System.IO.Path]::Combine($Dossier, 'journaux')
New-Item -ItemType Directory -Force -Path $Journaux | Out-Null
$Version = (Get-Content -LiteralPath ([System.IO.Path]::Combine($Racine, 'VERSION')) -Raw).Trim()
Import-Module ([System.IO.Path]::Combine($Racine, 'assistant', 'AssistantJed.psm1')) -Force

$script:Echecs = New-Object System.Collections.Generic.List[string]
$script:Installations = New-Object System.Collections.Generic.List[string]

function Etape([string]$Texte) {
    Write-Host ''
    Write-Host "==== $Texte" -ForegroundColor Cyan
    if ($env:GITHUB_ACTIONS -eq 'true') { Write-Host "::notice::$Texte" }
}

function Verifier([bool]$Condition, [string]$Texte) {
    if ($Condition) { Write-Host "  OK : $Texte" -ForegroundColor Green; return }
    Write-Host "  ÉCHEC : $Texte" -ForegroundColor Red
    if ($env:GITHUB_ACTIONS -eq 'true') { Write-Host "::error::$Texte" }
    $script:Echecs.Add($Texte)
}

function Lancer([string]$Script, [string[]]$Arguments, [string]$Entree = '', [string]$Ici = $Dossier) {
    # Lance un script PowerShell de J-ed comme le fait l'assistant ; sortie affichée et gardée dans un journal.
    $nom = [System.IO.Path]::GetFileNameWithoutExtension($Script)
    $journal = [System.IO.Path]::Combine($Journaux, "$nom-$(Get-Date -Format 'HHmmss').txt")
    Push-Location -LiteralPath $Ici
    try {
        if ($Entree) { $Entree | & pwsh -NoProfile -File $Script @Arguments 2>&1 | Tee-Object -FilePath $journal | Out-Host }
        else { & pwsh -NoProfile -File $Script @Arguments 2>&1 | Tee-Object -FilePath $journal | Out-Host }
        return $LASTEXITCODE
    } finally { Pop-Location }
}

function Docker-Dans([string]$Ici, [string[]]$Arguments) {
    Push-Location -LiteralPath $Ici
    try {
        $sortie = & docker @Arguments 2>&1
        return [pscustomobject]@{ Code = $LASTEXITCODE; Texte = (($sortie | ForEach-Object { "$_" }) -join "`n").Trim() }
    } finally { Pop-Location }
}

function Test-Sante([string]$Ici, [int]$Secondes = 240) {
    # Page de santé du serveur web, interrogée dans le conteneur (comme mettre-a-jour.ps1), jusqu'à réponse.
    $fin = (Get-Date).AddSeconds($Secondes)
    do {
        $r = Docker-Dans $Ici @('compose', 'exec', '-T', 'web', 'curl', '-fsS', 'http://localhost:8000/sante/')
        if ($r.Code -eq 0) { return $true }
        Start-Sleep -Seconds 5
    } while ((Get-Date) -lt $fin)
    return $false
}

function Get-NombreNotices([string]$Ici) {
    $r = Docker-Dans $Ici @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'shell', '-c',
        'from apps.catalog.models import Record; print("NOTICES=%d" % Record.objects.count())')
    if ($r.Texte -match 'NOTICES=(\d+)') { return [int]$Matches[1] }
    Write-Host $r.Texte
    return -1
}

function Test-Protections([string]$Ici, [string]$Quand) {
    # Corrections d'après la rc1 : .env réservé au compte (600) ; journaux de chaque conteneur limités (10 Mo × 3).
    $mode = (& stat -c '%a' -- ([System.IO.Path]::Combine($Ici, '.env')) 2>$null | Select-Object -First 1)
    Verifier ("$mode".Trim() -eq '600') "$Quand : .env réservé au compte (droits $("$mode".Trim()), attendus 600)"
    $ids = @((Docker-Dans $Ici @('compose', 'ps', '-q')).Texte -split "`n" | Where-Object { $_.Trim() })
    $limites = @(foreach ($id in $ids) {
        (Docker-Dans $Ici @('inspect', '--format', '{{.Name}} {{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "max-size"}} {{index .HostConfig.LogConfig.Config "max-file"}}', $id.Trim())).Texte
    })
    $limites | ForEach-Object { Write-Host "    $_" }
    $bonnes = @($limites | Where-Object { $_ -match ' json-file 10m 3$' })
    Verifier ($ids.Count -gt 0 -and $bonnes.Count -eq $ids.Count) "$Quand : journaux limités à 10 Mo × 3 ($($bonnes.Count) conteneur(s) sur $($ids.Count))"
}

function New-DonneesEssai([string]$Ici) {
    # Compte administrateur fictif (mot de passe aléatoire, jamais réutilisé) et jeu d'essai ; renvoie le nombre de notices.
    $motFictif = 'Essai-' + [guid]::NewGuid().ToString('N')
    $r = Docker-Dans $Ici @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'shell', '-c',
        "from apps.accounts.models import User; User.objects.create_user('admin-essai', password='$motFictif', role='admin'); print('COMPTE=' + 'cree')")
    # Le texte attendu n'apparaît pas tel quel dans la commande : un message d'erreur qui la répète ne passe pas pour une réussite.
    Verifier ($r.Code -eq 0 -and $r.Texte -match 'COMPTE=cree') 'compte administrateur fictif créé'
    $r = Docker-Dans $Ici @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'jeu_essai', '--charger')
    Write-Host $r.Texte
    Verifier ($r.Code -eq 0) 'jeu d''essai chargé'
    $n = Get-NombreNotices $Ici
    Verifier ($n -gt 0) "notices présentes ($n)"
    return $n
}

function New-ClesEssai([string]$Ici) {
    # 2.0.4 (lot 1) : deux clés d'API fictives (IA et DeepL) du compte fictif, chiffrées par J-ed lui-même.
    $r = Docker-Dans $Ici @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'shell', '-c',
        ("from apps.accounts.models import User; from apps.ai.crypto import encrypt_secret; " +
         "from apps.ai.models import AIProviderCredential; from apps.translation.models import EngineSetting; " +
         "u = User.objects.get(username='admin-essai'); " +
         "AIProviderCredential.objects.create(user=u, provider='openai', status='untested', encrypted_key=encrypt_secret('sk-fictif-essai-docker-0000')); " +
         "EngineSetting.objects.create(user=u, engine='deepl', plan='free', status='untested', encrypted_key=encrypt_secret('deepl-fictif-essai-docker:fx')); " +
         "print('CLES=' + 'creees')"))
    Verifier ($r.Code -eq 0 -and $r.Texte -match 'CLES=creees') 'deux clés d''API fictives enregistrées'
}

function Get-EtatCles([string]$Ici) {
    # 2.0.4 (lot 1) : bilan des clés d'API (lecture seule) et nombre de notifications « clés d'API ».
    $r = Docker-Dans $Ici @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'verifier_cles_api', '--compter', '--json')
    $etat = $null
    foreach ($l in ($r.Texte -split "`n")) { if ($l.Trim().StartsWith('{')) { try { $etat = $l | ConvertFrom-Json } catch { $etat = $null } } }
    $n = Docker-Dans $Ici @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'shell', '-c',
        'from apps.notifications.models import Notification; print("NOTES=%d" % Notification.objects.filter(event_type="api_keys").count())')
    $notes = -1
    if ($n.Texte -match 'NOTES=(\d+)') { $notes = [int]$Matches[1] }
    if (-not $etat) { Write-Host $r.Texte; return [pscustomobject]@{ total = -1; illisibles = -1; a_ressaisir = -1; Notes = $notes } }
    $etat | Add-Member -NotePropertyName Notes -NotePropertyValue $notes
    Write-Host "  Clés d'API : $($etat.total) en tout, $($etat.illisibles) illisible(s), $($etat.a_ressaisir) à ressaisir ; $notes notification(s)"
    return $etat
}

function Test-ReseauHttps([string]$Ip, [int]$PortReseau, [string]$Cert, [string]$Quand) {
    # 2.0.4 (lot 2) : J-ed répond en HTTPS sur l'adresse IP de la machine, avec le certificat copié (comme l'autre PC).
    $code = "$(& curl --noproxy '*' -sS -m 20 --cacert $Cert -o /dev/null -w '%{http_code}' "https://${Ip}:$PortReseau/sante/" 2>&1)"
    Verifier ($code -eq '200') "$Quand : https://${Ip}:$PortReseau répond, certificat de J-ed reconnu (HTTP $code)"
}

function Get-SortieVerification {
    # 2.0.4 (lot 2b) : ce qu'a affiché le dernier verifier-j-ed.ps1 lancé par Lancer (son journal).
    $j = Get-ChildItem -LiteralPath $Journaux -Filter 'verifier-j-ed-*.txt' -File | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $j) { return '' }
    return [System.IO.File]::ReadAllText($j.FullName)
}

function Test-SanteArgos([string]$Ici, [string]$Quand) {
    # Docker juge-t-il le conteneur Argos en bonne santé ? (son contrôle interroge 127.0.0.1 dans le conteneur)
    $id = ((Docker-Dans $Ici @('compose', 'ps', '-q', 'argos')).Texte -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
    if (-not $id) { Verifier $false "$Quand : conteneur Argos introuvable"; return }
    $etat = ''
    for ($i = 0; $i -lt 40; $i++) {
        $etat = (Docker-Dans $Ici @('inspect', '--format', '{{.State.Health.Status}}', $id.Trim())).Texte.Trim()
        if ($etat -eq 'healthy') { break }
        Start-Sleep -Seconds 10
    }
    if ($etat -ne 'healthy') {
        Write-Host (Docker-Dans $Ici @('inspect', '--format', '{{json .State.Health}}', $id.Trim())).Texte
        Write-Host (Docker-Dans $Ici @('exec', $id.Trim(), 'sh', '-c', 'echo "NO_PROXY=$NO_PROXY"')).Texte
    }
    Verifier ($etat -eq 'healthy') "$Quand : Docker juge Argos en bonne santé (état : $etat)"
}

function Get-ArgumentsProxy {
    if ($Proxy) { return @('-Proxy', $Proxy) }
    return @()
}

function Test-ProxyEnv([string]$Ici, [string]$Quand) {
    if (-not $Proxy) { return }
    $lignes = @(Get-Content -LiteralPath ([System.IO.Path]::Combine($Ici, '.env')) -Encoding UTF8)
    Verifier (($lignes -contains "HTTPS_PROXY=$Proxy") -and ($lignes -contains "HTTP_PROXY=$Proxy")) "$Quand : proxy écrit dans le .env"
}

function Save-JournauxDocker {
    foreach ($d in $script:Installations) {
        if (-not (Test-Path -LiteralPath ([System.IO.Path]::Combine($d, '.env')))) { continue }
        $nom = Split-Path -Leaf $d
        $logs = Docker-Dans $d @('compose', 'logs', '--no-color', '--tail', '400')
        [System.IO.File]::WriteAllText([System.IO.Path]::Combine($Journaux, "docker-$nom.txt"), $logs.Texte)
        $ps = Docker-Dans $d @('compose', 'ps', '-a')
        [System.IO.File]::WriteAllText([System.IO.Path]::Combine($Journaux, "etat-$nom.txt"), $ps.Texte)
    }
}

function Terminer {
    Save-JournauxDocker
    # Sans les journaux déjà rangés dans $Journaux (copie sur eux-mêmes : « Cannot overwrite the item with itself »).
    $cleJournaux = [System.IO.Path]::GetFullPath($Journaux).TrimEnd('/', '\')
    Get-ChildItem -LiteralPath $Dossier -Recurse -Filter '*.log' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.DirectoryName.TrimEnd('/', '\') -ne $cleJournaux } |
        ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $Journaux -Force }
    Write-Host ''
    if ($script:Echecs.Count -eq 0) {
        Write-Host "Essai Docker réussi : toutes les étapes sont conformes (J-ed $Version)." -ForegroundColor Green
        exit 0
    }
    Write-Host "Essai Docker : $($script:Echecs.Count) échec(s) :" -ForegroundColor Red
    foreach ($e in $script:Echecs) { Write-Host "  - $e" -ForegroundColor Red }
    exit 1
}

Write-Host "Essai Docker de J-ed $Version — dossier de travail : $Dossier"
& docker version --format '{{.Server.Version}}' | ForEach-Object { Write-Host "Docker Engine : $_" }
Write-Host "PowerShell : $($PSVersionTable.PSVersion)"

# --- Archives (normale, construction impossible, démarrage impossible) ----------------------------------------
Etape 'Archives d''essai'
$Archives = [System.IO.Path]::Combine($Dossier, 'archives')
$code = Lancer ([System.IO.Path]::Combine($Racine, 'tests', 'outils', 'archives-essai.ps1')) @('-Source', $Racine, '-Version', $Version, '-Sortie', $Archives)
$Normale = [System.IO.Path]::Combine($Archives, "japon-explorateur-$Version-essai.zip")
$Construction = [System.IO.Path]::Combine($Archives, "japon-explorateur-$Version-essai-construction-impossible.zip")
$Demarrage = [System.IO.Path]::Combine($Archives, "japon-explorateur-$Version-essai-demarrage-impossible.zip")
Verifier ($code -eq 0 -and (Test-Path $Normale) -and (Test-Path $Construction) -and (Test-Path $Demarrage)) 'trois archives d''essai fabriquées'
if ($script:Echecs.Count) { Terminer }

# --- Proxy : le terminal n'en connaît aucun ; l'accès direct doit être coupé ------------------------------------
if ($Proxy) {
    Etape "Proxy d'essai : $Proxy (accès direct à Internet coupé)"
    foreach ($nom in @('HTTP_PROXY', 'HTTPS_PROXY', 'http_proxy', 'https_proxy', 'ALL_PROXY', 'all_proxy')) {
        [Environment]::SetEnvironmentVariable($nom, $null)
    }
    # Comme la session Ubuntu de l'utilisateur (recette du 30/11, R9) : exceptions de GNOME dans le terminal.
    [Environment]::SetEnvironmentVariable('NO_PROXY', 'localhost,127.0.0.0/8,::1')
    [Environment]::SetEnvironmentVariable('no_proxy', $null)
    & curl -sS -m 20 -o /dev/null https://github.com/ 2>&1 | Out-Host
    Verifier ($LASTEXITCODE -ne 0) 'sans proxy, Internet est injoignable (comme un réseau qui impose son proxy)'
    & curl -sS -m 30 -o /dev/null -x $Proxy https://github.com/ 2>&1 | Out-Host
    Verifier ($LASTEXITCODE -eq 0) 'avec le proxy, Internet répond'
    if ($script:Echecs.Count) { Terminer }
    if ($ProxyDansUbuntu) {
        # Comme sur la machine de l'utilisateur : proxy « Manuel » dans les réglages d'Ubuntu, rien dans le terminal.
        $u = New-Object System.Uri($Proxy)
        foreach ($r in @(@('org.gnome.system.proxy', 'mode', 'manual'),
                         @('org.gnome.system.proxy.http', 'host', $u.Host), @('org.gnome.system.proxy.http', 'port', "$($u.Port)"),
                         @('org.gnome.system.proxy.https', 'host', $u.Host), @('org.gnome.system.proxy.https', 'port', "$($u.Port)"))) {
            & gsettings set $r[0] $r[1] $r[2] 2>&1 | Out-Host
        }
        Write-Host "    gsettings : mode $(& gsettings get org.gnome.system.proxy mode), https $(& gsettings get org.gnome.system.proxy.https host):$(& gsettings get org.gnome.system.proxy.https port)"
        Verifier ((Get-ProxySystemeJed) -eq $Proxy) 'le proxy des réglages d''Ubuntu est trouvé (Get-ProxySystemeJed)'
        if ($script:Echecs.Count) { Terminer }
    }
}

# --- Scénarios « depuis-2.0.2 » et « depuis-2.0.3 » : la version publiée, mise à jour par le menu ----------------
# 2.0.4 (lot 4) : aussi depuis la 2.0.3 publiée, le chemin de mise à jour de l'utilisateur pour la 2.0.4.
if ($Scenario -like 'depuis-*') {
    $Ancienne = $Scenario.Substring('depuis-'.Length)
    Etape "D1 Télécharger la $Ancienne publiée (page de version GitHub)"
    $zip = [System.IO.Path]::Combine($Archives, "japon-explorateur-$Ancienne.zip")
    $adresse = "https://github.com/adupuisauteur/japon-explorateur/releases/download/$Ancienne/japon-explorateur-$Ancienne.zip"
    $telechargement = @('-fsSL', '-m', '300', '-o', $zip, $adresse)
    if ($Proxy) { $telechargement = @('-x', $Proxy) + $telechargement }
    & curl @telechargement 2>&1 | Out-Host
    $telechargement[-2] = "$zip.sha256"; $telechargement[-1] = "$adresse.sha256"
    & curl @telechargement 2>&1 | Out-Host
    $e = Test-EmpreinteJed -Archive $zip -Empreinte "$zip.sha256"
    Verifier ([bool]$e.Ok) "archive $Ancienne téléchargée, empreinte conforme $($e.Raison)"
    if (-not $e.Ok) { Terminer }

    Etape "D2 Installation de la $Ancienne (son propre installer-j-ed.ps1), compte et jeu d'essai"
    $ext = [System.IO.Path]::Combine($Dossier, "code-$Ancienne")
    Expand-Archive -LiteralPath $zip -DestinationPath $ext -Force
    $installateur = Get-ChildItem -LiteralPath $ext -Recurse -Filter 'installer-j-ed.ps1' -File | Select-Object -First 1
    $A = [System.IO.Path]::Combine($Dossier, "jed-essai-ci-$Ancienne")
    $SauvA = [System.IO.Path]::Combine($Dossier, 'sauvegardes-jed-essai-ci')
    New-Item -ItemType Directory -Force -Path $SauvA | Out-Null
    & chmod o+rwx $SauvA
    $script:Installations.Add($A)
    # La 2.0.2 ne donne pas le proxy à la commande docker (ajouté en 2.0.3, lot 0) : comme l'utilisateur sur sa
    # machine le 26/11, le proxy est « exporté » pour cette seule installation. La mise à jour (D3) se fait sans.
    # La 2.0.3 le fait elle-même : rien n'est exporté pour elle.
    if ($Proxy -and $Ancienne -eq '2.0.2') { foreach ($nom in @('HTTP_PROXY', 'HTTPS_PROXY')) { [Environment]::SetEnvironmentVariable($nom, $Proxy) } }
    $code = Lancer $installateur.FullName @('-Archive', $zip, '-Empreinte', "$zip.sha256", '-Destination', $A,
        '-Nom', 'jed-essai-ci', '-Port', "$Port", '-DossierSauvegardes', $SauvA, '-SansArgos' + (Get-ArgumentsProxy))
    foreach ($nom in @('HTTP_PROXY', 'HTTPS_PROXY')) { [Environment]::SetEnvironmentVariable($nom, $null) }
    Verifier ($code -eq 0) "installation de la $Ancienne réussie (code $code, attendu 0)"
    if ($code -ne 0) { Terminer }
    Verifier (Test-Sante $A) "la $Ancienne répond"
    Verifier ((Get-InstallationJed $A).Version -eq $Ancienne) "version $Ancienne en service"
    $Notices = New-DonneesEssai $A

    Etape "D3 Mise à jour $Ancienne → $Version par le menu (j-ed.sh de la $Version, réponses comme au clavier)"
    # Ordre des questions du menu (Update-InstallationJed) : choix 1 ; installation unique prise d'office ; proxy ;
    # archive (2 = déjà téléchargée, puis son chemin ; l'empreinte voisine est trouvée seule) ; dossier des
    # sauvegardes (Entrée) ; Docker joint-il Internet ? (Entrée = oui) ;
    # « Continuer ? » quand la nouvelle version est prête : o ; Entrée ; 0 Fermer.
    $reponses = @('1')
    if ($ProxyDansUbuntu) { $reponses += '' }               # « Proxy trouvé dans les réglages… l'utiliser ? » : Entrée = oui
    elseif ($Proxy) { $reponses += @('o', $Proxy) } else { $reponses += 'n' }
    $reponses += @('2', $Normale, '', '')   # l'installation de D2 a déjà le proxy dans son .env : pas de question de plus
    $reponses += @('o', '', '0')
    $journalMenu = [System.IO.Path]::Combine($Journaux, 'menu-mise-a-jour.txt')
    $sortie = (($reponses -join "`n") + "`n") | & bash ([System.IO.Path]::Combine($Racine, 'j-ed.sh')) 2>&1 |
        ForEach-Object { "$_" } | Tee-Object -FilePath $journalMenu
    $texte = $sortie -join "`n"
    Write-Host $texte
    Verifier ($texte -match "Archive de la version $([regex]::Escape($Version)) : empreinte conforme") 'le menu accepte l''archive et son empreinte'
    Verifier ($texte -match 'Docker joint Internet') 'le menu : « Docker joint Internet »'
    if ($ProxyDansUbuntu) {
        Verifier ($texte -match "Proxy trouvé dans les réglages : $([regex]::Escape($Proxy))") 'le menu propose seul le proxy des réglages d''Ubuntu'
    }
    Verifier ($texte -match 'La nouvelle version est prête') 'le menu pose la question quand la nouvelle version est prête'
    Verifier ($texte -match 'Mise à jour réussie') 'le menu annonce « Mise à jour réussie »'
    $B = ''
    if ($texte -match 'Nouvelle version dans : (.+)') { $B = $Matches[1].Trim() }
    Verifier ([bool]$B -and (Test-Path -LiteralPath $B)) "dossier de la nouvelle version : $B"
    if (-not $B -or -not (Test-Path -LiteralPath $B)) { Terminer }
    $script:Installations.Add($B)
    if ($texte -match 'Journal : (.+)') {
        $j = $Matches[1].Trim()
        Verifier ((Test-Path -LiteralPath $j) -and ((Get-Content -LiteralPath $j -Raw) -match 'FIN code=0')) 'journal de la mise à jour : FIN code=0'
    } else { Verifier $false 'le menu donne le chemin du journal' }

    Etape "D4 Contrôles de la $Version"
    Verifier (Test-Sante $B) 'la nouvelle version répond'
    Verifier ((Get-InstallationJed $B).Version -eq $Version) "version $Version en service"
    Verifier ((Get-NombreNotices $B) -eq $Notices) "mêmes notices après la mise à jour ($Notices)"
    Verifier (Test-Path -LiteralPath ([System.IO.Path]::Combine($A, '.env'))) 'l''ancien dossier est gardé'
    Test-Protections $B 'après la mise à jour par le menu'
    Test-ProxyEnv $B 'après la mise à jour par le menu'
    # 2.0.4 (lot 3) : la mise à jour ajoute la ligne JED_SYSTEME (nom des sauvegardes), absente des versions publiées.
    $lignesSysteme = @(Get-Content -LiteralPath ([System.IO.Path]::Combine($B, '.env')) | Where-Object { $_ -match '^JED_SYSTEME=' })
    Verifier ($lignesSysteme.Count -eq 1 -and $lignesSysteme[0] -eq 'JED_SYSTEME=linux') "système de l'ordinateur écrit dans le .env ($($lignesSysteme -join ', '))"
    $code = Lancer ([System.IO.Path]::Combine($B, 'verifier-j-ed.ps1')) @('-Dossier', $B)
    Verifier ($code -eq 0) "« Vérifier » sans problème (code $code, attendu 0)"
    $menu = "0`n" | & bash ([System.IO.Path]::Combine($B, 'j-ed.sh')) 2>&1 | ForEach-Object { "$_" }
    $liste = $menu -join "`n"
    Write-Host $liste
    Verifier ($liste -match "jed-essai-ci\s+$([regex]::Escape($Version))\s+port\s+\d+\s+en marche") "le menu liste « jed-essai-ci » en $Version, en marche"

    # 2.0.5 (constat du 09/12) : une sauvegarde faite par la version publiée (celle que la mise à jour fait avant
    # d'arrêter l'ancienne version, avec le code de l'ancienne version) se restaure dans la nouvelle, puis la base est
    # mise à niveau. Jusqu'à la 2.0.4, pg_restore échouait (« cannot drop constraint accounts_user_pkey »).
    Etape "D5 Restaurer dans la $Version une sauvegarde faite par la $Ancienne, comme le fait l'assistant"
    $ancienneSauv = Get-ChildItem -LiteralPath $SauvA -Filter 'sauvegarde-*.tar' -File | Sort-Object LastWriteTime | Select-Object -First 1
    Verifier ([bool]$ancienneSauv) "sauvegarde faite par la $Ancienne avant la mise à jour ($(if ($ancienneSauv) { $ancienneSauv.Name }))"
    if ($ancienneSauv) {
        $plus = Docker-Dans $B @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'shell', '-c',
            'from apps.catalog.models import Catalogue; from apps.catalog.services import upsert_record; upsert_record(Catalogue.objects.order_by("pk").first(), {"source_id": "D5-APRES", "original_title": "notice fictive"}); print("AJOUT=" + "fait")')
        Verifier ($plus.Texte -match 'AJOUT=fait') 'une notice ajoutée après la mise à jour (elle doit disparaître)'
        $x = Invoke-RestaurationJed (Get-InstallationJed $B) $ancienneSauv.FullName -SurLigne { param($l) Write-Host "  $l" }
        Verifier ([bool]$x.Ok) "sauvegarde de la $Ancienne restaurée dans la $Version : $($x.Message)"
        Verifier (Test-Sante $B) 'J-ed répond après la restauration'
        Verifier ((Get-NombreNotices $B) -eq $Notices) "les notices de la sauvegarde ($Notices), sans celle ajoutée après"
        $plan = Docker-Dans $B @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'migrate', '--check')
        Verifier ($plan.Code -eq 0) "base au niveau de la $Version (aucune étape de mise à niveau en attente) $($plan.Texte)"
        $sess = Docker-Dans $B @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'shell', '-c',
            'from apps.accounts.models import SessionOuverte; print("SESSIONS=%d" % SessionOuverte.objects.count())')
        Verifier ($sess.Texte -match 'SESSIONS=\d+') 'les tables ajoutées depuis (sessions) existent'
        $code = Lancer ([System.IO.Path]::Combine($B, 'verifier-j-ed.ps1')) @('-Dossier', $B)
        Verifier ($code -eq 0) "« Vérifier » sans problème après la restauration (code $code, attendu 0)"
    }
    Terminer
}

# --- E1 Installation ----------------------------------------------------------------------------------------
# Derrière le proxy, avec Argos (R9 : son contrôle de santé partait vers le proxy) ; sinon sans Argos (plus court).
$AvecArgos = [bool]$Proxy
$OptionArgos = @('-SansArgos')
if ($AvecArgos) { $OptionArgos = @() }
if ($AvecArgos) { Etape 'E1 Installation (installer-j-ed.ps1, avec Argos)' } else { Etape 'E1 Installation (installer-j-ed.ps1, sans Argos)' }
$A = [System.IO.Path]::Combine($Dossier, "jed-essai-ci-$Version")
$SauvA = [System.IO.Path]::Combine($Dossier, 'sauvegardes-jed-essai-ci')
New-Item -ItemType Directory -Force -Path $SauvA | Out-Null
& chmod o+rwx $SauvA   # comme le conseille le guide : le conteneur (utilisateur 1000) y copie ses sauvegardes
$script:Installations.Add($A)
$argumentsE1 = @('-Archive', $Normale, '-Destination', $A, '-Nom', 'jed-essai-ci', '-Port', "$Port",
    '-DossierSauvegardes', $SauvA) + $OptionArgos + (Get-ArgumentsProxy)
$code = Lancer ([System.IO.Path]::Combine($Racine, 'installer-j-ed.ps1')) $argumentsE1
Verifier ($code -eq 0) "installation réussie (code $code, attendu 0)"
if ($code -ne 0) { Terminer }
Verifier (Test-Sante $A) 'la page de santé répond'
Test-Protections $A 'après l''installation'
Test-ProxyEnv $A 'après l''installation'
if ($AvecArgos) { Test-SanteArgos $A 'après l''installation' }

# --- E2 Compte et jeu d'essai --------------------------------------------------------------------------------
Etape 'E2 Compte administrateur fictif, jeu d''essai et deux clés d''API fictives'
$Notices = New-DonneesEssai $A
New-ClesEssai $A

# --- E3 Vérification ----------------------------------------------------------------------------------------
Etape 'E3 Vérification (verifier-j-ed.ps1)'
$code = Lancer ([System.IO.Path]::Combine($Racine, 'verifier-j-ed.ps1')) @('-Dossier', $A)
Verifier ($code -eq 0) "vérification sans problème (code $code, attendu 0)"
Verifier ((Get-SortieVerification) -match '\[OK\] Réseau local : mode local') 'Vérifier : ligne « Réseau local : mode local »'

# --- E4 Sauvegarde ------------------------------------------------------------------------------------------
Etape 'E4 Sauvegarde (module de l''assistant)'
$s = Invoke-SauvegardeJed -Installation (Get-InstallationJed $A) -SurLigne { param($l) Write-Host "  $l" }
Verifier ([bool]$s.Ok) "sauvegarde faite : $($s.Message)"
$Tar = Get-ChildItem -LiteralPath $SauvA -Filter 'sauvegarde-*.tar' -File -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
Verifier ($null -ne $Tar) 'sauvegarde copiée dans le dossier des sauvegardes'
# 2.0.4 (lot 3) : nom avec la version et le système ; origine lue dans le manifeste, comme l'assistant.
if ($Tar) {
    Verifier ($Tar.Name -match '^sauvegarde-\d{8}-\d{6}-full-[0-9][0-9.]*(rc\d+)?-linux\.tar$') "nom de la sauvegarde avec version et système : $($Tar.Name)"
    $Origine = Get-OrigineSauvegardeJed $Tar.FullName
    Verifier ($Origine.Lu -and $Origine.Systeme -eq 'linux' -and $Origine.Installation -eq 'jed-essai-ci') "origine lue dans la sauvegarde : $($Origine.Texte)"
}

# --- E4b Mode « réseau local » (2.0.4, lot 2) ---------------------------------------------------------------
# Ouvert avant les mises à jour : E5 à E7 vérifient aussi qu'il survit au retour automatique et à la mise à jour.
Etape 'E4b Mode « réseau local » : ouverture (module de l''assistant)'
$ReseauOuvert = $false
$adr = Get-AdressesOrdinateurJed
$IpReseau = "$(@($adr.Ips | ForEach-Object { $_.Adresse }) | Select-Object -First 1)"
Verifier ([bool]$IpReseau) "adresse IP privée de la machine trouvée : $IpReseau ; nom : $($adr.Nom)"
if ($IpReseau) {
    $BureauEssai = [System.IO.Path]::Combine($Dossier, 'bureau-essai')
    New-Item -ItemType Directory -Force -Path $BureauEssai | Out-Null
    # 2.0.4 (lot 2b) : tout le parcours de l'assistant (Start-ModeReseauJed) : ouverture, pare-feu, mode d'emploi.
    $o = Start-ModeReseauJed -Installation (Get-InstallationJed $A) -Nom $adr.Nom -Ip @($adr.Ips)[0] -Port 8443 `
        -DossierCertificat $BureauEssai -SurLigne { param($l) Write-Host "  $l" } -SurEtape { param($t) Write-Host "  == $t" }
    Verifier ([bool]$o.Ok) "mode réseau ouvert : $($o.Message)"
    $CertReseau = "$($o.Certificat)"
    Verifier ($CertReseau -and (Test-Path -LiteralPath $CertReseau)) "certificat copié : $CertReseau"
    Verifier ($o.Message -match 'sudo ufw allow 8443/tcp') 'pare-feu : conseil pour Ubuntu (ufw)'
    $LisezMoi = "$($o.LisezMoi)"
    Verifier ($LisezMoi -and (Test-Path -LiteralPath $LisezMoi)) "mode d'emploi posé à côté du certificat : $LisezMoi"
    if ($LisezMoi -and (Test-Path -LiteralPath $LisezMoi) -and $CertReseau) {
        $html = [System.IO.File]::ReadAllText($LisezMoi)
        $empreinte = Get-EmpreintesCertificatJed $CertReseau
        Verifier ($null -ne $empreinte -and $html.Contains($empreinte.Sha256)) "mode d'emploi : empreinte SHA-256 du vrai certificat de Caddy ($($empreinte.Sha256))"
        Verifier ($html.Contains("https://${IpReseau}:8443")) "mode d'emploi : adresse https://${IpReseau}:8443"
    }
    if ($o.Ok -and $CertReseau) {
        $ReseauOuvert = $true
        Test-ReseauHttps $IpReseau 8443 $CertReseau 'à l''ouverture'
        if ($adr.Nom) {
            # Par le nom de l'ordinateur (le navigateur envoie alors ce nom : SNI) ; nom résolu ici par --resolve.
            $parNom = "$(& curl --noproxy '*' -sS -m 20 --cacert $CertReseau --resolve "$($adr.Nom):8443:$IpReseau" -o /dev/null -w '%{http_code}' "https://$($adr.Nom):8443/sante/" 2>&1)"
            Verifier ($parNom -eq '200') "par le nom de l'ordinateur : https://$($adr.Nom):8443 répond, certificat reconnu (HTTP $parNom)"
        }
        $entetes = (& curl --noproxy '*' -sS -m 20 --cacert $CertReseau -D - -o /dev/null "https://${IpReseau}:8443/comptes/connexion/" 2>&1) -join "`n"
        Verifier ($entetes -match '(?im)^set-cookie:\s*csrftoken=[^\r\n]*;\s*Secure') 'depuis le réseau : cookie protégé (Secure)'
        Verifier ($entetes -notmatch '(?im)^strict-transport-security') 'depuis le réseau : pas de HSTS'
        $local = (& curl --noproxy '*' -sS -m 20 -D - -o /dev/null "http://127.0.0.1:$Port/comptes/connexion/" 2>&1) -join "`n"
        Verifier (($local -match '(?m)^HTTP/\S+ 200') -and ($local -notmatch '(?im)^location:') -and
            ($local -notmatch '(?im)^set-cookie:\s*csrftoken=[^\r\n]*;\s*Secure')) 'sur l''ordinateur : http://127.0.0.1 reste utilisable (pas de redirection, cookie ordinaire)'
        & curl --noproxy '*' -sS -m 20 --cacert $CertReseau --resolve "inconnu.exemple:8443:$IpReseau" -o /dev/null 'https://inconnu.exemple:8443/' 2>&1 | Out-Null
        Verifier ($LASTEXITCODE -ne 0) 'adresse inconnue refusée par le relais'
        $global:LASTEXITCODE = 0
        $faux = "$(& curl --noproxy '*' -sS -m 20 -o /dev/null -w '%{http_code}' -H 'X-Forwarded-Proto: https' -H 'X-Jed-Reseau: absent' "http://127.0.0.1:$Port/sante/" 2>&1)"
        Verifier ($faux -eq '200') "en-têtes forgés sur l'ordinateur : sans effet (HTTP $faux)"
        Test-Protections $A 'avec le mode réseau'
        # 2.0.4 (lot 2b) : « Vérifier » avec le mode ouvert.
        $code = Lancer ([System.IO.Path]::Combine($Racine, 'verifier-j-ed.ps1')) @('-Dossier', $A)
        $sortie = Get-SortieVerification
        Verifier ($sortie -match '\[OK\] Réseau local : ouvert aux autres ordinateurs') "Vérifier, mode ouvert : relais HTTPS reconnu (code $code)"
        Verifier ($sortie -notmatch '\[À surveiller\] Adresse IP') 'Vérifier, mode ouvert : adresse IP inchangée'
        Verifier ($code -eq 0) "Vérifier, mode ouvert : aucun problème (code $code, attendu 0)"
    }
}

# --- E5 à E7 Mises à jour -----------------------------------------------------------------------------------
$MettreAJour = [System.IO.Path]::Combine($Racine, 'mettre-a-jour.ps1')
Etape 'E5 Mise à jour « construction impossible »'
$code = Lancer $MettreAJour @('-Archive', $Construction, '-Actuel', $A, '-DossierSauvegardes', $SauvA, '-Oui')
Verifier ($code -eq 3) "construction impossible (code $code, attendu 3)"
Verifier (Test-Sante $A) 'l''ancienne version répond toujours'

Etape 'E6 Mise à jour « démarrage impossible » (retour automatique)'
$code = Lancer $MettreAJour @('-Archive', $Demarrage, '-Actuel', $A, '-DossierSauvegardes', $SauvA, '-Oui', '-DelaiControle', '120')
Verifier ($code -eq 4) "retour automatique à l'ancienne version (code $code, attendu 4)"
Verifier (Test-Sante $A) 'l''ancienne version répond après le retour'
if ($ReseauOuvert) {
    Verifier (Wait-RelaisReseauJed $A 8443 -Secondes 90) 'mode réseau : le relais répond après le retour automatique'
    Test-ReseauHttps $IpReseau 8443 $CertReseau 'après le retour automatique'
}
Verifier ((Get-NombreNotices $A) -eq $Notices) "mêmes notices après le retour ($Notices)"

Etape 'E7 Mise à jour réussie'
$B = [System.IO.Path]::Combine($Dossier, "japon-explorateur-$Version-essai")
$script:Installations.Add($B)
$code = Lancer $MettreAJour @('-Archive', $Normale, '-Actuel', $A, '-DossierSauvegardes', $SauvA, '-Oui')
Verifier ($code -eq 0) "mise à jour réussie (code $code, attendu 0)"
Verifier (Test-Sante $B) 'la nouvelle version répond'
Verifier ((Get-NombreNotices $B) -eq $Notices) "mêmes notices après la mise à jour ($Notices)"
Test-Protections $B 'après la mise à jour'
Test-ProxyEnv $B 'après la mise à jour'
if ($AvecArgos) { Test-SanteArgos $B 'après la mise à jour' }
# 2.0.4 (lot 1) : la mise à jour reprend le .env, donc la clé de chiffrement : rien à ressaisir.
$k = Get-EtatCles $B
Verifier ($k.total -eq 2 -and $k.illisibles -eq 0 -and $k.a_ressaisir -eq 0) 'après la mise à jour, les clés d''API restent lisibles (rien à ressaisir)'
# 2.0.4 (lot 2) : le mode réseau reste ouvert après la mise à jour, avec le même certificat ; puis retour au mode local.
if ($ReseauOuvert) {
    Verifier ((Get-EtatReseauJed (Get-InstallationJed $B)).Ouvert) 'mode réseau toujours ouvert après la mise à jour'
    Verifier (Wait-RelaisReseauJed $B 8443 -Secondes 90) 'le relais répond après la mise à jour'
    Test-ReseauHttps $IpReseau 8443 $CertReseau 'après la mise à jour (même certificat)'

    Etape 'E7c Mode « réseau local » : retour au mode local'
    # 2.0.5 (R28) : même résumé et même journal que l'ouverture.
    $retour = Stop-ModeReseauJed (Get-InstallationJed $B) -SurLigne { param($l) Write-Host "  $l" }
    Verifier ([bool]$retour.Ok) "retour au mode local : $($retour.Message)"
    Verifier ($retour.Journal -and (Test-Path -LiteralPath $retour.Journal) -and ([System.IO.File]::ReadAllText($retour.Journal) -match '(?i)caddy')) "retour au mode local : journal complet ($($retour.Journal))"
    $etatB = Get-EtatReseauJed (Get-InstallationJed $B)
    Verifier ((-not $etatB.Ouvert) -and (-not $etatB.Incoherent)) '.env remis en mode local'
    & curl --noproxy '*' -sS -m 10 --cacert $CertReseau -o /dev/null "https://${IpReseau}:8443/sante/" 2>&1 | Out-Null
    Verifier ($LASTEXITCODE -ne 0) 'plus rien ne répond sur le port 8443'
    $global:LASTEXITCODE = 0
    Verifier (Test-Sante $B) 'J-ed répond toujours sur l''ordinateur'
}

# --- E7d Sauvegarde automatique rattrapée, place occupée (2.0.5, lot 1) ----------------------------------------
# Dans la nouvelle version ($B), avec le vrai Docker : la dernière sauvegarde est vieillie de 25 heures, puis le
# rattrapage est lancé comme par l'horloge de Celery (démarrage du worker simulé une heure plus tôt). Ensuite,
# « Place occupée » lit la vraie sortie de « docker system df --verbose ».
Etape 'E7d Sauvegarde automatique rattrapée (24 h), sauvegardes manuelles gardées, place occupée'
$codeRattrapage = @'
import os
from datetime import timedelta
from django.utils import timezone
from apps.backups import tasks
from apps.backups.models import BackupJob
from apps.core.models import AppSettings
AppSettings.objects.update(backup_retention=1)
manuelles = list(BackupJob.objects.filter(status="done", scheduled=False).values_list("path", flat=True))
tasks.DEMARRAGE = tasks.time.monotonic() - 3600
def vieillir():
    BackupJob.objects.filter(status="done").update(created_at=timezone.now() - timedelta(hours=25))
vieillir()
print("PREMIER=" + tasks.catch_up_backup())
vieillir()
print("SECOND=" + tasks.catch_up_backup())
print("TROISIEME=" + tasks.catch_up_backup().replace(" ", "_"))
autos = list(BackupJob.objects.filter(status="done", scheduled=True))
print("AUTOS=%d" % len(autos))
print("NOMAUTO=" + (os.path.basename(autos[0].path) if autos else ""))
print("MANUELLES=%d/%d" % (sum(1 for p in manuelles if os.path.exists(p)), len(manuelles)))
'@
$r = Docker-Dans $B @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'shell', '-c', $codeRattrapage)
Write-Host $r.Texte
Verifier ($r.Texte -match 'PREMIER=faite' -and $r.Texte -match 'SECOND=faite') 'rattrapage : sauvegarde faite quand la dernière a plus de 24 heures'
Verifier ($r.Texte -match 'TROISIEME=.{1,2}_jour') 'rattrapage : rien de plus quand la dernière est récente'
Verifier ($r.Texte -match 'AUTOS=1\b') 'rotation : une seule sauvegarde automatique gardée (réglage à 1)'
# Les deux sauvegardes automatiques peuvent commencer dans la même seconde : la seconde prend alors « -2 » (b78e966).
Verifier ($r.Texte -match 'NOMAUTO=sauvegarde-\d{8}-\d{6}-full-auto-[0-9][0-9.]*(rc\d+)?-linux(-\d+)?\.tar') 'nom de la sauvegarde automatique avec « auto »'
$m = [regex]::Match($r.Texte, 'MANUELLES=(\d+)/(\d+)')
Verifier ($m.Success -and [int]$m.Groups[2].Value -ge 1 -and $m.Groups[1].Value -eq $m.Groups[2].Value) "rotation : aucune sauvegarde manuelle effacée ($($m.Value))"
Docker-Dans $B @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'shell', '-c',
    'from apps.core.models import AppSettings; AppSettings.objects.update(backup_retention=14)') | Out-Null
$place = Get-PlaceOccupeeJed @(Get-InstallationJed $B)
$textePlace = @(Format-PlaceOccupeeJed $place) -join "`n"
Write-Host $textePlace
Verifier ([bool]$place.Ok) 'place occupée : Docker a répondu (docker system df --verbose)'
$ib = @($place.Installations | Select-Object -First 1)
Verifier ($ib.Count -eq 1 -and $ib[0].Volumes['Données (base, fichiers, sauvegardes internes)'] -gt 0) 'place occupée : taille des données lue dans Docker'
# Les deux rattrapages ont chacun leur copie dans le dossier des sauvegardes (jamais le même nom : b78e966).
Verifier ($ib.Count -eq 1 -and $ib[0].Sauvegardes.Trouve -and $ib[0].Sauvegardes.Auto.Nombre -ge 2) 'place occupée : les deux sauvegardes automatiques comptées dans le dossier des sauvegardes'
Verifier ($null -ne $place.Images -and $place.Images.Nombre -ge 1) 'place occupée : images de J-ed comptées'
Verifier ($place.Cache -ge 0 -and $place.Disque.Libre -gt 0) 'place occupée : cache de construction et place libre lus'

# --- E8 Restauration dans une nouvelle installation ------------------------------------------------------------
Etape 'E8 Restauration de la sauvegarde dans une nouvelle installation'
$C = [System.IO.Path]::Combine($Dossier, "jed-essai-ci-copie-$Version")
$SauvC = [System.IO.Path]::Combine($Dossier, 'sauvegardes-jed-essai-ci-copie')
New-Item -ItemType Directory -Force -Path $SauvC | Out-Null
& chmod o+rwx $SauvC
$script:Installations.Add($C)
$code = Lancer ([System.IO.Path]::Combine($Racine, 'installer-j-ed.ps1')) @('-Archive', $Normale, '-Destination', $C,
    '-Nom', 'jed-essai-ci-copie', '-Port', "$($Port + 1)", '-DossierSauvegardes', $SauvC, '-SansArgos' + (Get-ArgumentsProxy))
Verifier ($code -eq 0) "seconde installation réussie (code $code, attendu 0)"
if ($code -eq 0 -and $Tar) {
    # 2.0.4 (lot 1) : la reprise de la clé d'origine est proposée (installation trouvée par J-ed lui-même) ; elle est
    # refusée ici pour voir les clés « à ressaisir », puis faite à la main en E8b.
    $script:OrigineProposee = ''
    $x = Invoke-RestaurationJed (Get-InstallationJed $C) $Tar.FullName -SurLigne { param($l) Write-Host "  $l" } `
        -SurReprise { param($o) $script:OrigineProposee = $o.Nom; return $false } -Installations @((Get-InstallationJed $B))
    Verifier ([bool]$x.Ok) "sauvegarde restaurée : $($x.Message)"
    Verifier (Test-Sante $C) 'la copie répond après la restauration'
    Verifier ((Get-NombreNotices $C) -eq $Notices) "mêmes notices dans la copie ($Notices)"
    Verifier ($script:OrigineProposee -eq 'jed-essai-ci') "installation d'origine reconnue pour la reprise de la clé ($script:OrigineProposee)"
    $k = Get-EtatCles $C
    Verifier ($k.total -eq 2 -and $k.a_ressaisir -eq 2) 'reprise refusée : les 2 clés d''API sont « à ressaisir », jamais effacées'
    Verifier ($k.Notes -eq 1) 'leur titulaire est prévenu par une notification (une seule)'

    Etape 'E8b Reprise de la clé de chiffrement d''origine (.env, puis « up -d »)'
    $copieEnv = Set-CleChiffrementEnvJed ([System.IO.Path]::Combine($C, '.env')) (Get-CleChiffrementJed $B)
    Verifier (Test-Path -LiteralPath $copieEnv) 'copie de l''ancien .env gardée'
    $u = Docker-Dans $C @('compose', 'up', '-d')
    Verifier ($u.Code -eq 0) 'J-ed recréé avec la clé reprise'
    Verifier (Test-Sante $C) 'la copie répond'
    $k = Get-EtatCles $C
    Verifier ($k.total -eq 2 -and $k.illisibles -eq 0 -and $k.a_ressaisir -eq 0) 'les 2 clés d''API sont de nouveau utilisables, sans rien ressaisir'
    Test-Protections $C 'après la reprise de la clé'

    # --- E9 Vérification après migration -------------------------------------------------------------------
    Etape 'E9 Vérification après migration (verifier-migration.ps1)'
    $code = Lancer ([System.IO.Path]::Combine($Racine, 'verifier-migration.ps1')) @('-Dossiers', $C)
    Verifier ($code -eq 0) "vérification après migration sans problème (code $code, attendu 0)"

    # --- E10 Réinitialisation de l'essai ---------------------------------------------------------------------
    Etape 'E10 Réinitialisation de l''installation d''essai (copie)'
    $code = Lancer ([System.IO.Path]::Combine($C, 'reinitialiser-essai.ps1')) @('-SansSauvegarde') -Entree "REINITIALISER`n" -Ici $C
    Verifier ($code -eq 0) "réinitialisation (code $code, attendu 0)"
    Verifier (Test-Sante $C 300) 'l''essai réinitialisé répond'
    Verifier ((Get-NombreNotices $C) -eq 0) 'base vide après la réinitialisation'
    Verifier ((Get-NombreNotices $B) -eq $Notices) "l'autre installation n'est pas touchée ($Notices notices)"
}

# --- E8c Exporter puis importer l'installation (2.0.4, lot 3b) -----------------------------------------------
Etape 'E8c Exporter « jed-essai-ci » (mot de passe) puis l''importer dans une nouvelle installation'
$Export = [System.IO.Path]::Combine($Dossier, 'migration')
New-Item -ItemType Directory -Force -Path $Export | Out-Null
$EnvB = (Get-FileHash -LiteralPath ([System.IO.Path]::Combine($B, '.env')) -Algorithm SHA256).Hash
$MotEssai = 'mot-de-passe-essai-ci-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$ex = Export-InstallationJed -Installation (Get-InstallationJed $B) -Destination $Export -MotDePasse $MotEssai -AvecArgos:$AvecArgos `
    -Prevenir -SurLigne { param($l) Write-Host "  $l" } -SurEtape { param($t) Write-Host "  == $t" }
Verifier ([bool]$ex.Ok) "dossier de migration fait : $($ex.Dossier)"
Verifier ($ex.Prevenus -eq 1) "le titulaire des clés d'API fictives est prévenu ($($ex.Prevenus))"
Verifier ((Get-FileHash -LiteralPath ([System.IO.Path]::Combine($B, '.env')) -Algorithm SHA256).Hash -eq $EnvB) 'l''installation exportée n''est pas modifiée (.env identique)'
# 2.0.4-rc3 (R10) : journal de l'export dans le dossier de l'installation.
Verifier ($ex.Journal -and (Test-Path -LiteralPath $ex.Journal) -and (Split-Path -Parent $ex.Journal) -eq $B) "journal de l'export : $($ex.Journal)" 
if ($ex.Ok) {
    $lec = Read-DossierMigrationJed $ex.Dossier
    Verifier ([bool]$lec.Ok) "dossier contrôlé : $($lec.Texte)"
    $brut = [System.IO.File]::ReadAllText($lec.Cles)
    Verifier (-not $brut.Contains((Get-CleChiffrementJed $B))) 'clés secrètes illisibles sans le mot de passe'
    Verifier (-not (Read-ClesMigrationJed $lec 'mauvais-mot-de-passe').Ok) 'mauvais mot de passe refusé'
    $cles = Read-ClesMigrationJed $lec $MotEssai
    Verifier ([bool]$cles.Ok) 'clés secrètes relues avec le bon mot de passe'
    if ($AvecArgos) { Verifier ($lec.Paquets.ContainsKey('argos')) 'paquets Argos dans le dossier' }
    $D = [System.IO.Path]::Combine($Dossier, "jed-essai-ci-import-$Version")
    $SauvD = [System.IO.Path]::Combine($Dossier, 'sauvegardes-jed-essai-ci-import')
    New-Item -ItemType Directory -Force -Path $SauvD | Out-Null
    & chmod o+rwx $SauvD
    $script:Installations.Add($D)
    $argsD = @('-Archive', $Normale, '-Destination', $D, '-Nom', 'jed-essai-ci-import', '-Port', "$($Port + 2)", '-DossierSauvegardes', $SauvD)
    if (-not $AvecArgos) { $argsD += '-SansArgos' }
    $code = Lancer ([System.IO.Path]::Combine($Racine, 'installer-j-ed.ps1')) ($argsD + (Get-ArgumentsProxy))
    Verifier ($code -eq 0) "nouvelle installation pour l'import (code $code, attendu 0)"
    if ($code -eq 0 -and $cles.Ok) {
        $im = Import-InstallationJed -Installation (Get-InstallationJed $D) -Lecture $lec -Cles $cles `
            -ScriptMigration ([System.IO.Path]::Combine($Racine, 'verifier-migration.ps1')) -SurLigne { param($l) Write-Host "  $l" } -SurEtape { param($t) Write-Host "  == $t" }
        Verifier ([bool]$im.Ok) "import fait : $($im.Message)"
        Verifier ($im.Journal -and (Test-Path -LiteralPath $im.Journal)) "journal de l'import : $($im.Journal)"   # 2.0.4-rc3 (R10)
        Verifier ($im.Message -match 'Vérification de la migration : rien à signaler') 'vérification de la migration sans problème'
        Verifier (Test-Sante $D) 'l''installation importée répond'
        Verifier ((Get-NombreNotices $D) -eq $Notices) "mêmes notices après l'import ($Notices)"
        $k = Get-EtatCles $D
        Verifier ($k.total -eq 2 -and $k.illisibles -eq 0 -and $k.a_ressaisir -eq 0) 'les 2 clés d''API restent utilisables : rien à ressaisir'
        Verifier ((Get-CleChiffrementJed $D) -eq (Get-CleChiffrementJed $B)) 'clé de chiffrement reprise'
        Test-Protections $D 'après l''import'
        Verifier ((Get-NombreNotices $B) -eq $Notices) "l'installation exportée n'est pas touchée ($Notices notices)"
    }
}

# --- E11 Menu texte ----------------------------------------------------------------------------------------
Etape 'E11 Menu texte (j-ed.sh) : liste des installations'
$menu = "0`n" | & bash ([System.IO.Path]::Combine($B, 'j-ed.sh')) 2>&1 | ForEach-Object { "$_" }
$texte = $menu -join "`n"
Write-Host $texte
Verifier ($texte -match 'jed-essai-ci\s+\S+\s+port\s+\d+\s+en marche') 'le menu liste les installations, en marche'
Verifier ($texte -match 'Prérequis') 'le menu affiche les prérequis'

# --- E12 Faire du ménage (2.0.5, lot 2) ----------------------------------------------------------------------
# En dernier : l'ancien dossier $A (avant la mise à jour E7) doit être proposé et partir à la Corbeille ; le dossier
# en service $B, les volumes, les sauvegardes et J-ed lui-même ne doivent pas bouger.
Etape 'E12 Faire du ménage : ancien dossier à la Corbeille, images inutilisées ; dossier en service, données et sauvegardes intacts'
$installationsMenage = Find-InstallationsJed
$trouve = Find-MenageJed $installationsMenage
Write-Host "Avis : $($trouve.Avis -join ' | ')"
foreach ($cand in $trouve.Candidats) { Write-Host ("  [{0}] {1} ({2})" -f $(if ($cand.Coche) { 'x' } else { ' ' }), $cand.Libelle, (Format-TailleJed $cand.Taille)) }
Verifier ([bool]$trouve.Ok) 'ménage : Docker a répondu'
$propA = @($trouve.Candidats | Where-Object { $_.Type -eq 'dossier' -and (Get-CleCheminJed $_.Cible) -eq (Get-CleCheminJed $A) })
Verifier ($propA.Count -eq 1 -and $propA[0].Coche) 'ménage : l''ancien dossier (avant la mise à jour) est proposé, coché'
Verifier (-not @($trouve.Candidats | Where-Object { $_.Type -eq 'dossier' -and (Get-CleCheminJed $_.Cible) -eq (Get-CleCheminJed $B) }).Count) 'ménage : le dossier en service n''est pas proposé'
$avantSauv = @(Get-ChildItem -LiteralPath $SauvA -Filter 'sauvegarde-*.tar' -File).Count
$avantVol = (Get-VolumesProjetJed 'jed-essai-ci').Count
# Seulement les lignes de cette installation, les images gardées avant une mise à jour et le cache.
foreach ($cand in $trouve.Candidats) {
    $cand.Coche = (($cand.Type -eq 'dossier' -and $cand.Nom -eq 'jed-essai-ci') -or ($cand.Type -eq 'image' -and $cand.Cible -match 'avant-maj') -or $cand.Type -eq 'cache')
}
$aGio = [bool](Get-Command gio -ErrorAction SilentlyContinue)
$fait = Invoke-MenageJed $trouve.Candidats $Dossier
$fait.Lignes | ForEach-Object { Write-Host "  $_" }
if ($aGio) {
    Verifier (-not (Test-Path -LiteralPath $A)) 'ménage : l''ancien dossier n''est plus là'
    $corbeille = [System.IO.Path]::Combine($HOME, '.local', 'share', 'Trash', 'files', (Split-Path -Leaf $A))
    Verifier (Test-Path -LiteralPath $corbeille) "ménage : il est dans la Corbeille d'Ubuntu ($corbeille)"
} else {
    Write-Host 'gio absent sur cette machine : le ménage doit refuser sans rien effacer.'
    Verifier ((Test-Path -LiteralPath $A) -and ($fait.Lignes -join ' ') -match 'gio') 'ménage : sans Corbeille, le dossier est gardé et la raison est dite'
}
Verifier (Test-Path -LiteralPath ([System.IO.Path]::Combine($B, '.env'))) 'ménage : le dossier en service est intact'
Verifier (@(Get-ChildItem -LiteralPath $SauvA -Filter 'sauvegarde-*.tar' -File).Count -eq $avantSauv) "ménage : sauvegardes intactes ($avantSauv)"
Verifier ((Get-VolumesProjetJed 'jed-essai-ci').Count -eq $avantVol -and $avantVol -gt 0) "ménage : volumes intacts ($avantVol)"
$imagesApres = (Invoke-DockerJed '' @('image', 'ls', '--format', '{{.Repository}}:{{.Tag}}')).Texte
Verifier ($imagesApres -notmatch 'avant-maj') 'ménage : images gardées avant une mise à jour enlevées'
Verifier (Test-Sante $B) 'ménage : J-ed répond toujours (page de santé)'

# --- E13 IA locale ajoutée puis retirée (2.0.5, lot 3) -------------------------------------------------------------
# Avec le vrai Docker et la vraie image d'Ollama (plus d'un Go : seulement dans les scénarios « complet »). Seule la
# ligne COMPOSE_PROFILES du .env change ; retirer l'IA locale garde ses modèles (D6) ; le ménage les propose, décochés.
if ($Scenario -eq 'complet') {
    Etape 'E13 IA locale : ajoutée puis retirée (modèles gardés), puis modèles enlevés par le ménage'
    $instB = Get-InstallationJed $B
    $fichierEnvB = [System.IO.Path]::Combine($B, '.env')
    $avantIa = @([System.IO.File]::ReadAllLines($fichierEnvB))
    $ia = Set-IaLocaleJed $instB $true -SurLigne { param($l) Write-Host "  $l" } -SurEtape { param($t) Write-Host "  [$t]" }
    Verifier ([bool]$ia.Ok) "IA locale ajoutée : $($ia.Message)"
    Verifier (Test-IaLocaleJed $B) 'IA locale : « ollama » dans COMPOSE_PROFILES'
    $apresIa = @([System.IO.File]::ReadAllLines($fichierEnvB))
    $autres = { param($l) @($l | Where-Object { $_ -notmatch '^COMPOSE_PROFILES=' }) -join "`n" }
    Verifier ((& $autres $avantIa) -eq (& $autres $apresIa)) 'IA locale : seule la ligne COMPOSE_PROFILES a changé'
    Verifier ($ia.CopieEnv -and (Test-Path -LiteralPath $ia.CopieEnv)) "IA locale : copie du .env gardée ($($ia.CopieEnv))"
    Verifier ($ia.Journal -and (Test-Path -LiteralPath $ia.Journal)) "IA locale : journal ($($ia.Journal))"
    $enMarcheIa = (Docker-Dans $B @('compose', 'ps', '--services', '--status', 'running')).Texte
    Verifier ($enMarcheIa -match '(?m)^ollama$') 'IA locale : le service « ollama » tourne'
    Verifier (Test-Sante $B) 'IA locale : J-ed répond (page de santé)'
    # Un « modèle » fictif, pour vérifier que le retrait garde les modèles.
    $m = Docker-Dans $B @('compose', 'exec', '-T', 'ollama', 'sh', '-c', 'mkdir -p /root/.ollama/models && echo essai > /root/.ollama/models/essai-jed.txt')
    Verifier ($m.Code -eq 0) "IA locale : modèle fictif écrit dans son volume $($m.Texte)"

    $ia2 = Set-IaLocaleJed (Get-InstallationJed $B) $false -SurLigne { param($l) Write-Host "  $l" } -SurEtape { param($t) Write-Host "  [$t]" }
    Verifier ([bool]$ia2.Ok) "IA locale retirée : $($ia2.Message)"
    Verifier (-not (Test-IaLocaleJed $B)) 'IA locale : « ollama » retiré de COMPOSE_PROFILES'
    Verifier ((& $autres $avantIa) -eq (& $autres @([System.IO.File]::ReadAllLines($fichierEnvB)))) 'IA locale : les autres lignes du .env sont intactes'
    $conteneurOllama = (Invoke-DockerJed '' @('ps', '-a', '-q', '--filter', 'label=com.docker.compose.project=jed-essai-ci', '--filter', 'label=com.docker.compose.service=ollama')).Texte
    Verifier (-not "$conteneurOllama".Trim()) 'IA locale : son conteneur est arrêté et retiré'
    $volModeles = Get-NomVolumeModelesJed 'jed-essai-ci'
    Verifier ((Get-VolumesProjetJed 'jed-essai-ci') -contains $volModeles) "IA locale : modèles gardés (volume $volModeles)"
    Verifier ($ia2.Message -match 'modèles sont gardés') 'IA locale : la place des modèles gardés est dite'
    Verifier (Test-Sante $B) 'IA locale retirée : J-ed répond toujours'

    $avantVol = (Get-VolumesProjetJed 'jed-essai-ci').Count
    $trouve = Find-MenageJed (Find-InstallationsJed)
    $ligneModeles = @($trouve.Candidats | Where-Object { $_.Type -eq 'modeles' -and $_.Cible -eq $volModeles })
    Verifier ($ligneModeles.Count -eq 1 -and -not $ligneModeles[0].Coche) 'ménage : les modèles d''IA locale sont proposés, non cochés'
    foreach ($cand in $trouve.Candidats) { $cand.Coche = ($cand.Type -eq 'modeles' -and $cand.Cible -eq $volModeles) }
    $fait = Invoke-MenageJed $trouve.Candidats $Dossier
    $fait.Lignes | ForEach-Object { Write-Host "  $_" }
    $volApres = (Get-VolumesProjetJed 'jed-essai-ci')
    Verifier ([bool]$fait.Ok -and -not ($volApres -contains $volModeles)) 'ménage : modèles d''IA locale enlevés'
    Verifier ($volApres.Count -eq $avantVol - 1) "ménage : les autres volumes sont intacts ($($volApres.Count))"
    Verifier (Test-Sante $B) 'ménage des modèles : J-ed répond toujours'
}

# Attention : PowerShell ne distingue pas $c et $C (la copie) ; jamais « $c » dans cet outil.
# --- E14 Désinstaller (2.0.5, lot 4) -----------------------------------------------------------------------------
# Sur la copie C (jamais sur B) : (a) en gardant les données, puis retour en arrière (dossier remis depuis la Corbeille,
# « up -d ») avec les mêmes données ; puis (b) tout effacer : volumes de C seulement. B et ses volumes intacts.
Etape 'E14 Désinstaller la copie : en gardant les données (puis retour en arrière), puis tout effacer'
$marque = Docker-Dans $C @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'shell', '-c',
    'from apps.catalog.models import Catalogue; from apps.catalog.services import upsert_record; upsert_record(Catalogue.objects.order_by("pk").first(), {"source_id": "E14", "original_title": "notice fictive"}); print("AJOUT=" + "fait")')
Verifier ($marque.Texte -match 'AJOUT=fait') 'une notice fictive dans la copie'
$noticesC = Get-NombreNotices $C
$volB = (Get-VolumesProjetJed 'jed-essai-ci')
$volC = (Get-VolumesProjetJed 'jed-essai-ci-copie')
$derniere = [System.IO.Path]::Combine($Dossier, 'derniere-sauvegarde')
New-Item -ItemType Directory -Force -Path $derniere | Out-Null
$plan = Get-PlanDesinstallationJed (Get-InstallationJed $C) (Find-InstallationsJed)
Format-PlanDesinstallationJed $plan | ForEach-Object { Write-Host "  $_" }
Verifier ([bool]$plan.Ok -and @($plan.Dossiers | Where-Object { (Get-CleCheminJed $_.Dossier) -eq (Get-CleCheminJed $C) }).Count -eq 1) "plan : la copie et son dossier ($($plan.Raison))"
Verifier (@($plan.Volumes).Count -eq @($volC).Count -and @($volC).Count -gt 0) "plan : ses $(@($volC).Count) volume(s), et seulement eux"
Verifier ((Test-DestinationSauvegardeFinaleJed $C $plan) -ne '') 'la dernière sauvegarde ne peut pas aller dans le dossier qui part'
$s = Save-SauvegardeFinaleJed $plan.Installation $derniere -SurLigne { param($l) Write-Host "  $l" }
Verifier ([bool]$s.Ok -and (Test-Path -LiteralPath $s.Chemin)) "dernière sauvegarde copiée hors de Docker : $($s.Message)"
$x = Invoke-DesinstallationJed $plan $s.Chemin -DossierJournal $Dossier -SurLigne { param($l) Write-Host "  $l" }
$restes = (Invoke-DockerJed '' @('ps', '-a', '-q', '--filter', 'label=com.docker.compose.project=jed-essai-ci-copie')).Texte
Verifier (-not "$restes".Trim()) '(a) : plus aucun conteneur de la copie'
Verifier (@((Get-VolumesProjetJed 'jed-essai-ci-copie')).Count -eq @($volC).Count) '(a) : ses données sont gardées dans Docker'
$aGio = [bool](Get-Command gio -ErrorAction SilentlyContinue)
$corbeilleC = [System.IO.Path]::Combine($HOME, '.local', 'share', 'Trash', 'files', (Split-Path -Leaf $C))
if ($aGio) {
    Verifier ([bool]$x.Ok -and -not (Test-Path -LiteralPath $C) -and (Test-Path -LiteralPath $corbeilleC)) "(a) : dossier de la copie dans la Corbeille d'Ubuntu ($($x.Gardes -join ' ; '))"
    Move-Item -LiteralPath $corbeilleC -Destination $C   # retour en arrière : le dossier remis depuis la Corbeille
} else {
    Verifier ((Test-Path -LiteralPath $C) -and ($x.Gardes -join ' ') -match 'gio') '(a) sans Corbeille : dossier gardé, raison dite'
}
Verifier (-not ((Read-ListeInstallationsJed (Get-FichierListeJed)) | Where-Object { (Get-CleCheminJed $_) -eq (Get-CleCheminJed $C) })) '(a) : la copie n''est plus dans la liste de l''assistant'
Verifier (Test-Sante $B) '(a) : J-ed (B) répond toujours'
$u = Docker-Dans $C @('compose', 'up', '-d')
Verifier ($u.Code -eq 0 -and (Test-Sante $C 300)) 'retour en arrière : la copie redémarre depuis son dossier'
Verifier ((Get-NombreNotices $C) -eq $noticesC) "retour en arrière : mêmes données ($noticesC notices)"

$plan = Get-PlanDesinstallationJed (Get-InstallationJed $C) (Find-InstallationsJed)
$s = Save-SauvegardeFinaleJed $plan.Installation $derniere -Migration -MotDePasse ('Essai-' + [guid]::NewGuid().ToString('N')) `
    -SurLigne { param($l) Write-Host "  $l" } -SurEtape { param($t) Write-Host "  [$t]" }
Verifier ([bool]$s.Ok -and (Test-Path -LiteralPath $s.Chemin -PathType Container)) "(b) : dossier de migration comme dernière sauvegarde : $($s.Chemin)"
$x = Invoke-DesinstallationJed $plan $s.Chemin -ToutEffacer -DossierJournal $Dossier -SurLigne { param($l) Write-Host "  $l" }
Verifier (@((Get-VolumesProjetJed 'jed-essai-ci-copie')).Count -eq 0) "(b) : données de la copie effacées ($($x.Gardes -join ' ; '))"
Verifier (@((Get-VolumesProjetJed 'jed-essai-ci')).Count -eq @($volB).Count) "(b) : données de B intactes ($(@($volB).Count) volume(s))"
Verifier (Test-Sante $B) '(b) : J-ed (B) répond toujours'
Verifier ((Get-NombreNotices $B) -gt 0) '(b) : notices de B intactes'
Verifier ((Test-Path -LiteralPath $s.Chemin) -and (Test-Path -LiteralPath $derniere)) '(b) : dernières sauvegardes gardées'

Terminer
