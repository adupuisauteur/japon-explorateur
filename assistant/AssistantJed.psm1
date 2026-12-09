<#
.SYNOPSIS
    Logique de l'assistant J-ed (2.0.2) : tout ce que fait la fenêtre, sans la fenêtre.

.DESCRIPTION
    Ce module ne contient aucune logique d'installation ni de mise à jour : il retrouve les installations,
    vérifie les prérequis, prépare les paramètres des scripts de J-ed, les lance et lit ce qu'ils rendent
    (journal, codes de sortie), comme le décrit docs/contrat-scripts.md. Il est séparé de l'affichage pour être
    testé automatiquement (PowerShell 7, docker simulé). Compatible Windows PowerShell 5.1.

    Règles : jamais « docker compose down -v » ; jamais l'option -Oui du script de mise à jour (la confirmation
    vient toujours de l'utilisateur) ; aucun secret du fichier .env n'est renvoyé ni écrit.
#>

$script:NomsProteges = @('japon-explorateur', 'japon-explorateur-essai')
$script:Utf8SansBom = New-Object System.Text.UTF8Encoding($false)
$script:PageAide = 'AVANT-DE-COMMENCER.html'
# 2.0.3 (Linux, décisions D1 et D2) : le même module sert à la fenêtre Windows et au menu texte de Linux
# (assistant/menu-j-ed.ps1, lancé par j-ed.sh). La variable IsLinux n'existe pas sous Windows PowerShell 5.1 : lue
# ainsi, elle vaut faux. Seuls des textes et des emplacements propres à Linux en dépendent.
$script:SousLinux = ((Get-Variable -Name IsLinux -ValueOnly -ErrorAction SilentlyContinue) -eq $true)
$script:Explorateur = "l'Explorateur de fichiers"
$script:PageAideLinux = 'AVANT-DE-COMMENCER-LINUX.html'
if ($script:SousLinux) { $script:Explorateur = "l'application Fichiers" }

# --- Outils ------------------------------------------------------------------------------------------------

function Join-CheminJed([string]$Parent, [string]$Enfant) {
    return [System.IO.Path]::Combine($Parent, $Enfant)
}

function Get-CleCheminJed([string]$Chemin) {
    # Forme comparable d'un chemin de dossier (sans séparateur final, sans casse).
    if (-not $Chemin) { return '' }
    try { $plein = [System.IO.Path]::GetFullPath($Chemin) } catch { $plein = $Chemin }
    return $plein.TrimEnd('\', '/').ToLowerInvariant()
}

function Test-LinuxJed {
    <# 2.0.3 : vrai sous Linux (PowerShell 7). #>
    return $script:SousLinux
}

function Get-DossierTemporaireJed {
    <# 2.0.3 : dossier temporaire de l'assistant, <temp>/J-ed/<Nom>. Sous Linux, /tmp est commun à tous les
       comptes : le dossier porte le numéro de l'utilisateur (J-ed-1000), pour ne jamais tomber sur celui d'un autre. #>
    param([string]$Nom)
    $base = 'J-ed'
    if ($script:SousLinux) {
        # Numéro réel du compte (jamais JED_UID_ACTUEL, réglage des tests : le dossier doit appartenir à ce compte).
        $ErrorActionPreference = 'Continue'
        $u = "$(& id -u 2>$null)".Trim()
        if ($u -match '^\d+$') { $base = "J-ed-$u" }
    }
    return [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), $base, $Nom)
}

function Get-UidJed {
    <# 2.0.3 (Linux) : numéro de l'utilisateur qui lance l'assistant (0 = root), ou $null (Windows, inconnu).
       JED_UID_ACTUEL : réservé aux tests automatiques (qui tournent parfois en root). #>
    if (-not $script:SousLinux) { return $null }
    if ("$env:JED_UID_ACTUEL" -match '^\d+$') { return [int]$env:JED_UID_ACTUEL }
    $ErrorActionPreference = 'Continue'
    $u = "$(& id -u 2>$null)".Trim()
    if ($u -match '^\d+$') { return [int]$u }
    return $null
}

function Get-MoteurPowerShellJed {
    <# Programme qui lance les scripts de J-ed : Windows PowerShell 5.1 sous Windows, ce même PowerShell 7 sous Linux. #>
    if ($script:SousLinux) { return [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName }
    return 'powershell.exe'
}

function Invoke-DockerJed {
    <# Lance docker (dans un dossier si demandé) ; renvoie le code et le texte (sortie et erreurs). #>
    param([string]$Dossier, [string[]]$Arguments, [scriptblock]$SurAttente, [scriptblock]$SurLigne)
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        $absent = "docker n'est pas reconnu : Docker Desktop n'est pas installé."
        if ($script:SousLinux) { $absent = "docker n'est pas reconnu : Docker n'est pas installé." }
        return [pscustomobject]@{ Code = 127; Texte = $absent }
    }
    if ($Dossier -and $Arguments.Count -and $Arguments[0] -eq 'compose') {
        Set-ExceptionsProxyJed ([System.IO.Path]::Combine($Dossier, '.env'))
    }
    if ($SurAttente -or $SurLigne) {
        # Depuis la fenêtre : processus à part, pour qu'elle reste active pendant une longue commande.
        $moteur = (Get-Command docker).Source
        $r = Invoke-ScriptJed -Moteur $moteur -Arguments $Arguments -Dossier $Dossier -SurAttente $SurAttente -SurLigne $SurLigne
        return [pscustomobject]@{ Code = $r.Code; Texte = (@($r.Lignes) -join "`n").Trim() }
    }
    # Windows PowerShell 5.1 : avec « Stop » (réglage de la fenêtre), une seule ligne écrite par docker sur la
    # sortie d'erreur arrêterait tout (exception non gérée). Ici, ces lignes sont du texte à lire : « Continue ».
    $ErrorActionPreference = 'Continue'
    if ($Dossier) { Push-Location -LiteralPath $Dossier }
    try {
        $sortie = & docker @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally {
        if ($Dossier) { Pop-Location }
    }
    # Une ligne de la sortie d'erreur arrive comme ErrorRecord : on garde son texte (voir mettre-a-jour.ps1).
    $lignes = @($sortie | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" }
    })
    return [pscustomobject]@{ Code = $code; Texte = ($lignes -join "`n").Trim() }
}

function Set-ExceptionsProxyJed([string]$FichierEnv) {
    # 2.0.3 (recette du 30/11, R9) : pour ${NO_PROXY} dans docker-compose.yml, docker compose préfère la valeur du
    # terminal (sous Ubuntu, celle des réglages du proxy : « localhost,127.0.0.0/8,::1 ») à celle du .env. Le service
    # argos perdait ainsi les exceptions de J-ed (db, redis, argos, ollama, web, 127.0.0.1). Elles sont mises en tête
    # (même règle dans mettre-a-jour.ps1, installer-j-ed.ps1 et reinitialiser-essai.ps1).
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

function Get-ProblemeMotDePasseJed([string]$Mot) {
    <# 2.0.3 (recette du 30/11, R8) : la règle la plus courante (10 caractères au moins) est vérifiée tout de suite,
       avant la confirmation ; J-ed vérifie ensuite toutes ses règles. Renvoie '' si rien à redire. #>
    if ($null -eq $Mot -or $Mot.Length -lt 10) {
        $n = 0
        if ($Mot) { $n = $Mot.Length }
        return "Mot de passe trop court ($n caractère(s)) : il en faut au moins 10."
    }
    return ''
}

function Read-EnvJed([string]$Fichier) {
    <# Variables d'un fichier .env ; comme Docker Compose, la dernière ligne d'une variable compte.
       Usage interne : ne jamais afficher ni journaliser le résultat (il contient les mots de passe). #>
    $valeurs = @{}
    foreach ($ligne in [System.IO.File]::ReadAllLines($Fichier, [System.Text.Encoding]::UTF8)) {
        if ($ligne -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=(.*)$') { $valeurs[$Matches[1]] = $Matches[2].Trim() }
    }
    return $valeurs
}

# --- Installations ---------------------------------------------------------------------------------------

function Get-InstallationJed {
    <# Décrit l'installation d'un dossier : nom du projet, port, version, dossier des sauvegardes. #>
    param([Parameter(Mandatory = $true)][string]$Dossier)
    try { $d = [System.IO.Path]::GetFullPath($Dossier).TrimEnd('\', '/') } catch { $d = $Dossier }
    $res = [pscustomobject]@{
        Dossier = $d; Nom = ''; Port = 8000; Version = ''; DossierSauvegardes = ''; Essai = $false
        Protegee = $false; Valide = $false; Probleme = ''; Etat = 'inconnu'; Ancien = $false; Remplacant = ''
        Melange = @()   # 2.0.5 (R20) : autres dossiers d'où viennent encore des conteneurs de cette installation
    }
    if (-not (Test-Path -LiteralPath $d -PathType Container)) {
        $res.Probleme = 'dossier introuvable (déplacé ou supprimé ?)'
        return $res
    }
    if (-not (Test-Path -LiteralPath (Join-CheminJed $d 'docker-compose.yml'))) {
        $res.Probleme = "docker-compose.yml absent : ce n'est pas le dossier d'une installation de J-ed"
        return $res
    }
    $fichierEnv = Join-CheminJed $d '.env'
    if (-not (Test-Path -LiteralPath $fichierEnv)) {
        $res.Probleme = 'fichier .env absent : installation pas encore configurée'
        return $res
    }
    $valeurs = Read-EnvJed $fichierEnv
    $nom = "$($valeurs['COMPOSE_PROJECT_NAME'])"
    if (-not $nom) {
        $res.Probleme = 'COMPOSE_PROJECT_NAME absent du fichier .env'
        return $res
    }
    $res.Nom = $nom
    if ("$($valeurs['WEB_PORT'])" -match '^\d+$') { $res.Port = [int]$valeurs['WEB_PORT'] }
    $fichierVersion = Join-CheminJed $d 'VERSION'
    if (Test-Path -LiteralPath $fichierVersion) {
        $res.Version = ([System.IO.File]::ReadAllText($fichierVersion)).Trim()
    } else {
        $res.Version = '?'
    }
    $res.DossierSauvegardes = "$($valeurs['DOSSIER_SAUVEGARDES'])"
    $res.Essai = $nom -match 'essai'
    $res.Protegee = $script:NomsProteges -contains $nom
    $res.Valide = $true
    return $res
}

function Get-TexteProtegeeJed($Installation) {
    <# 2.0.2-rc5 (R3) : phrase d'avertissement d'une installation protégée, propre à chacun des deux noms. #>
    if ($Installation.Nom -eq 'japon-explorateur') {
        return "« $($Installation.Nom) » est une installation protégée : c'est sans doute votre installation principale."
    }
    return "« $($Installation.Nom) » est une installation protégée : c'est votre installation d'essai de référence."
}

function Get-FichierListeJed {
    <# Fichier où l'assistant garde les dossiers d'installation déjà vus (chemins seulement). #>
    if ($script:SousLinux) {
        # 2.0.3 : emplacement habituel des données d'un programme sous Linux (~/.local/share).
        $base = $env:XDG_DATA_HOME
        if (-not $base) { $base = Join-CheminJed (Join-CheminJed ([Environment]::GetFolderPath('UserProfile')) '.local') 'share' }
        return Join-CheminJed (Join-CheminJed $base 'J-ed') 'installations.txt'
    }
    $base = $env:LOCALAPPDATA
    if (-not $base) { $base = [System.IO.Path]::GetTempPath() }
    return Join-CheminJed (Join-CheminJed $base 'J-ed') 'installations.txt'
}

function Read-ListeInstallationsJed([string]$Fichier) {
    if (-not $Fichier -or -not (Test-Path -LiteralPath $Fichier)) { return ,@() }
    $vus = @{}
    $liste = New-Object System.Collections.Generic.List[string]
    foreach ($ligne in [System.IO.File]::ReadAllLines($Fichier, [System.Text.Encoding]::UTF8)) {
        $chemin = $ligne.Trim()
        if (-not $chemin) { continue }
        $cle = Get-CleCheminJed $chemin
        if (-not $vus.ContainsKey($cle)) { $vus[$cle] = $true; $liste.Add($chemin) }
    }
    return ,$liste.ToArray()
}

function Add-InstallationListeJed {
    <# Ajoute un dossier à la liste gardée (sans doublon). Ne renvoie rien. #>
    param([string]$Fichier, [string]$Dossier)
    $actuels = Read-ListeInstallationsJed $Fichier
    $cle = Get-CleCheminJed $Dossier
    foreach ($c in $actuels) { if ((Get-CleCheminJed $c) -eq $cle) { return } }
    $parent = Split-Path -Parent $Fichier
    if ($parent) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
    $plein = [System.IO.Path]::GetFullPath($Dossier).TrimEnd('\', '/')
    [System.IO.File]::AppendAllText($Fichier, "$plein`r`n", $script:Utf8SansBom)
}

function Remove-InstallationListeJed {
    <# 2.0.5 (lot 2) : retire un dossier de la liste gardée (après le ménage : il est à la Corbeille). Le dossier
       lui-même n'est pas touché. Ne renvoie rien. #>
    param([string]$Fichier, [string]$Dossier)
    if (-not $Fichier -or -not (Test-Path -LiteralPath $Fichier)) { return }
    $cle = Get-CleCheminJed $Dossier
    # 2.0.5 : défaut du lot 2 corrigé. Read-ListeInstallationsJed renvoie « ,$tableau » : passé directement au tube,
    # le tableau arrivait en UN seul élément, et la liste était réécrite sur une seule ligne (« a b c »).
    $toutes = Read-ListeInstallationsJed $Fichier
    $gardes = @($toutes | Where-Object { (Get-CleCheminJed $_) -ne $cle })
    $texte = ''
    foreach ($g in $gardes) { $texte += "$g`r`n" }
    [System.IO.File]::WriteAllText($Fichier, $texte, $script:Utf8SansBom)
}

function Find-InstallationsJed {
    <# Toutes les installations connues : celles que Docker voit (docker compose ls -a) et celles de la liste
       gardée (une installation arrêtée par « down » n'apparaît plus dans Docker). Les nouvelles installations
       valides trouvées par Docker sont ajoutées à la liste. #>
    param([string]$Fichier = (Get-FichierListeJed))
    $dossiers = New-Object System.Collections.Generic.List[string]
    $etats = @{}
    $groupesDocker = New-Object System.Collections.Generic.List[object]
    $ls = Invoke-DockerJed '' @('compose', 'ls', '-a', '--format', 'json')
    # 2.0.2-rc5 (R22) : si Docker ne répond pas, l'état des installations est inconnu (et non « arrêtée »).
    $dockerMuet = ($ls.Code -ne 0)
    if ($ls.Code -eq 0 -and $ls.Texte) {
        $projets = @()
        try { $projets = @(($ls.Texte | ConvertFrom-Json) | ForEach-Object { $_ }) } catch { $projets = @() }
        foreach ($projet in $projets) {
            $dansProjet = New-Object System.Collections.Generic.List[string]
            foreach ($f in ("$($projet.ConfigFiles)" -split ',')) {
                if (-not $f.Trim()) { continue }
                $dossier = Split-Path -Parent $f.Trim()
                $dossiers.Add($dossier)
                $etats[(Get-CleCheminJed $dossier)] = "$($projet.Status)"
                if (-not @($dansProjet | Where-Object { (Get-CleCheminJed $_) -eq (Get-CleCheminJed $dossier) }).Count) { $dansProjet.Add($dossier) }
            }
            if ($dansProjet.Count -gt 1) { $groupesDocker.Add(@($dansProjet)) }
        }
    }
    foreach ($d in (Read-ListeInstallationsJed $Fichier)) { $dossiers.Add($d) }

    $vus = @{}
    $resultat = New-Object System.Collections.Generic.List[object]
    foreach ($d in $dossiers) {
        $cle = Get-CleCheminJed $d
        if ($vus.ContainsKey($cle)) { continue }
        $vus[$cle] = $true
        $inst = Get-InstallationJed $d
        if ($etats.ContainsKey($cle)) {
            if ($etats[$cle] -match 'running') { $inst.Etat = 'en marche' } else { $inst.Etat = 'arrêtée' }
            if ($inst.Valide -and $Fichier) { Add-InstallationListeJed $Fichier $inst.Dossier }
        } elseif ($inst.Valide) {
            if ($dockerMuet) { $inst.Etat = '? (Docker arrêté)' } else { $inst.Etat = 'arrêtée' }
        }
        $resultat.Add($inst)
    }
    Set-MelangeJed $resultat $groupesDocker.ToArray()
    Set-AnciensDossiersJed $resultat
    return ,@($resultat | Sort-Object -Property Nom, Dossier)
}

function Set-MelangeJed {
    <# 2.0.5 (R20, recette 2.0.4) : quand les conteneurs d'une même installation viennent de plusieurs dossiers
       (« docker compose up -d » lancé depuis un ancien dossier), Docker les montrait tous « en marche » : deux lignes
       pour une installation. Une seule reste en service, celle de la version la plus récente ; elle porte la liste
       des autres dossiers (Melange, avertissement « dossiers mélangés ») ; les autres deviennent « ancien dossier ». #>
    param($Installations, [object[]]$Groupes = @())
    foreach ($g in $Groupes) {
        $cles = @{}
        foreach ($d in @($g)) { $cles[(Get-CleCheminJed $d)] = $true }
        $membres = @($Installations | Where-Object { $_.Valide -and $cles.ContainsKey((Get-CleCheminJed $_.Dossier)) })
        if ($membres.Count -lt 2) { continue }
        $service = $membres[0]
        foreach ($m in $membres) { if ((Compare-VersionJed $m.Version $service.Version) -gt 0) { $service = $m } }
        $autres = @($membres | Where-Object { -not [object]::ReferenceEquals($_, $service) })
        $service.Melange = @($autres | ForEach-Object { $_.Dossier })
        foreach ($a in $autres) {
            $a.Ancien = $true
            $a.Remplacant = $service.Dossier
            $a.Etat = "ancien dossier (en service : $($service.Version))"
        }
    }
}

function Set-AnciensDossiersJed {
    <# 2.0.2-rc5 (R10) : après une mise à jour, l'ancien dossier (gardé exprès) porte le même nom de projet que la
       nouvelle version. Dans chaque groupe de même nom, l'installation en service est celle qui est en marche ;
       si aucune ne l'est, celle de la version la plus récente. Les autres sont marquées « ancien dossier ». #>
    param($Installations)
    $groupes = @{}
    foreach ($i in $Installations) {
        if (-not $i.Valide -or -not $i.Nom) { continue }
        $cle = $i.Nom.ToLowerInvariant()
        if (-not $groupes.ContainsKey($cle)) { $groupes[$cle] = New-Object System.Collections.Generic.List[object] }
        $groupes[$cle].Add($i)
    }
    foreach ($g in $groupes.Values) {
        if ($g.Count -lt 2) { continue }
        $actuelle = $null
        foreach ($i in $g) { if ($i.Etat -eq 'en marche') { $actuelle = $i; break } }
        if (-not $actuelle) {
            foreach ($i in $g) {
                if (-not $actuelle -or (Compare-VersionJed $i.Version $actuelle.Version) -gt 0) { $actuelle = $i }
            }
        }
        foreach ($i in $g) {
            if ([object]::ReferenceEquals($i, $actuelle)) { continue }
            if ($i.Etat -eq 'en marche') { continue }
            $i.Ancien = $true
            $i.Remplacant = $actuelle.Dossier
            $i.Etat = "ancien dossier (en service : $($actuelle.Version))"
        }
    }
}

# --- Prérequis ---------------------------------------------------------------------------------------------

function Get-FaitsSystemeJed {
    <# Relève les faits utiles aux prérequis. Chaque valeur inconnue vaut $null. #>
    param([string]$Dossier)
    $faits = [ordered]@{
        Windows = ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
        Bits64 = [Environment]::Is64BitOperatingSystem
        Build = [Environment]::OSVersion.Version.Build
        MemoireGo = $null; Virtualisation = $null; Wsl = $null
        DockerInstalle = [bool](Get-Command docker -ErrorAction SilentlyContinue)
        DockerDemarre = $false; DisqueLibreGo = $null
        # 2.0.3 (Linux)
        Linux = $script:SousLinux; Avx = $null; DockerDroits = $null; Root = $null
        PowerShell = "$($PSVersionTable.PSVersion)"
        # 2.0.5 (lot 3, D5) : Docker en train de démarrer ; Docker démarre-t-il avec l'ordinateur ($null : inconnu).
        DockerEnDemarrage = $false; DockerAuDemarrage = $null
    }
    if ($faits.Linux) {
        try {
            foreach ($l in [System.IO.File]::ReadAllLines('/proc/meminfo')) {
                if ($l -match '^MemTotal:\s+(\d+) kB') { $faits.MemoireGo = [Math]::Round([double]$Matches[1] / 1MB, 1) }
            }
        } catch { }
        try { $faits.Avx = ([System.IO.File]::ReadAllText('/proc/cpuinfo') -match '(?m)^flags\s*:.*\bavx\b') } catch { }
        $faits.Root = ((Get-UidJed) -eq 0)
    }
    if ($faits.Windows) {
        try {
            $ordi = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
            $faits.MemoireGo = [Math]::Round($ordi.TotalPhysicalMemory / 1GB, 1)
            # Un hyperviseur déjà actif (WSL 2, Hyper-V) prouve que la virtualisation est disponible.
            if ($ordi.HypervisorPresent) { $faits.Virtualisation = $true }
        } catch { }
        if ($null -eq $faits.Virtualisation) {
            try {
                $proc = @(Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop)[0]
                $faits.Virtualisation = [bool]$proc.VirtualizationFirmwareEnabled
            } catch { }
        }
        if (Get-Command wsl.exe -ErrorAction SilentlyContinue) {
            $ErrorActionPreference = 'Continue'   # voir Invoke-DockerJed (Windows PowerShell 5.1)
            & wsl.exe --status *> $null
            $faits.Wsl = ($LASTEXITCODE -eq 0)
        } else {
            $faits.Wsl = $false
        }
    }
    if ($faits.DockerInstalle) {
        $info = Invoke-DockerJed '' @('info')
        $faits.DockerDemarre = ($info.Code -eq 0)
        # 2.0.3 (Linux) : compte hors du groupe docker (« permission denied … docker.sock »).
        if ($faits.Linux) { $faits.DockerDroits = -not ($info.Texte -match '(?i)permission denied') }
        if (-not $faits.DockerDemarre) { $faits.DockerEnDemarrage = ((Test-DockerDemarreJed) -eq 'demarre') }
        if ($faits.Linux) { $faits.DockerAuDemarrage = Get-DemarrageDockerLinuxJed }
        elseif ($faits.Windows) { $faits.DockerAuDemarrage = Get-DemarrageDockerDesktopJed }
    }
    try {
        $racine = [System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($(if ($Dossier) { $Dossier } else { '.' })))
        $faits.DisqueLibreGo = [Math]::Round((New-Object System.IO.DriveInfo($racine)).AvailableFreeSpace / 1GB, 1)
    } catch { }
    return [pscustomobject]$faits
}

function Get-FaitJed($Faits, [string]$Nom) {
    <# Valeur d'un fait, ou $null s'il n'a pas été relevé (mode strict : pas d'erreur pour une propriété absente). #>
    $p = $Faits.PSObject.Properties[$Nom]
    if ($p) { return $p.Value }
    return $null
}

function Format-NombreJed([double]$Nombre) {
    <# 15,9 et non 15.9 : nombres à la française dans les messages. #>
    return $Nombre.ToString('0.#', [System.Globalization.CultureInfo]::GetCultureInfo('fr-FR'))
}

function New-ControleJed([string]$Cle, [string]$Libelle, [string]$Niveau, [string]$Detail, [string]$Ancre, [string]$Conseil = '') {
    <# 2.0.3 : -Conseil, ce qu'il faut faire, en une ou deux lignes (affiché par le menu texte de Linux). #>
    return [pscustomobject]@{
        Cle = $Cle; Libelle = $Libelle; Niveau = $Niveau; Detail = $Detail; Aide = "$($script:PageAide)#$Ancre"; Conseil = $Conseil
    }
}

function Test-PrerequisLinuxJed {
    <# 2.0.3 : prérequis sous Linux (Ubuntu) : mêmes niveaux, autres points (Docker Engine, groupe docker,
       PowerShell, AVX, pas de root). #>
    param([Parameter(Mandatory = $true)]$Faits)
    $c = New-Object System.Collections.Generic.List[object]
    if ($Faits.Root) {
        $c.Add((New-ControleJed 'root' 'Compte' 'erreur' 'Lancé en administrateur (sudo ou root).' 'compte' 'Fermez, puis relancez j-ed.sh depuis votre compte, sans sudo.'))
    }
    if (-not $Faits.Bits64) {
        $c.Add((New-ControleJed 'systeme' 'Linux 64 bits' 'erreur' 'Docker et J-ed demandent un Linux 64 bits.' 'configuration'))
    } else {
        $c.Add((New-ControleJed 'systeme' 'Linux' 'ok' 'Linux 64 bits.' 'configuration'))
    }
    if ($null -eq $Faits.MemoireGo) {
        $c.Add((New-ControleJed 'memoire' 'Mémoire' 'attention' 'Mémoire inconnue : 8 Go sont conseillés.' 'configuration'))
    } elseif ($Faits.MemoireGo -lt 4) {
        $c.Add((New-ControleJed 'memoire' 'Mémoire' 'erreur' "$(Format-NombreJed $Faits.MemoireGo) Go : trop peu pour Docker et J-ed (8 Go conseillés)." 'configuration'))
    } elseif ($Faits.MemoireGo -lt 7.5) {
        $c.Add((New-ControleJed 'memoire' 'Mémoire' 'attention' "$(Format-NombreJed $Faits.MemoireGo) Go : J-ed fonctionnera, lentement ; 8 Go sont conseillés." 'configuration'))
    } else {
        $c.Add((New-ControleJed 'memoire' 'Mémoire' 'ok' "$(Format-NombreJed $Faits.MemoireGo) Go." 'configuration'))
    }
    if ($null -eq $Faits.Avx) {
        $c.Add((New-ControleJed 'avx' 'Processeur' 'attention' 'Impossible de savoir si le processeur a l''instruction AVX.' 'processeur'))
    } elseif ($Faits.Avx) {
        $c.Add((New-ControleJed 'avx' 'Processeur' 'ok' 'Instruction AVX présente (Argos, IA locale).' 'processeur'))
    } else {
        $c.Add((New-ControleJed 'avx' 'Processeur' 'attention' 'Pas d''instruction AVX : la traduction Argos et l''IA locale ne fonctionneront pas.' 'processeur' 'Machine virtuelle : choisissez le type de processeur « host » (Proxmox : Hardware → Processors).'))
    }
    if (-not $Faits.DockerInstalle) {
        $c.Add((New-ControleJed 'docker' 'Docker Engine' 'erreur' 'Pas installé.' 'docker' 'Installez Docker Engine depuis le dépôt de Docker (voir « Avant de commencer (Linux) »).'))
    } elseif ($Faits.DockerDroits -eq $false) {
        $c.Add((New-ControleJed 'docker' 'Docker Engine' 'erreur' 'Installé, mais votre compte n''a pas le droit de l''utiliser.' 'groupe-docker' 'Tapez « sudo usermod -aG docker $USER », puis déconnectez-vous et reconnectez-vous (ou redémarrez).'))
    } elseif (-not $Faits.DockerDemarre -and (Get-FaitJed $Faits 'DockerEnDemarrage')) {
        $c.Add((New-ControleJed 'docker' 'Docker Engine' 'attention' 'Docker démarre… (après l''allumage, cela peut prendre plusieurs minutes).' 'docker' 'Patientez une minute, puis revenez au menu.'))
    } elseif (-not $Faits.DockerDemarre) {
        $c.Add((New-ControleJed 'docker' 'Docker Engine' 'erreur' 'Installé mais ne répond pas.' 'docker' 'Tapez « sudo systemctl start docker », puis recommencez.'))
    } else {
        $c.Add((New-ControleJed 'docker' 'Docker Engine' 'ok' 'Démarré.' 'docker'))
    }
    # 2.0.5 (lot 3, D5) : lecture seule ; rien n'est changé.
    if ($Faits.DockerInstalle -and $Faits.PSObject.Properties['DockerAuDemarrage']) {
        if ($Faits.DockerAuDemarrage -eq $true) {
            $c.Add((New-ControleJed 'demarrage' 'Démarrage avec l''ordinateur' 'ok' 'Docker démarre avec l''ordinateur, et J-ed avec lui (sauf après « Arrêter »).' 'docker-demarrage'))
        } elseif ($Faits.DockerAuDemarrage -eq $false) {
            $c.Add((New-ControleJed 'demarrage' 'Démarrage avec l''ordinateur' 'attention' 'Docker ne démarre pas avec l''ordinateur : J-ed non plus.' 'docker-demarrage' 'Si vous le souhaitez : « sudo systemctl enable docker » (aide « Démarrer J-ed avec l''ordinateur »).'))
        }
    }
    $vps = ConvertTo-VersionJed $Faits.PowerShell
    if ($vps -and $vps -lt [version]'7.4') {
        $c.Add((New-ControleJed 'powershell' 'PowerShell' 'attention' "Version $($Faits.PowerShell) : 7.4 ou plus récente conseillée." 'powershell' 'Installez PowerShell 7.6 (voir « Avant de commencer (Linux) »).'))
    } else {
        $c.Add((New-ControleJed 'powershell' 'PowerShell' 'ok' "Version $($Faits.PowerShell)." 'powershell'))
    }
    if ($null -eq $Faits.DisqueLibreGo) {
        $c.Add((New-ControleJed 'disque' 'Place sur le disque' 'attention' 'Place libre inconnue : 20 Go sont conseillés.' 'disque'))
    } elseif ($Faits.DisqueLibreGo -lt 10) {
        $c.Add((New-ControleJed 'disque' 'Place sur le disque' 'erreur' "$(Format-NombreJed $Faits.DisqueLibreGo) Go libres : trop peu (20 Go conseillés)." 'disque'))
    } elseif ($Faits.DisqueLibreGo -lt 20) {
        $c.Add((New-ControleJed 'disque' 'Place sur le disque' 'attention' "$(Format-NombreJed $Faits.DisqueLibreGo) Go libres : juste (20 Go conseillés)." 'disque'))
    } else {
        $c.Add((New-ControleJed 'disque' 'Place sur le disque' 'ok' "$(Format-NombreJed $Faits.DisqueLibreGo) Go libres." 'disque'))
    }
    foreach ($x in $c) { $x.Aide = $x.Aide -replace '^[^#]*', $script:PageAideLinux }   # aide propre à Linux
    return ,$c.ToArray()
}

function Test-PrerequisJed {
    <# Évalue les faits relevés : un contrôle par point, niveau ok, attention ou erreur. #>
    param([Parameter(Mandatory = $true)]$Faits)
    if ($Faits.Linux) { return Test-PrerequisLinuxJed $Faits }
    $c = New-Object System.Collections.Generic.List[object]
    if (-not $Faits.Windows) {
        $c.Add((New-ControleJed 'windows' 'Windows' 'erreur' "L'assistant fonctionne sous Windows 10 ou 11." 'configuration'))
    } elseif (-not $Faits.Bits64) {
        $c.Add((New-ControleJed 'windows' 'Windows 64 bits' 'erreur' 'Docker Desktop demande un Windows 64 bits.' 'configuration'))
    } elseif ($Faits.Build -lt 19045 -or ($Faits.Build -ge 22000 -and $Faits.Build -lt 22631)) {
        # Docker Desktop demande Windows 10 22H2 (19045) ou Windows 11 23H2 (22631) au moins (documentation, 23/11/2026).
        $c.Add((New-ControleJed 'windows' 'Version de Windows' 'attention' "Windows trop ancien pour Docker Desktop (version $($Faits.Build)) : faites les mises à jour de Windows." 'configuration'))
    } else {
        $c.Add((New-ControleJed 'windows' 'Windows' 'ok' 'Windows 64 bits à jour.' 'configuration'))
    }
    if ($null -eq $Faits.MemoireGo) {
        $c.Add((New-ControleJed 'memoire' 'Mémoire' 'attention' 'Mémoire inconnue : 8 Go sont conseillés.' 'configuration'))
    } elseif ($Faits.MemoireGo -lt 4) {
        $c.Add((New-ControleJed 'memoire' 'Mémoire' 'erreur' "$(Format-NombreJed $Faits.MemoireGo) Go : trop peu pour Docker et J-ed (8 Go conseillés)." 'configuration'))
    } elseif ($Faits.MemoireGo -lt 7.5) {
        $c.Add((New-ControleJed 'memoire' 'Mémoire' 'attention' "$(Format-NombreJed $Faits.MemoireGo) Go : J-ed fonctionnera, lentement ; 8 Go sont conseillés." 'configuration'))
    } else {
        $c.Add((New-ControleJed 'memoire' 'Mémoire' 'ok' "$(Format-NombreJed $Faits.MemoireGo) Go." 'configuration'))
    }
    if ($null -eq $Faits.Virtualisation) {
        $c.Add((New-ControleJed 'virtualisation' 'Virtualisation' 'attention' 'Impossible de savoir si la virtualisation est active.' 'virtualisation'))
    } elseif ($Faits.Virtualisation) {
        $c.Add((New-ControleJed 'virtualisation' 'Virtualisation' 'ok' 'Active.' 'virtualisation'))
    } else {
        $c.Add((New-ControleJed 'virtualisation' 'Virtualisation' 'erreur' "Désactivée : elle s'active dans les réglages de démarrage de l'ordinateur (BIOS)." 'virtualisation'))
    }
    if ($Faits.Wsl) {
        $c.Add((New-ControleJed 'wsl' 'WSL' 'ok' 'Installé.' 'wsl'))
    } else {
        $c.Add((New-ControleJed 'wsl' 'WSL' 'erreur' "Pas installé : une commande suffit, puis un redémarrage." 'wsl'))
    }
    if (-not $Faits.DockerInstalle) {
        $c.Add((New-ControleJed 'docker' 'Docker Desktop' 'erreur' "Pas installé." 'docker'))
    } elseif (-not $Faits.DockerDemarre -and (Get-FaitJed $Faits 'DockerEnDemarrage')) {
        $c.Add((New-ControleJed 'docker' 'Docker Desktop' 'attention' "Docker Desktop démarre… (après l'allumage, cela peut prendre plusieurs minutes) : patientez, puis « Actualiser »." 'docker-demarre'))
    } elseif (-not $Faits.DockerDemarre) {
        $c.Add((New-ControleJed 'docker' 'Docker Desktop' 'erreur' "Installé mais pas démarré : lancez Docker Desktop et attendez la baleine immobile." 'docker-demarre'))
    } else {
        $c.Add((New-ControleJed 'docker' 'Docker Desktop' 'ok' 'Démarré.' 'docker'))
    }
    # 2.0.5 (lot 3, D5) : lecture seule du réglage de Docker Desktop ; l'assistant ne le change pas.
    if ($Faits.DockerInstalle -and $Faits.PSObject.Properties['DockerAuDemarrage']) {
        if ($Faits.DockerAuDemarrage -eq $true) {
            $c.Add((New-ControleJed 'demarrage' 'Démarrage avec Windows' 'ok' 'Docker Desktop démarre avec la session Windows, et J-ed avec lui (sauf après « Arrêter »).' 'docker-demarre'))
        } elseif ($Faits.DockerAuDemarrage -eq $false) {
            $c.Add((New-ControleJed 'demarrage' 'Démarrage avec Windows' 'attention' "Docker Desktop ne démarre pas avec la session Windows : J-ed non plus. Si vous le souhaitez : Docker Desktop, Settings → General, « Start Docker Desktop when you sign in to your computer »." 'docker-demarre'))
        } else {
            $c.Add((New-ControleJed 'demarrage' 'Démarrage avec Windows' 'attention' "Inconnu (réglage de Docker Desktop introuvable). Pour le voir : Docker Desktop, Settings → General, « Start Docker Desktop when you sign in to your computer »." 'docker-demarre'))
        }
    }
    if ($null -eq $Faits.DisqueLibreGo) {
        $c.Add((New-ControleJed 'disque' 'Place sur le disque' 'attention' 'Place libre inconnue : 20 Go sont conseillés.' 'disque'))
    } elseif ($Faits.DisqueLibreGo -lt 10) {
        $c.Add((New-ControleJed 'disque' 'Place sur le disque' 'erreur' "$(Format-NombreJed $Faits.DisqueLibreGo) Go libres : trop peu (20 Go conseillés)." 'disque'))
    } elseif ($Faits.DisqueLibreGo -lt 20) {
        $c.Add((New-ControleJed 'disque' 'Place sur le disque' 'attention' "$(Format-NombreJed $Faits.DisqueLibreGo) Go libres : juste (20 Go conseillés)." 'disque'))
    } else {
        $c.Add((New-ControleJed 'disque' 'Place sur le disque' 'ok' "$(Format-NombreJed $Faits.DisqueLibreGo) Go libres." 'disque'))
    }
    return ,$c.ToArray()
}

# --- Nouvelle installation -----------------------------------------------------------------------------

function Get-VolumesDockerJed {
    $r = Invoke-DockerJed '' @('volume', 'ls', '--format', '{{.Name}}')
    if ($r.Code -ne 0) { return $null }
    return ,@($r.Texte -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function Test-NomProjetJed {
    <# Un nom de projet neuf : jamais celui d'une installation existante, ni d'anciens volumes de données. #>
    param([string]$Nom, $Installations = @(), $Volumes = @())
    $ko = { param($r) [pscustomobject]@{ Ok = $false; Raison = $r } }
    if (-not $Nom) { return & $ko 'Choisissez un nom.' }
    if ($Nom -cnotmatch '^[a-z0-9][a-z0-9_-]{0,39}$') {
        return & $ko 'Lettres minuscules sans accent, chiffres, « - » ou « _ » seulement (40 au plus), en commençant par une lettre ou un chiffre.'
    }
    if ($script:NomsProteges -contains $Nom) { return & $ko "« $Nom » est un nom réservé : choisissez-en un autre." }
    foreach ($i in @($Installations)) {
        if ($i.Nom -eq $Nom) { return & $ko "« $Nom » est déjà le nom de l'installation de $($i.Dossier)." }
    }
    if ($null -eq $Volumes) { return & $ko 'Impossible de lire la liste des volumes de Docker : Docker Desktop est-il démarré ?' }
    foreach ($v in @($Volumes)) {
        if ($v.StartsWith("$($Nom)_")) {
            return & $ko "Des données d'une installation « $Nom » existent encore dans Docker ($v) : choisissez un autre nom."
        }
    }
    return [pscustomobject]@{ Ok = $true; Raison = '' }
}

function Test-EcouteLibreJed([int]$Port) {
    <# Vrai si aucun programme n'écoute déjà sur ce port de l'ordinateur. #>
    $ecoute = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $Port)
    try { $ecoute.Start(); return $true } catch { return $false } finally { try { $ecoute.Stop() } catch { } }
}

function Test-PortJed {
    param([int]$Port, $Installations = @(), [switch]$SansEcoute)
    if ($Port -lt 1024 -or $Port -gt 65535) { return [pscustomobject]@{ Ok = $false; Raison = 'Choisissez un port entre 1024 et 65535.' } }
    foreach ($i in @($Installations)) {
        if ($i.Valide -and $i.Port -eq $Port) {
            return [pscustomobject]@{ Ok = $false; Raison = "Le port $Port est déjà celui de l'installation « $($i.Nom) »." }
        }
    }
    if (-not $SansEcoute -and -not (Test-EcouteLibreJed $Port)) {
        return [pscustomobject]@{ Ok = $false; Raison = "Le port $Port est déjà utilisé par un autre programme." }
    }
    return [pscustomobject]@{ Ok = $true; Raison = '' }
}

function Get-NomProposeJed {
    <# Nom libre proposé pour une nouvelle installation : « jed », sinon « jed-2 », « jed-3 »… ('' si aucun). #>
    param([string]$Base = 'jed', $Installations = @(), $Volumes = @())
    if ((Test-NomProjetJed $Base $Installations $Volumes).Ok) { return $Base }
    for ($n = 2; $n -lt 100; $n++) {
        if ((Test-NomProjetJed "$Base-$n" $Installations $Volumes).Ok) { return "$Base-$n" }
    }
    return ''
}

function Get-PortLibreJed {
    param($Installations = @(), [int]$Debut = 8000)
    for ($p = $Debut; $p -lt $Debut + 200; $p++) {
        if ((Test-PortJed $p $Installations).Ok) { return $p }
    }
    return $null
}

function Get-EmplacementParDefautJed {
    <# Dossier parent commun des installations existantes s'il y en a un, sinon C:\J-ed ; puis « nom-version ». #>
    param($Installations = @(), [string]$Nom, [string]$Version)
    $parents = @(@($Installations) | Where-Object { $_.Valide } |
        ForEach-Object { Split-Path -Parent $_.Dossier } | Sort-Object -Unique)
    $parent = 'C:\J-ed'
    if ($script:SousLinux) { $parent = Join-CheminJed ([Environment]::GetFolderPath('UserProfile')) 'J-ed' }   # 2.0.3 (D5)
    if ($parents.Count -eq 1) { $parent = $parents[0] }
    $feuille = $Nom
    if ($Version) { $feuille = "$Nom-$Version" }
    return Join-CheminJed $parent $feuille
}

function Get-DestinationMiseAJourJed {
    <# 2.0.3 (recette du 01/12, R13) : dossier de la nouvelle version pour le menu Linux, « nom-version » à côté du
       dossier actuel, comme à l'installation (décision D5), au lieu du nom de l'archive. Sous Linux, toutes les
       installations sont dans ~/J-ed : deux installations mises à jour avec la même archive demandaient le même
       dossier, et la seconde s'arrêtait (« le dossier de destination existe déjà »). Si le nom est pris (ou si c'est
       le dossier actuel, pour une réinstallation de la même version) : « -2 », « -3 »… Rien n'est créé ici. #>
    param($Installation, [string]$Version)
    $parent = Split-Path -Parent $Installation.Dossier
    $base = "$($Installation.Nom)-$Version"
    $actuel = $Installation.Dossier.TrimEnd('\', '/')
    $d = Join-CheminJed $parent $base
    $n = 2
    while ((Test-Path -LiteralPath $d) -or $d.TrimEnd('\', '/') -eq $actuel) {
        $d = Join-CheminJed $parent "$base-$n"
        $n++
    }
    return $d
}

# --- Archive et empreinte ------------------------------------------------------------------------------

function Find-FichierEmpreinteJed([string]$Archive) {
    <# Comme mettre-a-jour.ps1 : « archive.zip.sha256 », puis « archive.sha256 », à côté de l'archive. #>
    foreach ($c in @("$Archive.sha256", [System.IO.Path]::ChangeExtension($Archive, '.sha256'))) {
        if (Test-Path -LiteralPath $c -PathType Leaf) { return $c }
    }
    return $null
}

function Test-EmpreinteJed {
    param([string]$Archive, [string]$Empreinte)
    $res = [pscustomobject]@{ Ok = $false; Attendue = ''; Calculee = ''; Raison = '' }
    if (-not (Test-Path -LiteralPath $Archive -PathType Leaf)) { $res.Raison = "Archive introuvable : $Archive"; return $res }
    if (-not $Empreinte) { $Empreinte = Find-FichierEmpreinteJed $Archive }
    if (-not $Empreinte -or -not (Test-Path -LiteralPath $Empreinte -PathType Leaf)) {
        $res.Raison = "Fichier d'empreinte (.sha256) introuvable : sélectionnez-le."
        return $res
    }
    $texte = ([System.IO.File]::ReadAllText($Empreinte)).Trim()
    $res.Attendue = (($texte -split '\s+')[0]).ToLowerInvariant()
    $res.Calculee = (Get-FileHash -LiteralPath $Archive -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($res.Attendue -ne $res.Calculee) {
        $res.Raison = "L'empreinte ne correspond pas : archive incomplète, abîmée, ou empreinte d'une autre version."
        return $res
    }
    $res.Ok = $true
    return $res
}

function Get-EntreeArchiveJed($Zip, [string]$Nom) {
    $motif = '^([^/]+/)?' + [regex]::Escape($Nom) + '$'
    return $Zip.Entries | Where-Object { $_.FullName -match $motif } | Select-Object -First 1
}

function Get-VersionArchiveJed([string]$Archive) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $z = [System.IO.Compression.ZipFile]::OpenRead($Archive)
    try {
        $e = Get-EntreeArchiveJed $z 'VERSION'
        if (-not $e) { return $null }
        $lecteur = New-Object System.IO.StreamReader($e.Open())
        try { return $lecteur.ReadToEnd().Trim() } finally { $lecteur.Close() }
    } finally { $z.Dispose() }
}

function Export-ScriptArchiveJed {
    <# Copie un script de l'archive (octet pour octet) dans un dossier : c'est le script de la NOUVELLE
       version qui fait la mise à jour, comme le demande l'aide. #>
    param([string]$Archive, [string]$Nom = 'mettre-a-jour.ps1', [string]$Dossier)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    New-Item -ItemType Directory -Force -Path $Dossier | Out-Null
    $z = [System.IO.Compression.ZipFile]::OpenRead($Archive)
    try {
        $e = Get-EntreeArchiveJed $z $Nom
        if (-not $e) { return $null }
        $cible = Join-CheminJed $Dossier $Nom
        $entree = $e.Open()
        $sortie = [System.IO.File]::Create($cible)
        try { $entree.CopyTo($sortie) } finally { $sortie.Close(); $entree.Close() }
        return $cible
    } finally { $z.Dispose() }
}

# --- Lancer un script ----------------------------------------------------------------------------------

function New-ArgumentsMiseAJourJed {
    <# Arguments de powershell.exe pour mettre-a-jour.ps1. Jamais -Oui : l'utilisateur confirme lui-même. #>
    param([string]$Script, [string]$Archive, [string]$Actuel, [string]$DossierSauvegardes, [string]$Empreinte,
          [string[]]$Autres = @())
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Script, '-Archive', $Archive, '-Actuel', $Actuel)
    if ($DossierSauvegardes) { $a += @('-DossierSauvegardes', $DossierSauvegardes) }
    if ($Empreinte) { $a += @('-Empreinte', $Empreinte) }
    foreach ($x in $Autres) { if ($x -ne '-Oui') { $a += $x } }
    return ,$a
}

function New-ArgumentsVerificationJed {
    param([string]$Script, [string]$Dossier, [switch]$AvecTests, [switch]$AvecSources)
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Script, '-Dossier', $Dossier)
    if ($AvecTests) { $a += '-AvecTests' }
    if ($AvecSources) { $a += '-AvecSources' }
    return ,$a
}

function ConvertTo-ArgumentWindowsJed([string]$Argument) {
    <# Met un argument entre guillemets selon les règles de Windows (CommandLineToArgvW). #>
    if ($Argument -and $Argument -notmatch '[\s"]') { return $Argument }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $barres = 0
    foreach ($ch in $Argument.ToCharArray()) {
        if ($ch -eq '\') { $barres++; continue }
        if ($ch -eq '"') { [void]$sb.Append('\' * ($barres * 2 + 1)); [void]$sb.Append('"') }
        else { [void]$sb.Append('\' * $barres); [void]$sb.Append($ch) }
        $barres = 0
    }
    [void]$sb.Append('\' * ($barres * 2))
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Join-ArgumentsJed([string[]]$Arguments) {
    return (@($Arguments | ForEach-Object { ConvertTo-ArgumentWindowsJed $_ }) -join ' ')
}

function Read-JournalJed([string]$Fichier) {
    <# Lignes du journal de mise à jour (format du contrat), lues sans gêner le script qui écrit. #>
    $entrees = New-Object System.Collections.Generic.List[object]
    if (-not $Fichier -or -not (Test-Path -LiteralPath $Fichier)) { return ,$entrees.ToArray() }
    $flux = [System.IO.File]::Open($Fichier, 'Open', 'Read', 'ReadWrite')
    try {
        $lecteur = New-Object System.IO.StreamReader($flux, [System.Text.Encoding]::UTF8)
        $texte = $lecteur.ReadToEnd()
    } finally { $flux.Close() }
    foreach ($ligne in ($texte -split "`r?`n")) {
        if ($ligne -match '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d) ([A-Z]+) ?(.*)$') {
            $entrees.Add([pscustomobject]@{ Heure = $Matches[1]; Repere = $Matches[2]; Texte = $Matches[3] })
        } elseif ($ligne -match '^    \| ?(.*)$' -and $entrees.Count -gt 0) {
            $entrees[$entrees.Count - 1].Texte += "`n" + $Matches[1]
        }
    }
    return ,$entrees.ToArray()
}

function Get-EtatJournalJed([string]$Fichier) {
    $etat = [pscustomobject]@{ Etape = ''; QuestionEnAttente = $false; Question = ''; Fin = $false; Code = $null; Resume = '' }
    $derniereQuestion = -1; $derniereReponse = -1; $i = 0
    foreach ($e in (Read-JournalJed $Fichier)) {
        switch ($e.Repere) {
            'ETAPE' { $etat.Etape = $e.Texte }
            'QUESTION' { $derniereQuestion = $i; $etat.Question = $e.Texte }
            'REPONSE' { $derniereReponse = $i }
            'FIN' {
                $etat.Fin = $true
                if ($e.Texte -match '^code=(\d+) ?(.*)$') { $etat.Code = [int]$Matches[1]; $etat.Resume = $Matches[2] }
            }
        }
        $i++
    }
    $etat.QuestionEnAttente = ($derniereQuestion -gt $derniereReponse) -and -not $etat.Fin
    return $etat
}

function Invoke-ScriptJed {
    <# Lance un script dans un autre PowerShell, transmet chaque ligne affichée à -SurLigne, et répond à la
       question du journal (repère QUESTION) par ce que renvoie -SurQuestion : OUI si vrai, sinon refus.
       -SurAttente est appelé pendant l'attente (la fenêtre y garde la main). Renvoie le code de sortie, les
       lignes affichées et le chemin du journal. #>
    param([string]$Moteur = (Get-MoteurPowerShellJed), [string[]]$Arguments, [scriptblock]$SurLigne,
          [scriptblock]$SurQuestion, [scriptblock]$SurAttente, [string]$Dossier, [string]$Entree, [scriptblock]$SurEtape)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Moteur
    if ($Dossier) { $psi.WorkingDirectory = $Dossier }
    $psi.Arguments = Join-ArgumentsJed $Arguments
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    if ($PSBoundParameters.ContainsKey('Entree')) {
        # Réponses connues d'avance (mot de passe, confirmation) : écrites puis entrée fermée. Jamais en argument.
        $p.StandardInput.Write($Entree)
        $p.StandardInput.Close()
    }
    $lignes = New-Object System.Collections.Generic.List[string]
    $journal = $null
    $repondu = $false
    $lectures = @{ 'sortie' = $p.StandardOutput.ReadLineAsync(); 'erreurs' = $p.StandardError.ReadLineAsync() }
    $flux = @{ 'sortie' = $p.StandardOutput; 'erreurs' = $p.StandardError }
    while ($lectures.Count -gt 0) {
        $actif = $false
        foreach ($nom in @($lectures.Keys)) {
            $t = $lectures[$nom]
            if (-not $t.IsCompleted) { continue }
            $actif = $true
            $ligne = $t.Result
            if ($null -eq $ligne) { $lectures.Remove($nom); continue }
            $lignes.Add($ligne)
            if (-not $journal -and $ligne -match '^Journal de (la mise .{1,3} jour|l.installation) : (.+)$') { $journal = $Matches[2].Trim() }
            if ($SurLigne) { & $SurLigne $ligne }
            $lectures[$nom] = $flux[$nom].ReadLineAsync()
        }
        if (-not $repondu -and $journal -and -not $PSBoundParameters.ContainsKey('Entree')) {
            $etat = Get-EtatJournalJed $journal
            if ($etat.QuestionEnAttente) {
                # 2.0.2-rc5 (R9) : la dernière ligne affichée par le script peut arriver après la question ; l'étape en
                # cours est donc prise dans le journal, écrit sans délai, avant d'afficher la question.
                if ($SurEtape -and $etat.Etape) { & $SurEtape $etat.Etape }
                $oui = $false
                if ($SurQuestion) { $oui = [bool](& $SurQuestion $etat.Question) }
                if ($oui) { $p.StandardInput.WriteLine('OUI') } else { $p.StandardInput.WriteLine('non') }
                $p.StandardInput.Close()
                $repondu = $true
            }
        }
        if (-not $actif) {
            if ($SurAttente) { & $SurAttente }
            Start-Sleep -Milliseconds 100
        }
    }
    $p.WaitForExit()
    $code = $p.ExitCode
    $p.Dispose()
    return [pscustomobject]@{ Code = $code; Lignes = $lignes.ToArray(); Journal = $journal; QuestionPosee = $repondu }
}

# --- Messages ------------------------------------------------------------------------------------------

function Test-ProxyEnvJed {
    <# 2.0.2 (N13) : le fichier .env contient-il déjà ce proxy (HTTP_PROXY et HTTPS_PROXY) ? Alors rien à demander
       ni à écrire. Ne renvoie qu'un booléen (le .env contient des secrets). #>
    param([string]$Fichier, [string]$Proxy)
    if (-not $Proxy -or -not (Test-Path -LiteralPath $Fichier)) { return $false }
    $v = Read-EnvJed $Fichier
    return ($v['HTTP_PROXY'] -eq $Proxy -and $v['HTTPS_PROXY'] -eq $Proxy)
}

function Get-DossierNouvelleVersionJed([string[]]$Lignes = @()) {
    <# 2.0.2 (N14) : dossier de la nouvelle version, d'après la sortie de mettre-a-jour.ps1. #>
    foreach ($l in $Lignes) { if ($l -match 'Nouvelle version dans : (.+)$') { return $Matches[1].Trim() } }
    return ''
}

function Get-ConseilDossierInstallationJed {
    <# 2.0.2 (N15) : après une installation qui n'a pas abouti, nommer le dossier à supprimer avant de recommencer
       (comme pour la mise à jour, R8). #>
    param([int]$Code, [string[]]$Lignes = @())
    if ($Code -eq 0) { return '' }
    foreach ($l in $Lignes) {
        if ($l -match '^Le dossier (.+?) a .{1,3}t.{1,3} cr.{1,3}. ; il peut') {
            return ("Avant de recommencer, supprimez ce dossier (par exemple dans $($script:Explorateur)) :`n$($Matches[1])`n" +
                "Il ne contient aucune de vos données. L'assistant ne le supprime pas lui-même.")
        }
    }
    return ''
}

function Get-ConseilDossierMiseAJourJed {
    <# 2.0.2-rc5 (R8) : après un échec, le dossier de la nouvelle version empêche de relancer la mise à jour.
       Dire lequel supprimer, et qu'il ne contient aucune donnée. L'assistant ne supprime rien lui-même ; il ne
       propose pas d'autre nom (décision du 23/11 : noms de dossiers cohérents). Pas de conseil pour le code 5 :
       le dossier sert alors aux instructions affichées. #>
    param([int]$Code, [string[]]$Lignes = @())
    if ($Code -notin @(1, 3, 4)) { return '' }
    $dossier = ''
    foreach ($l in $Lignes) {
        if ($l -match 'le dossier de destination existe déjà : (.+?)\. Supprimez') { $dossier = $Matches[1].Trim(); break }
        if ($l -match 'Nouvelle version dans : (.+)$') { $dossier = $Matches[1].Trim() }
    }
    if (-not $dossier) { return '' }
    return ("Avant de relancer la mise à jour, supprimez ce dossier (par exemple dans $($script:Explorateur)) :`n$dossier`n" +
        "Il ne contient que les fichiers de la nouvelle version, aucune de vos données (elles sont gardées par Docker). " +
        "L'assistant ne le supprime pas lui-même.")
}

function Get-MessageMiseAJourJed([int]$Code) {
    $m = @{
        0 = @('ok', 'Mise à jour réussie', 'La nouvelle version est en service.')
        1 = @('attention', 'Mise à jour arrêtée avant de commencer', "Rien n'a été modifié : votre installation fonctionne comme avant. Le message affiché et le journal disent pourquoi.")
        2 = @('attention', 'Mise à jour annulée', "Vous n'avez pas confirmé : l'ancienne version est toujours en service.")
        3 = @('attention', 'Nouvelle version impossible à préparer', "Le plus souvent, Docker ne joint pas Internet (ou un proxy le bloque). L'ancienne version est toujours en service.")
        4 = @('attention', "Retour à l'ancienne version", "La nouvelle version n'a pas démarré correctement : l'assistant est revenu tout seul à l'ancienne. Aucune donnée n'a été effacée.")
        5 = @('erreur', 'Intervention nécessaire', "La nouvelle version n'a pas démarré et le retour à l'ancienne a échoué. Aucune donnée n'a été effacée. Suivez les instructions affichées, ou utilisez « Ça ne marche pas ».")
    }
    if ($m.ContainsKey($Code)) {
        $v = $m[$Code]
        return [pscustomobject]@{ Code = $Code; Niveau = $v[0]; Titre = $v[1]; Texte = $v[2] }
    }
    return [pscustomobject]@{ Code = $Code; Niveau = 'erreur'; Titre = "Résultat inattendu (code $Code)"; Texte = 'Gardez le journal et utilisez « Ça ne marche pas ».' }
}

function Get-MessageVerificationJed([int]$Code) {
    if ($Code -eq 0) { return [pscustomobject]@{ Code = 0; Niveau = 'ok'; Titre = 'Tout va bien'; Texte = 'La vérification ne signale aucune erreur.' } }
    return [pscustomobject]@{ Code = $Code; Niveau = 'erreur'; Titre = 'Problème détecté'; Texte = 'Au moins un contrôle est en erreur : lisez le rapport.' }
}

$script:ErreursDocker = @(
    # 2.0.3 (Linux) : compte hors du groupe docker. Ne se produit pas sous Windows.
    @('droits', '(?i)permission denied[^\n]*docker\.sock|docker\.sock[^\n]*permission denied',
      "Votre compte n'a pas le droit d'utiliser Docker.", "Tapez « sudo usermod -aG docker `$USER », puis déconnectez-vous et reconnectez-vous (ou redémarrez)."),
    @('docker-absent', "(?i)docker.{0,40}(not recognized|n'est pas reconnu|introuvable)|command not found",
      "Docker Desktop n'est pas installé.", "Installez-le (voir « Avant de commencer »), puis relancez l'assistant."),
    @('docker-arrete', '(?i)error during connect|dockerDesktopLinuxEngine|Cannot connect to the Docker daemon|daemon is not running|The system cannot find the file specified',
      "Docker Desktop n'est pas démarré.", "Lancez Docker Desktop, attendez que la baleine soit immobile, puis recommencez."),
    @('wsl', '(?i)WSL ?2? (installation is incomplete|is not installed)|wsl --update|Virtual Machine Platform',
      "WSL n'est pas installé ou pas à jour.", "Suivez la partie « WSL » de « Avant de commencer »."),
    @('port', '(?i)port is already allocated|address already in use|Only one usage of each socket address',
      "Le port choisi est déjà utilisé par un autre programme.", "Arrêtez l'autre programme, ou choisissez un autre port pour cette installation."),
    @('disque', '(?i)no space left on device|not enough space|espace insuffisant',
      "Le disque est plein.", "Libérez de la place (20 Go conseillés), puis recommencez."),
    @('internet', '(?i)context deadline exceeded|TLS handshake timeout|dial tcp|proxyconnect|i/o timeout|Temporary failure in name resolution|no such host|failed to resolve source metadata',
      "Docker ne joint pas Internet.", "Vérifiez la connexion. Derrière un proxy, réglez-le dans Docker Desktop (Settings → Resources → Proxies).")
)

# 2.0.3 : explication et solution sous Linux (Docker Engine), quand elles diffèrent de Windows.
$script:ErreursDockerLinux = @{
    'docker-absent' = @("Docker n'est pas installé.", "Installez Docker Engine (voir « Avant de commencer (Linux) »), puis relancez l'assistant.")
    'docker-arrete' = @("Docker ne répond pas.", "Tapez « sudo systemctl start docker », puis recommencez.")
    'internet' = @("Docker ne joint pas Internet.", "Vérifiez la connexion. Derrière un proxy, réglez-le pour le service Docker (/etc/docker/daemon.json) et indiquez-le à l'installation.")
}

function Convert-ErreurDockerJed([string]$Texte) {
    <# Explication en français de l'erreur Docker reconnue dans le texte, ou $null. #>
    if (-not $Texte) { return $null }
    foreach ($e in $script:ErreursDocker) {
        if ($Texte -match $e[1]) {
            $explication = $e[2]; $solution = $e[3]
            if ($script:SousLinux -and $script:ErreursDockerLinux.ContainsKey($e[0])) {
                $explication = $script:ErreursDockerLinux[$e[0]][0]; $solution = $script:ErreursDockerLinux[$e[0]][1]
            }
            return [pscustomobject]@{ Cle = $e[0]; Explication = $explication; Solution = $solution }
        }
    }
    return $null
}

# --- Opérations courantes ------------------------------------------------------------------------------

function Get-CommandeActionJed([string]$Action) {
    <# Arguments de docker pour une opération courante. Arrêter = « stop » (décision du 23/11) ; jamais -v. #>
    switch ($Action) {
        'Demarrer' { return ,@('compose', 'up', '-d') }
        'Arreter' { return ,@('compose', 'stop') }
        'Sauvegarder' { return ,@('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'backup', '--verify') }
    }
    throw "Action inconnue : $Action"
}

function Get-AdresseJed($Installation) {
    return "http://localhost:$($Installation.Port)/"
}

function Get-DerniereSauvegardeJed {
    param($Installation, [datetime]$Maintenant = (Get-Date))
    $d = $Installation.DossierSauvegardes
    if (-not $d -or -not (Test-Path -LiteralPath $d -PathType Container)) { return $null }
    $f = Get-ChildItem -LiteralPath $d -Filter '*.tar' -File -ErrorAction SilentlyContinue |
        Sort-Object -Property LastWriteTime -Descending | Select-Object -First 1
    if (-not $f) { return $null }
    $jours = [int][Math]::Floor(($Maintenant - $f.LastWriteTime).TotalDays)
    if ($jours -lt 0) { $jours = 0 }
    return [pscustomobject]@{ Fichier = $f.FullName; Date = $f.LastWriteTime; Jours = $jours; Texte = (Format-AncienneteJed $jours) }
}

function Format-AncienneteJed([int]$Jours) {
    if ($Jours -le 0) { return "aujourd'hui" }
    if ($Jours -eq 1) { return 'hier' }
    return "il y a $Jours jours"
}


# --- Place occupée (2.0.5, lot 1) -----------------------------------------------------------------------------
# Lecture seule : rien n'est modifié. Les tailles des volumes viennent de « docker system df --verbose » (tableau lu ligne à
# ligne : la sortie au format JSON de la vue détaillée n'existe pas dans toutes les versions de Docker), celles des
# images de « docker image ls ». Docker compte en unités décimales (1 Go = 1 000 000 000 octets) : J-ed aussi, pour
# que les nombres se comparent à ceux de Docker Desktop.

#: Volumes de docker-compose.yml, rangés comme l'assistant les présente.
$script:VolumesPlaceJed = [ordered]@{
    'Données (base, fichiers, sauvegardes internes)' = @('db-data', 'app-data')
    'Copies des sauvegardes gardées dans Docker' = @('sauvegardes-externes')
    'Traduction hors ligne (Argos)' = @('argos-packages', 'argos-depot')
    'IA locale (modèles)' = @('ollama-models')
    'Réseau local (certificats)' = @('caddy-data', 'caddy-config')
}

function ConvertFrom-TailleDockerJed([string]$Texte) {
    <# « 45.2MB », « 512kB », « 0B », « 1.5GiB » → octets ; -1 si illisible (« N/A »). #>
    $m = [regex]::Match("$Texte".Trim(), '^([0-9]+(?:\.[0-9]+)?)\s*([kKMGTP]?)(i?)B$')
    if (-not $m.Success) { return [int64]-1 }
    $base = 1000.0
    if ($m.Groups[3].Value) { $base = 1024.0 }
    $unite = $m.Groups[2].Value.ToUpperInvariant()
    $puissance = 0
    if ($unite) { $puissance = 'KMGTP'.IndexOf($unite) + 1 }
    $valeur = [double]::Parse($m.Groups[1].Value, [System.Globalization.CultureInfo]::InvariantCulture)
    return [int64][Math]::Round($valeur * [Math]::Pow($base, $puissance))
}

function Format-TailleJed([int64]$Octets) {
    <# 1 234 567 890 → « 1,2 Go » (unités décimales, comme Docker). #>
    if ($Octets -lt 0) { return 'inconnue' }
    $fr = [System.Globalization.CultureInfo]::GetCultureInfo('fr-FR')
    $unites = @('octets', 'ko', 'Mo', 'Go', 'To')
    $v = [double]$Octets
    $n = 0
    while ($v -ge 999.5 -and $n -lt ($unites.Count - 1)) { $v = $v / 1000; $n++ }   # 999 999 → « 1 Mo », jamais « 1000 ko »
    if ($n -eq 0) { return ('{0} octets' -f $Octets) }
    if ($v -ge 100) { return ([string]::Format($fr, '{0:0} {1}', $v, $unites[$n])) }
    return ([string]::Format($fr, '{0:0.#} {1}', $v, $unites[$n]))
}

function Read-DfDockerJed([string]$Texte) {
    <# Lit la sortie de « docker system df --verbose » : tailles des volumes (nom → octets) et du cache de construction. #>
    $res = [pscustomobject]@{ Volumes = @{}; Cache = [int64]-1 }
    $dansVolumes = $false
    foreach ($ligne in ("$Texte" -split "`r?`n")) {
        if ($ligne -match '^Local Volumes space usage') { $dansVolumes = $true; continue }
        if ($ligne -match '^Build cache usage:\s*(\S+)') { $res.Cache = ConvertFrom-TailleDockerJed $Matches[1]; $dansVolumes = $false; continue }
        if (-not $dansVolumes) { continue }
        if ($ligne -match '^VOLUME NAME' -or -not $ligne.Trim()) { continue }
        if ($ligne -match '^[A-Z][a-z]+ .*space usage') { $dansVolumes = $false; continue }
        $morceaux = @($ligne.Trim() -split '\s+')
        if ($morceaux.Count -ge 3) { $res.Volumes[$morceaux[0]] = ConvertFrom-TailleDockerJed $morceaux[$morceaux.Count - 1] }
    }
    return $res
}

function Get-TailleDossierJed([string]$Chemin) {
    <# Somme des tailles des fichiers d'un dossier (sous-dossiers compris) ; -1 s'il est introuvable. #>
    if (-not $Chemin -or -not (Test-Path -LiteralPath $Chemin -PathType Container)) { return [int64]-1 }
    $total = [int64]0
    foreach ($f in @(Get-ChildItem -LiteralPath $Chemin -Recurse -File -Force -ErrorAction SilentlyContinue)) { $total += $f.Length }
    return $total
}

function Get-TypeSauvegardeJed([string]$Nom) {
    <# 2.0.5 (D2a) : « auto » dans le nom → automatique ; nom d'une 2.0.5 ou plus récente sans « auto » → manuelle ;
       sinon (avant la 2.0.5) → sans indication. #>
    if ($Nom -match '^sauvegarde-\d{8}-\d{6}-[a-z]+-auto[-.]') { return 'auto' }
    $m = [regex]::Match($Nom, '^sauvegarde-\d{8}-\d{6}-[a-z]+-(\d+)\.(\d+)\.(\d+)')
    if ($m.Success) {
        $v = [version]('{0}.{1}.{2}' -f $m.Groups[1].Value, $m.Groups[2].Value, $m.Groups[3].Value)
        if ($v -ge [version]'2.0.5') { return 'manuelle' }
    }
    return 'inconnue'
}

function Get-SauvegardesParTypeJed([string]$Dossier) {
    <# Sauvegardes d'un dossier (sauvegarde-*.tar), comptées par type : automatiques, manuelles, sans indication. #>
    $res = [pscustomobject]@{
        Trouve = $false; Total = [int64]0
        Auto = [pscustomobject]@{ Nombre = 0; Taille = [int64]0 }
        Manuelle = [pscustomobject]@{ Nombre = 0; Taille = [int64]0 }
        Inconnue = [pscustomobject]@{ Nombre = 0; Taille = [int64]0 }
    }
    if (-not $Dossier -or -not (Test-Path -LiteralPath $Dossier -PathType Container)) { return $res }
    $res.Trouve = $true
    foreach ($f in @(Get-ChildItem -LiteralPath $Dossier -Filter 'sauvegarde-*.tar' -File -ErrorAction SilentlyContinue)) {
        $type = Get-TypeSauvegardeJed $f.Name
        $groupe = $res.Inconnue
        if ($type -eq 'auto') { $groupe = $res.Auto } elseif ($type -eq 'manuelle') { $groupe = $res.Manuelle }
        $groupe.Nombre++
        $groupe.Taille += $f.Length
        $res.Total += $f.Length
    }
    return $res
}

function Get-PlaceLibreJed([string]$Chemin) {
    <# Place libre et taille du disque qui contient ce dossier (octets) ; Libre = -1 si inconnue. #>
    $res = [pscustomobject]@{ Libre = [int64]-1; Total = [int64]-1; Disque = '' }
    if (-not $Chemin) { return $res }
    try {
        if ($script:SousLinux) {
            $lignes = @(& df -Pk -- $Chemin 2>$null)
            if ($LASTEXITCODE -eq 0 -and $lignes.Count -ge 2) {
                $m = @("$($lignes[$lignes.Count - 1])".Trim() -split '\s+')
                if ($m.Count -ge 6) {
                    $res.Total = [int64]$m[1] * 1024
                    $res.Libre = [int64]$m[3] * 1024
                    $res.Disque = $m[$m.Count - 1]
                }
            }
        } else {
            $racine = [System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($Chemin))
            $d = New-Object System.IO.DriveInfo($racine)
            $res.Libre = [int64]$d.AvailableFreeSpace
            $res.Total = [int64]$d.TotalSize
            $res.Disque = $racine
        }
    } catch { }
    return $res
}

function Get-PlaceOccupeeJed {
    <# Place occupée par chaque installation (dossier, anciens dossiers, volumes Docker, dossier des sauvegardes),
       puis par les images de J-ed et le cache de construction ; place libre du disque. Lecture seule. #>
    param($Installations, [scriptblock]$SurAttente)
    $res = [pscustomobject]@{ Ok = $true; Message = ''; Installations = @(); Images = $null; Cache = [int64]-1; Disque = $null }
    # « --verbose » et non « -v » : l'option courte est interdite dans l'assistant (c'est aussi celle de « down -v »).
    $df = Invoke-DockerJed '' @('system', 'df', '--verbose') -SurAttente $SurAttente
    $lu = $null
    if ($df.Code -eq 0) { $lu = Read-DfDockerJed $df.Texte }
    else { $res.Ok = $false; $res.Message = "Docker n'a pas répondu (« docker system df ») : tailles des volumes inconnues.`n$($df.Texte)" }
    if ($lu) { $res.Cache = $lu.Cache }
    $valides = @($Installations | Where-Object { $_ -and $_.Valide })
    $noms = @($valides | ForEach-Object { $_.Nom } | Select-Object -Unique)
    foreach ($nom in $noms) {
        $toutes = @($valides | Where-Object { $_.Nom -eq $nom })
        $enService = @($toutes | Where-Object { -not $_.Ancien } | Select-Object -First 1)
        if ($enService.Count -eq 0) { $enService = @($toutes[0]) }
        $i = $enService[0]
        $anciens = @($toutes | Where-Object { $_.Ancien })
        $tailleAnciens = [int64]0
        foreach ($a in $anciens) { $t = Get-TailleDossierJed $a.Dossier; if ($t -gt 0) { $tailleAnciens += $t } }
        $volumes = [ordered]@{}
        foreach ($libelle in $script:VolumesPlaceJed.Keys) {
            $taille = [int64]-1
            if ($lu) {
                $taille = [int64]0
                $present = $false
                foreach ($v in $script:VolumesPlaceJed[$libelle]) {
                    $cle = "$($nom)_$v"
                    if ($lu.Volumes.ContainsKey($cle)) {
                        $present = $true
                        if ($lu.Volumes[$cle] -gt 0) { $taille += $lu.Volumes[$cle] }
                    }
                }
                if (-not $present) { $taille = [int64]-2 }   # volume absent : service jamais activé
            }
            $volumes[$libelle] = $taille
        }
        $res.Installations += [pscustomobject]@{
            Nom = $nom; Version = $i.Version; Dossier = $i.Dossier; TailleDossier = (Get-TailleDossierJed $i.Dossier)
            Anciens = $anciens.Count; TailleAnciens = $tailleAnciens; Volumes = $volumes
            DossierSauvegardes = $i.DossierSauvegardes; Sauvegardes = (Get-SauvegardesParTypeJed $i.DossierSauvegardes)
        }
    }
    $img = Invoke-DockerJed '' @('image', 'ls', '--format', '{{.Repository}}|{{.Tag}}|{{.Size}}') -SurAttente $SurAttente
    if ($img.Code -eq 0) {
        $images = [pscustomobject]@{ Nombre = 0; Taille = [int64]0; AvantMaj = 0; TailleAvantMaj = [int64]0 }
        foreach ($ligne in ("$($img.Texte)" -split "`r?`n")) {
            $m = @($ligne.Trim() -split '\|')
            if ($m.Count -lt 3 -or $m[0] -notmatch '^japon-explorateur') { continue }
            $t = ConvertFrom-TailleDockerJed $m[2]
            if ($t -lt 0) { $t = 0 }
            $images.Nombre++
            $images.Taille += $t
            if ($m[1] -match 'avant-maj') { $images.AvantMaj++; $images.TailleAvantMaj += $t }
        }
        $res.Images = $images
    }
    $lieu = ''
    if ($valides.Count) { $lieu = $valides[0].Dossier }
    $res.Disque = Get-PlaceLibreJed $lieu
    return $res
}

function Format-PlaceOccupeeJed($Place) {
    <# Texte de « Place occupée », le même dans la fenêtre Windows et dans le menu Linux. #>
    $l = New-Object System.Collections.Generic.List[string]
    if ($Place.Installations.Count -eq 0) { $l.Add('Aucune installation de J-ed dans la liste.') }
    foreach ($i in $Place.Installations) {
        $titre = "Installation « $($i.Nom) »"
        if ($i.Version) { $titre += " (J-ed $($i.Version))" }
        $l.Add($titre)
        $l.Add("  Dossier en service : $(Format-TailleJed $i.TailleDossier) ($($i.Dossier))")
        if ($i.Anciens -gt 0) {
            $l.Add("  Anciens dossiers gardés après une mise à jour : $($i.Anciens), $(Format-TailleJed $i.TailleAnciens)")
        }
        foreach ($libelle in $i.Volumes.Keys) {
            $t = $i.Volumes[$libelle]
            if ($t -eq -2) { continue }
            $l.Add("  ${libelle} : $(Format-TailleJed $t) (dans Docker)")
        }
        if (-not $i.DossierSauvegardes) {
            $l.Add("  Dossier des sauvegardes : non réglé (les sauvegardes restent dans Docker)")
        } elseif (-not $i.Sauvegardes.Trouve) {
            $l.Add("  Dossier des sauvegardes introuvable : $($i.DossierSauvegardes)")
        } else {
            $s = $i.Sauvegardes
            $l.Add("  Dossier des sauvegardes : $(Format-TailleJed $s.Total) ($($i.DossierSauvegardes))")
            $l.Add("    automatiques : $($s.Auto.Nombre), $(Format-TailleJed $s.Auto.Taille)")
            $l.Add("    manuelles : $($s.Manuelle.Nombre), $(Format-TailleJed $s.Manuelle.Taille)")
            if ($s.Inconnue.Nombre -gt 0) {
                $l.Add("    sans indication (faites avant la 2.0.5) : $($s.Inconnue.Nombre), $(Format-TailleJed $s.Inconnue.Taille)")
            }
            $l.Add('    Rien n''y est jamais effacé : J-ed y copie chaque sauvegarde ; vous pouvez y faire le tri vous-même.')
        }
        $l.Add('')
    }
    $l.Add('Pour tout l''ordinateur')
    if ($Place.Images) {
        $texte = "  Images de J-ed : $($Place.Images.Nombre), $(Format-TailleJed $Place.Images.Taille)"
        if ($Place.Images.AvantMaj -gt 0) { $texte += ", dont $($Place.Images.AvantMaj) gardée(s) avant une mise à jour ($(Format-TailleJed $Place.Images.TailleAvantMaj))" }
        $l.Add($texte)
        $l.Add('    (Docker compte à part des parties communes à plusieurs images : le total réel peut être plus petit.)')
    }
    if ($Place.Cache -ge 0) { $l.Add("  Cache de construction de Docker : $(Format-TailleJed $Place.Cache)") }
    if ($Place.Disque -and $Place.Disque.Libre -ge 0) {
        $l.Add("  Place libre sur le disque ($($Place.Disque.Disque)) : $(Format-TailleJed $Place.Disque.Libre) sur $(Format-TailleJed $Place.Disque.Total)")
    }
    if (-not $Place.Ok) { $l.Add(''); $l.Add($Place.Message) }
    return @($l)
}


# --- Faire du ménage (2.0.5, lot 2) ---------------------------------------------------------------------------
# Décisions D3 (Corbeille) et D4 (cache décoché) ; plan du lot 2 accepté le 09/12. Le dossier en service d'une
# installation est celui que DOCKER désigne (étiquette « working_dir » de ses conteneurs), jamais une supposition
# d'après les numéros de version : une mise à jour ratée laisse justement un dossier plus récent qui ne sert pas.
# Jamais : les sauvegardes, les volumes (données), le dossier en service. Rien n'est fait sans confirmation.

function Get-DossiersConteneursJed([string]$Nom, [scriptblock]$SurAttente) {
    <# Dossiers d'où viennent les conteneurs (même arrêtés) du projet $Nom, d'après Docker. Ok = $false si Docker ne
       répond pas. #>
    $res = [pscustomobject]@{ Ok = $false; Dossiers = @(); Conteneurs = 0 }
    $r = Invoke-DockerJed '' @('ps', '-a', '--filter', "label=com.docker.compose.project=$Nom", '--format', '{{.Labels}}') -SurAttente $SurAttente
    if ($r.Code -ne 0) { return $res }
    $res.Ok = $true
    $vus = @{}
    $dossiers = New-Object System.Collections.Generic.List[string]
    foreach ($ligne in ("$($r.Texte)" -split "`r?`n")) {
        if (-not $ligne.Trim()) { continue }
        $res.Conteneurs++
        $m = [regex]::Match($ligne, '(?:^|,)com\.docker\.compose\.project\.working_dir=([^,]*)')
        if (-not $m.Success) { continue }
        $cle = Get-CleCheminJed $m.Groups[1].Value
        if (-not $vus.ContainsKey($cle)) { $vus[$cle] = $true; $dossiers.Add($m.Groups[1].Value) }
    }
    $res.Dossiers = @($dossiers)
    return $res
}

function Get-VolumesProjetJed([string]$Nom, [scriptblock]$SurAttente) {
    <# Volumes Docker du projet $Nom ; $null si Docker ne répond pas. #>
    $r = Invoke-DockerJed '' @('volume', 'ls', '-q', '--filter', "label=com.docker.compose.project=$Nom") -SurAttente $SurAttente
    if ($r.Code -ne 0) { return $null }
    # « , » : un tableau vide reste un tableau (sinon la fonction rendrait $null, pris pour « Docker muet »).
    return ,@("$($r.Texte)" -split "`r?`n" | Where-Object { $_.Trim() })
}

function Test-CorbeilleJed([string]$Chemin) {
    <# Ce dossier peut-il aller à la Corbeille (et non être effacé pour de bon) ? Renvoie '' si oui, sinon la raison. #>
    if ($script:SousLinux) {
        if (-not (Get-Command gio -ErrorAction SilentlyContinue)) {
            return "la commande « gio » (Corbeille d'Ubuntu) est introuvable : sudo apt install libglib2.0-bin"
        }
        return ''
    }
    try {
        $racine = [System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($Chemin))
        $d = New-Object System.IO.DriveInfo($racine)
        if ("$($d.DriveType)" -ne 'Fixed') { return "le disque $racine n'a pas de Corbeille (clé USB ou disque réseau) : le dossier serait effacé pour de bon" }
    } catch { return "disque du dossier illisible ($($_.Exception.Message))" }
    return ''
}

function Send-CorbeilleJed([string]$Chemin) {
    <# Envoie un dossier à la Corbeille (Windows : Microsoft.VisualBasic ; Ubuntu : gio trash). Jamais d'effacement
       définitif : si la Corbeille est impossible, rien n'est fait. Renvoie Ok et Message. #>
    $res = [pscustomobject]@{ Ok = $false; Message = '' }
    $raison = Test-CorbeilleJed $Chemin
    if ($raison) { $res.Message = $raison; return $res }
    if (-not (Test-Path -LiteralPath $Chemin -PathType Container)) { $res.Message = 'dossier introuvable'; return $res }
    try {
        if ($script:SousLinux) {
            $sortie = & gio trash -- $Chemin 2>&1
            if ($LASTEXITCODE -ne 0) { $res.Message = "gio trash : $(@($sortie) -join ' ')"; return $res }
        } else {
            Add-Type -AssemblyName Microsoft.VisualBasic
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($Chemin, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
                [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
        }
    } catch { $res.Message = $_.Exception.Message; return $res }
    if (Test-Path -LiteralPath $Chemin) { $res.Message = 'le dossier est toujours là'; return $res }
    $res.Ok = $true
    return $res
}

function Test-DossierSansSauvegardeJed([string]$Chemin, $Installations) {
    <# Un dossier proposé au ménage ne doit contenir aucune sauvegarde ni le dossier des sauvegardes d'une
       installation. Renvoie '' s'il n'en contient pas, sinon la raison. #>
    $cle = Get-CleCheminJed $Chemin
    foreach ($i in @($Installations)) {
        if (-not $i -or -not $i.DossierSauvegardes) { continue }
        $s = Get-CleCheminJed $i.DossierSauvegardes
        if ($s -eq $cle -or $s.StartsWith($cle + [System.IO.Path]::DirectorySeparatorChar)) {
            return "il contient le dossier des sauvegardes de « $($i.Nom) »"
        }
    }
    $tar = @(Get-ChildItem -LiteralPath $Chemin -Recurse -File -Filter 'sauvegarde-*.tar' -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($tar.Count) { return "il contient une sauvegarde ($($tar[0].Name))" }
    return ''
}

function Find-MenageJed {
    <# Cherche ce que le ménage peut enlever. Renvoie Ok, Message, Candidats (Type : dossier, image, cache ; Libelle,
       Cible, Taille, Coche, Nom, Avertissement) et Avis (ce qui n'est pas proposé, et pourquoi). Ne modifie rien.
       $SurAttente : appelé pendant les attentes de Docker (la fenêtre Windows reste vivante). #>
    param($Installations, [scriptblock]$SurAttente)
    $res = [pscustomobject]@{ Ok = $true; Message = ''; Candidats = @(); Avis = @() }
    $candidats = New-Object System.Collections.Generic.List[object]
    $avis = New-Object System.Collections.Generic.List[string]
    $valides = @($Installations | Where-Object { $_ -and $_.Valide })
    $services = New-Object System.Collections.Generic.List[object]   # 2.0.5 (lot 3) : pour les modèles d'IA locale
    foreach ($nom in @($valides | ForEach-Object { $_.Nom } | Select-Object -Unique)) {
        $groupe = @($valides | Where-Object { $_.Nom -eq $nom })
        $protegee = @($groupe | Where-Object { $_.Protegee }).Count -gt 0
        $c = Get-DossiersConteneursJed $nom -SurAttente $SurAttente
        if (-not $c.Ok) {
            $res.Ok = $false
            $res.Message = "Docker ne répond pas : impossible de savoir quel dossier est en service. Rien n'est proposé. Si l'ordinateur vient de démarrer, Docker peut mettre plusieurs minutes à être prêt : recommencez un peu plus tard."
            $res.Candidats = @()
            $res.Avis = @()
            return $res
        }
        $aProposer = @()
        $type = 'non utilisé'
        if ($c.Dossiers.Count -gt 1) {
            $avis.Add("« $nom » : ses conteneurs viennent de plusieurs dossiers ($($c.Dossiers -join ' ; ')). Rien n'est proposé pour elle : démarrez-la depuis son dossier en service.")
            continue
        } elseif ($c.Dossiers.Count -eq 1) {
            $cleService = Get-CleCheminJed $c.Dossiers[0]
            $services.Add([pscustomobject]@{ Nom = $nom; Dossier = $c.Dossiers[0]; Protegee = $protegee })
            # Essais Docker du 09/12 : une installation faite ou mise à jour par les scripts n'est pas toujours dans la
            # liste de l'assistant. Une mise à jour range la nouvelle version à côté de l'ancienne : les dossiers
            # voisins du dossier en service qui portent le même nom d'installation sont donc ajoutés au groupe.
            $connus = @{}
            foreach ($g in $groupe) { $connus[(Get-CleCheminJed $g.Dossier)] = $true }
            $parentService = Split-Path -Parent $c.Dossiers[0]
            if ($parentService -and (Test-Path -LiteralPath $parentService -PathType Container)) {
                foreach ($voisin in @(Get-ChildItem -LiteralPath $parentService -Directory -ErrorAction SilentlyContinue)) {
                    if ($connus.ContainsKey((Get-CleCheminJed $voisin.FullName))) { continue }
                    if (-not (Test-Path -LiteralPath (Join-CheminJed $voisin.FullName 'docker-compose.yml'))) { continue }
                    $iv = Get-InstallationJed $voisin.FullName
                    if ($iv.Valide -and $iv.Nom -eq $nom) { $groupe += $iv; $connus[(Get-CleCheminJed $iv.Dossier)] = $true }
                }
            }
            $aProposer = @($groupe | Where-Object { (Get-CleCheminJed $_.Dossier) -ne $cleService })
        } else {
            $vol = Get-VolumesProjetJed $nom -SurAttente $SurAttente
            if ($null -eq $vol) { $res.Ok = $false; $res.Message = "Docker ne répond pas (volumes). Rien n'est proposé."; $res.Candidats = @(); $res.Avis = @(); return $res }
            if ($vol.Count -gt 0) {
                $avis.Add("« $nom » : aucun conteneur, mais des données dans Docker. Rien n'est proposé : démarrez-la une fois, depuis son dossier en service, pour que Docker le désigne.")
                continue
            }
            $aProposer = $groupe
            $type = 'jamais démarrée'
        }
        foreach ($i in $aProposer) {
            $raison = Test-DossierSansSauvegardeJed $i.Dossier $valides
            if (-not $raison) { $raison = Test-CorbeilleJed $i.Dossier }
            if ($raison) { $avis.Add("$($i.Dossier) : pas proposé, $raison."); continue }
            $libelle = "Dossier de « $nom » (J-ed $($i.Version)), non utilisé : $($i.Dossier)"
            if ($type -eq 'jamais démarrée') { $libelle = "Dossier de « $nom » (J-ed $($i.Version)), installation jamais démarrée (aucune donnée dans Docker) : $($i.Dossier)" }
            $avert = ''
            if ($protegee) { $avert = "Installation protégée (données réelles) : cochez seulement si vous êtes sûr. Le dossier part à la Corbeille, les données dans Docker ne sont pas touchées." }
            $candidats.Add([pscustomobject]@{ Type = 'dossier'; Libelle = $libelle; Cible = $i.Dossier; Taille = (Get-TailleDossierJed $i.Dossier)
                Coche = (-not $protegee); Nom = $nom; Avertissement = $avert })
        }
    }
    # Images de J-ed qu'aucun conteneur n'utilise (Docker refuse de toute façon d'enlever une image utilisée).
    $utilisees = @{}
    $versions = @{}
    foreach ($i in $valides) { if ($i.Version) { $versions["$($i.Version)"] = $true } }
    $ps = Invoke-DockerJed '' @('ps', '-a', '--format', '{{.Image}}') -SurAttente $SurAttente
    $img = Invoke-DockerJed '' @('image', 'ls', '--format', '{{.Repository}}|{{.Tag}}|{{.Size}}') -SurAttente $SurAttente
    if ($ps.Code -eq 0 -and $img.Code -eq 0) {
        foreach ($l in ("$($ps.Texte)" -split "`r?`n")) { if ($l.Trim()) { $utilisees[$l.Trim()] = $true } }
        foreach ($ligne in ("$($img.Texte)" -split "`r?`n")) {
            $m = @($ligne.Trim() -split '\|')
            if ($m.Count -lt 3 -or $m[0] -notmatch '^japon-explorateur' -or $m[1] -eq '<none>') { continue }
            $image = "$($m[0]):$($m[1])"
            if ($utilisees.ContainsKey($image)) { continue }
            $quoi = "image de J-ed $($m[1]) qu'aucun conteneur n'utilise"
            $coche = $true
            $avert = ''
            if ($m[1] -match 'avant-maj') { $quoi = "image gardée avant une mise à jour ($($m[1]))" }
            elseif ($versions.ContainsKey($m[1])) {
                # Une installation arrêtée (sans conteneur) de cette version en aurait besoin pour redémarrer sans
                # reconstruire : proposée, mais décochée.
                $coche = $false
                $avert = "Une installation de la liste est en version $($m[1]) : sans cette image, elle devra la reconstruire à son prochain démarrage (plus long, sans perte de données)."
            }
            $tailleImage = ConvertFrom-TailleDockerJed $m[2]
            if ($tailleImage -lt 0) { $tailleImage = [int64]0 }
            $candidats.Add([pscustomobject]@{ Type = 'image'; Libelle = "Image $($image) : $quoi"; Cible = $image
                Taille = $tailleImage; Coche = $coche; Nom = ''; Avertissement = $avert })
        }
    } else {
        $avis.Add("Images : Docker n'a pas répondu, aucune image proposée.")
    }
    $df = Invoke-DockerJed '' @('system', 'df', '--verbose') -SurAttente $SurAttente
    if ($df.Code -eq 0) {
        # 2.0.5 (lot 3, D6 ; demande de l'utilisateur du 09/12 : « sur une ligne non cochée ») : les modèles d'une
        # installation qui n'utilise plus l'IA locale. Seule ligne du ménage qui efface des données de Docker : jamais
        # cochée d'office, et pour de bon (pas de Corbeille pour un volume) ; ils se téléchargent de nouveau.
        $volumesLus = (Read-DfDockerJed $df.Texte).Volumes
        foreach ($sv in $services) {
            $volumeModeles = Get-NomVolumeModelesJed $sv.Nom
            if (-not $volumesLus.ContainsKey($volumeModeles) -or (Test-IaLocaleJed $sv.Dossier)) { continue }
            $avertModeles = 'Effacés pour de bon (un volume de Docker ne va pas à la Corbeille) : pour remettre l''IA locale, il faudra les télécharger de nouveau.'
            if ($sv.Protegee) { $avertModeles = "Installation protégée. $avertModeles" }
            $candidats.Add([pscustomobject]@{ Type = 'modeles'; Libelle = "Modèles d'IA locale de « $($sv.Nom) », qui ne l'utilise plus : volume $volumeModeles"
                Cible = $volumeModeles; Taille = $volumesLus[$volumeModeles]; Coche = $false; Nom = $sv.Nom; Avertissement = $avertModeles; Dossier = $sv.Dossier })
        }
        $cache = (Read-DfDockerJed $df.Texte).Cache
        if ($cache -gt 0) {
            $candidats.Add([pscustomobject]@{ Type = 'cache'; Libelle = 'Cache de construction de Docker (commun à tout l''ordinateur ; la prochaine mise à jour sera plus longue)'
                Cible = 'cache'; Taille = $cache; Coche = $false; Nom = ''; Avertissement = '' })
        }
    }
    $res.Candidats = $candidats.ToArray()
    $res.Avis = $avis.ToArray()
    return $res
}

function Get-DossierJournalMenageJed($Installations) {
    <# Journal du ménage : dans le dossier qui contient les installations (par exemple D:\JaponEssai ou ~/J-ed), à côté
       d'elles ; '' si aucune installation valide. #>
    foreach ($i in @($Installations)) {
        if ($i -and $i.Valide -and -not $i.Ancien -and $i.Dossier) {
            $parent = Split-Path -Parent $i.Dossier
            if ($parent -and (Test-Path -LiteralPath $parent -PathType Container)) { return $parent }
        }
    }
    return ''
}

function Invoke-MenageJed {
    <# Fait le ménage des candidats cochés (Find-MenageJed) : dossiers à la Corbeille, images enlevées sans forcer,
       cache vidé. Avant chaque dossier, Docker est interrogé de nouveau : un dossier devenu « en service » n'est pas
       touché. Journal « menage-<date>.log » dans $DossierJournal. Renvoie Ok, Faits, Echecs, Gagne, Journal. #>
    param($Candidats, [string]$DossierJournal, [scriptblock]$SurLigne, [scriptblock]$SurAttente, [string]$FichierListe = (Get-FichierListeJed))
    $res = [pscustomobject]@{ Ok = $true; Faits = 0; Echecs = 0; Gagne = [int64]0; Journal = ''; Lignes = @() }
    $menageJournal = New-JournalOperationJed $DossierJournal 'menage' 'Faire du ménage'
    $res.Journal = $menageJournal
    $menageEncodage = New-Object System.Text.UTF8Encoding($true)
    $lignes = New-Object System.Collections.Generic.List[string]
    $noter = {
        param([string]$Texte)
        $lignes.Add($Texte)
        if ($menageJournal) { try { [System.IO.File]::AppendAllText($menageJournal, "$Texte`r`n", $menageEncodage) } catch { } }
        if ($SurLigne) { & $SurLigne $Texte }
    }
    foreach ($c in @($Candidats | Where-Object { $_.Coche })) {
        $ok = $false
        $detail = ''
        if ($c.Type -eq 'dossier') {
            $verif = Get-DossiersConteneursJed $c.Nom -SurAttente $SurAttente
            $enService = @($verif.Dossiers | Where-Object { (Get-CleCheminJed $_) -eq (Get-CleCheminJed $c.Cible) })
            if (-not $verif.Ok) { $detail = 'Docker ne répond pas : dossier gardé' }
            elseif ($enService.Count) { $detail = 'un conteneur vient de ce dossier : gardé' }
            else {
                $r = Send-CorbeilleJed $c.Cible
                $ok = $r.Ok
                $detail = $r.Message
                if ($ok) { Remove-InstallationListeJed $FichierListe $c.Cible }
            }
        } elseif ($c.Type -eq 'image') {
            $r = Invoke-DockerJed '' @('image', 'rm', $c.Cible) -SurAttente $SurAttente
            $ok = ($r.Code -eq 0)
            if (-not $ok) { $detail = "$($r.Texte)".Trim() }
        } elseif ($c.Type -eq 'modeles') {
            $r = Remove-ModelesIaJed $c.Nom $c.Dossier -SurAttente $SurAttente
            $ok = $r.Ok
            $detail = $r.Message
        } elseif ($c.Type -eq 'cache') {
            $r = Invoke-DockerJed '' @('builder', 'prune', '--force') -SurAttente $SurAttente
            $ok = ($r.Code -eq 0)
            if (-not $ok) { $detail = "$($r.Texte)".Trim() }
        }
        if ($ok) {
            $res.Faits++
            if ($c.Taille -gt 0) { $res.Gagne += $c.Taille }
            $quoi = 'enlevé'
            if ($c.Type -eq 'dossier') { $quoi = 'envoyé à la Corbeille' }
            if ($c.Type -eq 'modeles') { $quoi = 'effacés' }
            & $noter "OK : $($c.Libelle) — $quoi ($(Format-TailleJed $c.Taille))"
        } else {
            $res.Echecs++
            $res.Ok = $false
            & $noter "PAS FAIT : $($c.Libelle) — $detail"
        }
    }
    $donnees = 'Sauvegardes et données dans Docker : non touchées.'
    if (@($Candidats | Where-Object { $_.Coche -and $_.Type -eq 'modeles' }).Count) { $donnees = 'Sauvegardes et données de J-ed dans Docker : non touchées (seuls les modèles d''IA locale cochés ont été effacés).' }
    & $noter "Place gagnée : environ $(Format-TailleJed $res.Gagne). $donnees"
    $res.Lignes = @($lignes)
    return $res
}

function Invoke-SauvegardeJed {
    <# Sauvegarde vérifiée de l'installation, copiée dans son dossier des sauvegardes s'il est réglé, avec
       contrôle de l'empreinte de la copie (comme mettre-a-jour.ps1). #>
    param($Installation, [scriptblock]$SurAttente, [scriptblock]$SurLigne)
    $res = [pscustomobject]@{ Ok = $false; Fichier = ''; Copie = ''; Message = '' }
    $r = Invoke-DockerJed $Installation.Dossier (Get-CommandeActionJed 'Sauvegarder') -SurAttente $SurAttente -SurLigne $SurLigne
    if ($r.Code -ne 0 -or $r.Texte -notmatch 'Termin.{1,3}e : (\S+\.tar)' -or $r.Texte -notmatch 'Int.{1,3}grit.{1,3} v.{1,3}rifi') {
        $res.Message = "La sauvegarde a échoué.`n$($r.Texte)"
        return $res
    }
    $chemin = ([regex]::Match($r.Texte, 'Termin.{1,3}e : (\S+\.tar)')).Groups[1].Value
    $res.Fichier = $chemin
    $d = $Installation.DossierSauvegardes
    if (-not $d) {
        $res.Ok = $true
        $res.Message = "Sauvegarde faite et vérifiée, gardée dans Docker ($chemin). Pour en avoir une copie sur l'ordinateur, réglez un dossier des sauvegardes."
        return $res
    }
    New-Item -ItemType Directory -Force -Path $d | Out-Null
    $copie = Join-CheminJed $d (Split-Path -Leaf $chemin)
    if (-not (Test-Path -LiteralPath $copie)) {
        # J-ed copie déjà lui-même chaque sauvegarde dans ce dossier (« Copie externe ») : copie seulement si absente.
        $cp = Invoke-DockerJed $Installation.Dossier @('compose', 'cp', "web:$chemin", $copie) -SurAttente $SurAttente
        if ($cp.Code -ne 0 -or -not (Test-Path -LiteralPath $copie)) {
            $res.Message = "Sauvegarde faite, mais sa copie sur l'ordinateur a échoué.`n$($cp.Texte)"
            return $res
        }
    }
    $sha = Invoke-DockerJed $Installation.Dossier @('compose', 'exec', '-T', 'web', 'sha256sum', $chemin) -SurAttente $SurAttente
    $local = (Get-FileHash -LiteralPath $copie -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($sha.Code -ne 0 -or (($sha.Texte -split '\s+')[0]).ToLowerInvariant() -ne $local) {
        $res.Message = "La copie de la sauvegarde ($copie) ne correspond pas à l'original."
        return $res
    }
    $res.Ok = $true
    $res.Copie = $copie
    $res.Message = "Vérifiée, et copiée sur l'ordinateur : $copie"
    return $res
}

function Get-ScriptVerificationJed {
    <# verifier-j-ed.ps1 de l'installation (celui de sa version), sinon celui du dossier de l'assistant. #>
    param($Installation, [string]$DossierAssistant)
    $propre = Join-CheminJed $Installation.Dossier 'verifier-j-ed.ps1'
    if (Test-Path -LiteralPath $propre) { return $propre }
    return Join-CheminJed $DossierAssistant 'verifier-j-ed.ps1'
}

function Get-RapportVerificationJed([string[]]$Lignes) {
    <# Chemin du rapport écrit par verifier-j-ed.ps1 (ligne « Rapport enregistré : … » du contrat). #>
    foreach ($l in $Lignes) { if ($l -match '^Rapport enregistr.{1,3} : (.+)$') { return $Matches[1].Trim() } }
    return $null
}

# --- Raccourcis ------------------------------------------------------------------------------------------

function Get-NomRaccourciJed($Installation) {
    $nom = "J-ed - $($Installation.Nom)"
    return ($nom -replace '[\\/:*?"<>|]', '-')
}

function Send-AvisRaccourcisJed($Fichiers) {
    <# 2.0.2-rc6 (N8) : prévient l'Explorateur de Windows de l'ajout des raccourcis, pour qu'ils apparaissent tout
       de suite sur le Bureau (sinon, il fallait appuyer sur F5). Sans effet hors de Windows. #>
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { return }
    try {
        Add-Type -Namespace JedAssistant -Name Explorateur -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern void SHChangeNotify(int eventId, uint flags, string item1, IntPtr item2);' -ErrorAction Stop
        foreach ($f in $Fichiers) {
            [JedAssistant.Explorateur]::SHChangeNotify(0x00000002, 0x0005, $f, [IntPtr]::Zero)              # SHCNE_CREATE, SHCNF_PATHW
            [JedAssistant.Explorateur]::SHChangeNotify(0x00001000, 0x0005, (Split-Path -Parent $f), [IntPtr]::Zero)  # SHCNE_UPDATEDIR
        }
    } catch { }
}

function New-RaccourcisJed {
    <# Raccourci « J-ed - <nom> » (ouvre J-ed dans le navigateur) et « Assistant J-ed » (ouvre l'assistant), sur
       le Bureau et dans le menu Démarrer. Remplace seulement des raccourcis de ces mêmes noms. Renvoie les
       fichiers écrits. #>
    param($Installation, [string]$DossierAssistant, [string[]]$Dossiers)
    if (-not $Dossiers) {
        $Dossiers = @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))
    }
    $ecrits = New-Object System.Collections.Generic.List[string]
    foreach ($d in $Dossiers) {
        if (-not $d) { continue }
        New-Item -ItemType Directory -Force -Path $d | Out-Null
        $url = Join-CheminJed $d ((Get-NomRaccourciJed $Installation) + '.url')
        $texte = "[InternetShortcut]`r`nURL=$(Get-AdresseJed $Installation)`r`n"
        [System.IO.File]::WriteAllText($url, $texte, [System.Text.Encoding]::ASCII)
        $ecrits.Add($url)
        $cmd = Join-CheminJed $DossierAssistant 'J-ed.cmd'
        if ((Test-Path -LiteralPath $cmd) -and ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)) {
            $lnk = Join-CheminJed $d 'Assistant J-ed.lnk'
            $shell = New-Object -ComObject WScript.Shell
            $r = $shell.CreateShortcut($lnk)
            $r.TargetPath = $cmd
            $r.WorkingDirectory = $DossierAssistant
            $r.WindowStyle = 7
            $r.Description = 'Assistant J-ed : installer, mettre à jour, vérifier et sauvegarder J-ed'
            # 2.0.2-rc6 (N11) : icône de J-ed (le fichier .cmd n'en a pas de propre).
            $icone = Join-CheminJed $DossierAssistant (Join-CheminJed 'assistant' 'j-ed.ico')
            if (Test-Path -LiteralPath $icone) { $r.IconLocation = "$icone,0" }
            $r.Save()
            $ecrits.Add($lnk)
        }
    }
    Send-AvisRaccourcisJed $ecrits
    return ,$ecrits.ToArray()
}

function ConvertTo-ArgumentDesktopJed([string]$Texte) {
    <# 2.0.3 : un argument de la ligne Exec d'un fichier .desktop, entre guillemets (spécification freedesktop :
       \ " ` $ précédés d'une barre oblique inverse ; % doublé). #>
    $t = $Texte.Replace('\', '\\').Replace('"', '\"').Replace('`', '\`').Replace('$', '\$').Replace('%', '%%')
    return '"' + $t + '"'
}

function New-RaccourcisLinuxJed {
    <# 2.0.3 (lot 3) : raccourcis du menu Applications d'Ubuntu (fichiers .desktop dans ~/.local/share/applications,
       ou $XDG_DATA_HOME/applications) : « J-ed - <nom> » (ouvre J-ed dans le navigateur par xdg-open) et
       « Assistant J-ed » (ouvre le menu j-ed.sh dans un terminal). Remplace seulement des fichiers de ces mêmes
       noms. Renvoie les fichiers écrits.
       2.0.3 (recette du 30/11, R5) : les deux mêmes raccourcis sont aussi posés sur le Bureau d'Ubuntu (rendus
       exécutables et marqués « de confiance », pour que l'icône s'ouvre d'un double-clic). Avec -BureauSiPresent
       (mise à jour), seulement ceux qui y sont déjà : un raccourci que la personne a retiré du Bureau ne revient
       pas. -Bureau '' : rien sur le Bureau. #>
    param($Installation, [string]$DossierAssistant, [string]$Dossier, [string]$Bureau, [switch]$BureauSiPresent)
    if (-not $Dossier) { $Dossier = Get-DossierApplicationsJed }
    if (-not $PSBoundParameters.ContainsKey('Bureau')) { $Bureau = Get-DossierBureauLinuxJed }
    New-Item -ItemType Directory -Force -Path $Dossier | Out-Null
    # 2.0.3 (recette du 30/11, R4) : icône sur fond clair arrondi (lisible sur un Bureau sombre) ; sinon le logo.
    $icone = Join-CheminJed $DossierAssistant (Join-CheminJed 'assistant' 'j-ed-icone.svg')
    if (-not (Test-Path -LiteralPath $icone)) {
        $icone = Join-CheminJed $DossierAssistant (Join-CheminJed 'static' (Join-CheminJed 'img' 'logo-j-ed.svg'))
    }
    $ligneIcone = ''
    if (Test-Path -LiteralPath $icone) { $ligneIcone = "Icon=$icone`n" }
    $ecrits = New-Object System.Collections.Generic.List[string]
    $id = ("$($Installation.Nom)" -replace '[^A-Za-z0-9-]', '-')
    $web = Join-CheminJed $Dossier "j-ed-$id.desktop"
    $texte = "[Desktop Entry]`nType=Application`nVersion=1.0`nName=$(Get-NomRaccourciJed $Installation)`n" +
        "Comment=Ouvrir J-ed ($($Installation.Nom)) dans le navigateur`n" +
        "Exec=xdg-open $(ConvertTo-ArgumentDesktopJed (Get-AdresseJed $Installation))`n$ligneIcone" +
        "Terminal=false`nCategories=Education;Office;`n"
    [System.IO.File]::WriteAllText($web, $texte, $script:Utf8SansBom)
    $ecrits.Add($web)
    $lanceur = Join-CheminJed $DossierAssistant 'j-ed.sh'
    if (Test-Path -LiteralPath $lanceur) {
        $assistant = Join-CheminJed $Dossier 'j-ed-assistant.desktop'
        # 2.0.3 (recette du 01/12, R20, choix A) : icône de l'assistant distincte (pastille « outil »), pour la
        # reconnaître sans lire son nom ; sinon la même que J-ed.
        $ligneIconeAssistant = $ligneIcone
        $iconeAssistant = Join-CheminJed $DossierAssistant (Join-CheminJed 'assistant' 'j-ed-assistant-icone.svg')
        if (Test-Path -LiteralPath $iconeAssistant) { $ligneIconeAssistant = "Icon=$iconeAssistant`n" }
        $texte = "[Desktop Entry]`nType=Application`nVersion=1.0`nName=Assistant J-ed`n" +
            "Comment=Installer, mettre à jour, vérifier et sauvegarder J-ed`n" +
            "Exec=bash $(ConvertTo-ArgumentDesktopJed $lanceur)`nPath=$DossierAssistant`n$ligneIconeAssistant" +
            "Terminal=true`nCategories=Utility;`n"
        [System.IO.File]::WriteAllText($assistant, $texte, $script:Utf8SansBom)
        $ecrits.Add($assistant)
    }
    if ($Bureau -and (Test-Path -LiteralPath $Bureau -PathType Container)) {
        foreach ($f in @($ecrits.ToArray())) {
            $copie = Join-CheminJed $Bureau ([System.IO.Path]::GetFileName($f))
            if ($BureauSiPresent -and -not (Test-Path -LiteralPath $copie)) { continue }
            [System.IO.File]::WriteAllText($copie, [System.IO.File]::ReadAllText($f), $script:Utf8SansBom)
            Set-RaccourciBureauExecutableJed $copie
            $ecrits.Add($copie)
        }
    }
    return ,$ecrits.ToArray()
}

function Set-RaccourciBureauExecutableJed([string]$Fichier) {
    <# 2.0.3 (R5) : sur le Bureau d'Ubuntu, un fichier .desktop ne s'ouvre d'un double-clic que s'il est exécutable
       et marqué « de confiance » (gio). Si gio n'y arrive pas (pas de session graphique), la personne peut le faire
       elle-même : clic droit sur l'icône, « Autoriser l'exécution ». Aucune erreur n'est levée pour cela. #>
    $ErrorActionPreference = 'Continue'
    if (Get-Command chmod -ErrorAction SilentlyContinue) { & chmod 755 $Fichier 2>$null | Out-Null }
    if (Get-Command gio -ErrorAction SilentlyContinue) {
        & gio set $Fichier metadata::trusted true 2>$null | Out-Null
    }
    $global:LASTEXITCODE = 0
}

function Get-DossierBureauLinuxJed {
    <# 2.0.3 (R5) : dossier du Bureau d'Ubuntu (son nom dépend de la langue : « Bureau », « Desktop »…), ou '' s'il
       n'y en a pas (jamais le dossier personnel : on n'y pose pas de raccourcis). Lu par xdg-user-dir, sinon dans
       ~/.config/user-dirs.dirs. #>
    $profil = [Environment]::GetFolderPath('UserProfile')
    if ($env:HOME) { $profil = $env:HOME }
    $d = ''
    $config = $env:XDG_CONFIG_HOME
    if (-not $config) { $config = Join-CheminJed $profil '.config' }
    $fichier = Join-CheminJed $config 'user-dirs.dirs'
    if (Test-Path -LiteralPath $fichier) {
        foreach ($ligne in [System.IO.File]::ReadAllLines($fichier)) {
            if ($ligne -match '^\s*XDG_DESKTOP_DIR\s*=\s*"(.*)"\s*$') {
                $d = $Matches[1].Replace('$HOME', $profil)
            }
        }
    }
    if (-not $d -and (Get-Command xdg-user-dir -ErrorAction SilentlyContinue)) {
        $ErrorActionPreference = 'Continue'
        $d = "$(& xdg-user-dir DESKTOP 2>$null)".Trim()
        $global:LASTEXITCODE = 0
    }
    if (-not $d) { return '' }
    $d = $d.TrimEnd('/')
    if ($d -eq $profil.TrimEnd('/') -or -not (Test-Path -LiteralPath $d -PathType Container)) { return '' }
    return $d
}

function Get-DossierApplicationsJed {
    <# 2.0.3 : dossier des raccourcis du menu Applications (~/.local/share/applications, ou $XDG_DATA_HOME). #>
    $base = $env:XDG_DATA_HOME
    if (-not $base) { $base = Join-CheminJed (Join-CheminJed ([Environment]::GetFolderPath('UserProfile')) '.local') 'share' }
    return Join-CheminJed $base 'applications'
}

function Test-RaccourcisLinuxJed($Installation) {
    <# 2.0.3 : vrai si le raccourci « J-ed - <nom> » existe déjà dans le menu Applications. #>
    $id = ("$($Installation.Nom)" -replace '[^A-Za-z0-9-]', '-')
    return (Test-Path -LiteralPath (Join-CheminJed (Get-DossierApplicationsJed) "j-ed-$id.desktop"))
}

function Get-DossierBureauJed {
    <# Bureau de l'utilisateur. 2.0.3 : sous Linux, celui d'Ubuntu (son nom dépend de la langue), sinon le dossier
       personnel. #>
    $profil = [Environment]::GetFolderPath('UserProfile')
    if (-not $script:SousLinux) { return [Environment]::GetFolderPath('Desktop') }
    $d = Get-DossierBureauLinuxJed
    if (-not $d) { $d = $profil }
    return $d
}

# --- Compte rendu « Ça ne marche pas » --------------------------------------------------------------------

function Protect-TexteJed {
    <# Masque les secrets d'un texte : valeurs sensibles du .env, mots de passe et clés écrits « nom=valeur »,
       identifiants dans les adresses, adresses électroniques. #>
    param([string]$Texte, [string[]]$Secrets = @())
    if (-not $Texte) { return $Texte }
    foreach ($s in $Secrets) {
        if ($s -and $s.Length -ge 4) { $Texte = $Texte.Replace($s, '***') }
    }
    $Texte = [regex]::Replace($Texte, '(?i)\b([A-Z0-9_]*(PASSWORD|PASSWD|SECRET|TOKEN|KEY|MOT_DE_PASSE|CLE)[A-Z0-9_]*)\s*([=:])\s*("?)[^\s"]+', '$1$3$4***')
    $Texte = [regex]::Replace($Texte, '(?i)(://)[^/\s:@]+:[^/\s@]+@', '$1***:***@')
    $Texte = [regex]::Replace($Texte, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '***@***')
    return $Texte
}

function Get-SecretsEnvJed($Installation) {
    <# Valeurs à masquer : toutes celles du .env dont le nom évoque un secret. Jamais renvoyées ailleurs. #>
    $liste = New-Object System.Collections.Generic.List[string]
    if (-not $Installation -or -not $Installation.Valide) { return ,$liste.ToArray() }
    $valeurs = Read-EnvJed (Join-CheminJed $Installation.Dossier '.env')
    foreach ($k in $valeurs.Keys) {
        if ($k -match '(?i)PASSWORD|SECRET|TOKEN|KEY|DATABASE_URL|_URL$' -and $valeurs[$k]) { $liste.Add("$($valeurs[$k])") }
    }
    return ,$liste.ToArray()
}

function New-CompteRenduJed {
    <# Compte rendu pour une personne qui aide : système, prérequis, installation, état des services, dernières
       lignes des journaux, dernier journal de mise à jour. Jamais le .env ; secrets masqués ; contrôle final.
       Écrit un .zip dans -Destination et renvoie son chemin. #>
    param($Installation, [string]$Destination, [string]$VersionAssistant = '?', [scriptblock]$SurAttente)
    $l = New-Object System.Collections.Generic.List[string]
    $l.Add("Compte rendu de l'assistant J-ed $VersionAssistant — $(Get-Date -Format 'yyyy-MM-dd HH:mm')")
    $l.Add('Sans mot de passe, sans clé, sans adresse électronique, sans le fichier .env.')
    $l.Add('')
    $l.Add('== Ordinateur')
    $faits = Get-FaitsSystemeJed -Dossier $(if ($Installation) { $Installation.Dossier } else { '' })
    # 2.0.3 (recette du 30/11, R6) : seulement les points qui ont un sens sur ce système.
    $propres = @('Windows', 'Build', 'Virtualisation', 'Wsl')
    if (-not $script:SousLinux) { $propres = @('Linux', 'Avx', 'DockerDroits', 'Root') }
    foreach ($p in $faits.PSObject.Properties) {
        if ($propres -contains $p.Name) { continue }
        $l.Add("$($p.Name) : $($p.Value)")
    }
    $l.Add("Système : $([Environment]::OSVersion.VersionString)")
    if ($script:SousLinux -and (Test-Path -LiteralPath '/etc/os-release')) {
        # 2.0.3 : nom de la distribution (par exemple « Ubuntu 26.04.1 LTS »).
        foreach ($ligne in [System.IO.File]::ReadAllLines('/etc/os-release')) {
            if ($ligne -match '^PRETTY_NAME="?([^"]*)"?$') { $l.Add("Distribution : $($Matches[1])") }
        }
    }
    $l.Add('')
    $l.Add('== Prérequis')
    foreach ($c in (Test-PrerequisJed $faits)) { $l.Add("[$($c.Niveau)] $($c.Libelle) : $($c.Detail)") }
    $v = Invoke-DockerJed '' @('version', '--format', '{{.Server.Version}}') -SurAttente $SurAttente
    $l.Add("Docker (moteur) : $($v.Texte)")
    $journal = $null
    if ($Installation) {
        $l.Add('')
        $l.Add('== Installation')
        foreach ($k in @('Nom', 'Version', 'Port', 'Etat', 'Dossier', 'DossierSauvegardes', 'Essai', 'Protegee', 'Valide', 'Probleme')) {
            $l.Add("$k : $($Installation.$k)")
        }
        if ($Installation.Valide) {
            $ps = Invoke-DockerJed $Installation.Dossier @('compose', 'ps', '-a') -SurAttente $SurAttente
            $l.Add(''); $l.Add('== Services (docker compose ps -a)'); $l.Add($ps.Texte)
            $logs = Invoke-DockerJed $Installation.Dossier @('compose', 'logs', '--tail', '150', '--no-color') -SurAttente $SurAttente
            $l.Add(''); $l.Add('== Dernières lignes des journaux (docker compose logs --tail 150)'); $l.Add($logs.Texte)
        }
        $d = $Installation.DossierSauvegardes
        if ($d -and (Test-Path -LiteralPath $d)) {
            $journal = Get-ChildItem -LiteralPath $d -Filter 'mise-a-jour-*.log' -File -ErrorAction SilentlyContinue |
                Sort-Object -Property LastWriteTime -Descending | Select-Object -First 1
        }
    }
    $secrets = Get-SecretsEnvJed $Installation
    $texte = Protect-TexteJed (($l.ToArray()) -join "`r`n") $secrets
    $journalTexte = $null
    if ($journal) { $journalTexte = Protect-TexteJed ([System.IO.File]::ReadAllText($journal.FullName)) $secrets }
    # Contrôle final : aucune valeur secrète du .env ne doit rester.
    foreach ($s in $secrets) {
        if ($s.Length -ge 4 -and ($texte.Contains($s) -or ($journalTexte -and $journalTexte.Contains($s)))) {
            throw 'Compte rendu refusé : une valeur secrète y figure encore.'
        }
    }
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    $nom = "compte-rendu-j-ed-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    $temp = Get-DossierTemporaireJed $nom   # 2.0.3 : propre à chaque compte sous Linux
    New-Item -ItemType Directory -Force -Path $temp | Out-Null
    try {
        [System.IO.File]::WriteAllText((Join-CheminJed $temp 'compte-rendu.txt'), $texte, $script:Utf8SansBom)
        if ($journalTexte) { [System.IO.File]::WriteAllText((Join-CheminJed $temp $journal.Name), $journalTexte, $script:Utf8SansBom) }
        $zip = Join-CheminJed $Destination "$nom.zip"
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::CreateFromDirectory($temp, $zip)
    } finally {
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    }
    return $zip
}

# --- Dernière version publiée sur GitHub --------------------------------------------------------------

$script:Depot = 'adupuisauteur/japon-explorateur'

function ConvertTo-VersionJed([string]$Texte) {
    <# « 2.0.1 », « v2.0.1 », « 2.0.2-rc1 » → [version] 2.0.1 / 2.0.2 ; $null si illisible. #>
    if ("$Texte" -match '^v?(\d+\.\d+(\.\d+)?)') { return [version]$Matches[1] }
    return $null
}

function Initialize-ReseauJed {
    # Windows PowerShell 5.1 : GitHub exige TLS 1.2. Le proxy du système (PAC compris) est utilisé par défaut.
    try {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
    } catch { }
}

function Get-DerniereVersionGitHubJed {
    <# Dernière version PUBLIÉE (ni brouillon ni version de test) et ses deux fichiers : archive et .sha256. #>
    param([string]$Api = 'https://api.github.com', [string]$Depot = $script:Depot)
    Initialize-ReseauJed
    $res = [pscustomobject]@{ Ok = $false; Version = ''; Date = ''; Archive = $null; Empreinte = $null; Raison = '' }
    try {
        $r = Invoke-WebRequest -Uri "$Api/repos/$Depot/releases/latest" -UseBasicParsing -TimeoutSec 30 `
            -Headers @{ 'User-Agent' = 'assistant-j-ed'; 'Accept' = 'application/vnd.github+json' }
        # Texte lu en UTF-8 quel que soit l'en-tête (Windows PowerShell 5.1 suppose sinon ISO-8859-1).
        $info = [System.Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json
    } catch {
        $res.Raison = "GitHub ne répond pas (Internet, proxy ?) : $($_.Exception.Message)"
        return $res
    }
    $res.Version = ("$($info.tag_name)" -replace '^v', '')
    $res.Date = "$($info.published_at)"
    $fichiers = @($info.assets | ForEach-Object { $_ })
    $archive = $fichiers | Where-Object { $_.name -match '^japon-explorateur-.+\.zip$' } | Select-Object -First 1
    if ($archive) {
        $empreinte = $fichiers | Where-Object { $_.name -eq "$($archive.name).sha256" -or $_.name -eq ([System.IO.Path]::ChangeExtension($archive.name, '.sha256')) } | Select-Object -First 1
    } else { $empreinte = $null }
    if (-not $archive -or -not $empreinte) {
        $res.Raison = "La page de la version $($res.Version) sur GitHub n'a pas l'archive et son fichier .sha256 : choisissez les fichiers à la main."
        return $res
    }
    $res.Archive = [pscustomobject]@{ Nom = $archive.name; Url = $archive.browser_download_url; Taille = [long]$archive.size }
    $res.Empreinte = [pscustomobject]@{ Nom = $empreinte.name; Url = $empreinte.browser_download_url }
    $res.Ok = $true
    return $res
}

function Compare-VersionJed([string]$A, [string]$B) {
    <# -1 si A est plus ancienne que B, 0 si égales, 1 si plus récente ; $null si l'une est illisible. #>
    $va = ConvertTo-VersionJed $A; $vb = ConvertTo-VersionJed $B
    if (-not $va -or -not $vb) { return $null }
    return $va.CompareTo($vb)
}

function Get-DossierTelechargementsJed {
    $profil = [Environment]::GetFolderPath('UserProfile')
    if ($script:SousLinux) {
        # 2.0.3 : dossier « Téléchargements » d'Ubuntu (son nom dépend de la langue), sinon ~/Downloads.
        $d = ''
        if (Get-Command xdg-user-dir -ErrorAction SilentlyContinue) {
            $ErrorActionPreference = 'Continue'
            $d = "$(& xdg-user-dir DOWNLOAD 2>$null)".Trim()
        }
        if (-not $d -or $d -eq $profil) { $d = Join-CheminJed $profil 'Downloads' }
        return Join-CheminJed $d 'J-ed'
    }
    return Join-CheminJed (Join-CheminJed $profil 'Downloads') 'J-ed'
}

function Test-ArchivePourSauvegardeJed([string]$VersionArchive, [string]$VersionSauvegarde) {
    <# 2.0.4-rc3 (R12, recette du 07/12) : une nouvelle installation faite pour restaurer (ou importer) une sauvegarde
       doit être de la même version que celle qui a fait la sauvegarde, ou plus récente : la restauration refuse une
       sauvegarde d'une version plus récente. Renvoie '' si l'archive convient (ou si une version est inconnue),
       sinon l'explication, donnée AVANT de créer l'installation. #>
    if (-not $VersionArchive -or -not $VersionSauvegarde) { return '' }
    $c = Compare-VersionJed $VersionArchive $VersionSauvegarde
    if ($null -eq $c -or $c -ge 0) { return '' }
    return ("Cette archive est J-ed $VersionArchive, plus ancienne que la sauvegarde (faite par J-ed $VersionSauvegarde) : " +
        "elle ne pourrait pas la restaurer. Prenez l'archive de la même version que l'ancien ordinateur, ou d'une version plus récente.")
}

function Find-ArchiveAssistantJed([string]$Racine) {
    <# 2.0.4-rc3 (R12) : l'archive .zip, avec son .sha256 à côté, de la même version que cet assistant ($Racine : son
       dossier, qui contient VERSION). Cherchée dans le dossier qui contient $Racine, le dossier au-dessus, et
       Téléchargements (et son sous-dossier J-ed). Renvoie Archive, Empreinte, Version, ou $null. #>
    $vf = Join-CheminJed $Racine 'VERSION'
    if (-not $Racine -or -not (Test-Path -LiteralPath $vf -PathType Leaf)) { return $null }
    $version = ([System.IO.File]::ReadAllText($vf)).Trim()
    $dossiers = New-Object System.Collections.Generic.List[string]
    $p1 = Split-Path -Parent $Racine
    if ($p1) { $dossiers.Add($p1); $p2 = Split-Path -Parent $p1; if ($p2) { $dossiers.Add($p2) } }
    try { $t = Get-DossierTelechargementsJed; $dossiers.Add($t); $dossiers.Add((Split-Path -Parent $t)) } catch { }
    foreach ($d in @($dossiers | Select-Object -Unique)) {
        if (-not $d -or -not (Test-Path -LiteralPath $d -PathType Container)) { continue }
        $zips = @(Get-ChildItem -LiteralPath $d -Filter "japon-explorateur-$version*.zip" -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending)
        foreach ($z in $zips) {
            $e = Find-FichierEmpreinteJed $z.FullName
            if (-not $e) { continue }
            $v = $null
            try { $v = Get-VersionArchiveJed $z.FullName } catch { }
            if ($v -eq $version) { return [pscustomobject]@{ Archive = $z.FullName; Empreinte = $e; Version = $v } }
        }
    }
    return $null
}

function Save-DerniereVersionJed {
    <# Télécharge l'archive et son .sha256 dans le dossier donné (par défaut Téléchargements\J-ed), puis contrôle
       l'empreinte. Un fichier du même nom dans ce dossier est remplacé par le nouveau téléchargement. #>
    param($Info, [string]$Dossier = (Get-DossierTelechargementsJed))
    Initialize-ReseauJed
    New-Item -ItemType Directory -Force -Path $Dossier | Out-Null
    $archive = Join-CheminJed $Dossier $Info.Archive.Nom
    $empreinte = Join-CheminJed $Dossier $Info.Empreinte.Nom
    $ancienne = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'   # Windows PowerShell 5.1 : la barre de progression ralentit tout
    try {
        Invoke-WebRequest -Uri $Info.Empreinte.Url -OutFile $empreinte -UseBasicParsing -TimeoutSec 60 -Headers @{ 'User-Agent' = 'assistant-j-ed' }
        Invoke-WebRequest -Uri $Info.Archive.Url -OutFile $archive -UseBasicParsing -TimeoutSec 600 -Headers @{ 'User-Agent' = 'assistant-j-ed' }
    } catch {
        return [pscustomobject]@{ Ok = $false; Archive = ''; Empreinte = ''; Raison = "Téléchargement impossible : $($_.Exception.Message)" }
    } finally {
        $ProgressPreference = $ancienne
    }
    $controle = Test-EmpreinteJed -Archive $archive -Empreinte $empreinte
    return [pscustomobject]@{ Ok = $controle.Ok; Archive = $archive; Empreinte = $empreinte; Raison = $controle.Raison }
}

# --- Proxy (2.0.2) --------------------------------------------------------------------------------------

$script:ExceptionsProxy = 'localhost,127.0.0.1,db,redis,argos,ollama,web'

function Get-ProxyGnomeJed {
    <# 2.0.3 (Linux) : proxy réglé dans Ubuntu (Paramètres → Réseau → Proxy réseau, mode « Manuel »), ou $null. #>
    if (-not (Get-Command gsettings -ErrorAction SilentlyContinue)) { return $null }
    $ErrorActionPreference = 'Continue'
    $mode = "$(& gsettings get org.gnome.system.proxy mode 2>$null)".Trim().Trim("'")
    if ($mode -ne 'manual') { return $null }
    foreach ($schema in @('org.gnome.system.proxy.https', 'org.gnome.system.proxy.http')) {
        $hote = "$(& gsettings get $schema host 2>$null)".Trim().Trim("'").Trim()
        $port = "$(& gsettings get $schema port 2>$null)".Trim()
        if ($port -match '(\d+)$') { $port = [int]$Matches[1] } else { $port = 0 }
        if ($hote -and $port -gt 0) {
            $hote = $hote -replace '^https?://', '' -replace '/+$', ''
            return "http://$($hote):$port"
        }
    }
    return $null
}

function Get-ProxySystemeJed {
    <# Adresse réelle du proxy que Windows utilise pour cette adresse (un fichier PAC est appliqué), ou $null.
       2.0.3 (Linux) : proxy du terminal (HTTPS_PROXY, HTTP_PROXY), sinon celui des réglages d'Ubuntu. #>
    param([string]$Url = 'https://registry-1.docker.io/')
    if ($script:SousLinux) {
        foreach ($nom in @('HTTPS_PROXY', 'https_proxy', 'HTTP_PROXY', 'http_proxy')) {
            $v = [Environment]::GetEnvironmentVariable($nom)
            if ($v) {
                try { $u = New-Object System.Uri($v); return "$($u.Scheme)://$($u.Authority)" } catch { return $v }
            }
        }
        return Get-ProxyGnomeJed
    }
    try {
        $uri = New-Object System.Uri($Url)
        $p = [System.Net.WebRequest]::GetSystemWebProxy().GetProxy($uri)
        if (-not $p -or $p.AbsoluteUri -eq $uri.AbsoluteUri) { return $null }
        return "$($p.Scheme)://$($p.Authority)"
    } catch { return $null }
}

function Test-AdresseProxyJed([string]$Proxy) {
    if (-not $Proxy) { return [pscustomobject]@{ Ok = $false; Raison = 'Aucune adresse de proxy.' } }
    if ($Proxy -notmatch '^https?://[^\s/]+$') {
        return [pscustomobject]@{ Ok = $false; Raison = 'Adresse attendue sous la forme http://nom-ou-adresse:port' }
    }
    if ($Proxy -match '://[^/]*@') {
        return [pscustomobject]@{ Ok = $false; Raison = "Proxy avec identifiant et mot de passe : à régler à la main (l'assistant n'écrit jamais de mot de passe)." }
    }
    return [pscustomobject]@{ Ok = $true; Raison = '' }
}

function Set-ProxyEnvJed {
    <# Écrit HTTP_PROXY, HTTPS_PROXY et NO_PROXY dans le .env (les anciennes lignes de ces trois réglages sont
       remplacées, tout le reste est gardé tel quel, encodage compris). #>
    param([string]$Fichier, [string]$Proxy)
    $t = Test-AdresseProxyJed $Proxy
    if (-not $t.Ok) { throw $t.Raison }
    $octets = [System.IO.File]::ReadAllBytes($Fichier)
    $bom = ($octets.Length -ge 3 -and $octets[0] -eq 0xEF -and $octets[1] -eq 0xBB -and $octets[2] -eq 0xBF)
    $texte = [System.Text.Encoding]::UTF8.GetString($octets)
    if ($bom) { $texte = $texte.Substring(1) }
    $fin = "`n"
    if ($texte -match "`r`n") { $fin = "`r`n" }
    $lignes = New-Object System.Collections.Generic.List[string]
    foreach ($l in ($texte -split "`r?`n")) {
        if ($l -match '^\s*(HTTP_PROXY|HTTPS_PROXY|NO_PROXY)\s*=' -or $l -match '^# Proxy \(assistant J-ed\)') { continue }
        $lignes.Add($l)
    }
    while ($lignes.Count -gt 0 -and $lignes[$lignes.Count - 1] -eq '') { $lignes.RemoveAt($lignes.Count - 1) }
    $lignes.Add('')
    $lignes.Add('# Proxy (assistant J-ed) : utilisé pour construire J-ed et par les conteneurs ; services internes exclus.')
    $lignes.Add("HTTP_PROXY=$Proxy")
    $lignes.Add("HTTPS_PROXY=$Proxy")
    $lignes.Add("NO_PROXY=$($script:ExceptionsProxy)")
    $nouveau = ($lignes -join $fin) + $fin
    # Copie de l'ancien .env à côté de lui, avant toute modification (jamais rien perdu).
    $copie = "$Fichier.avant-proxy-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item -LiteralPath $Fichier -Destination $copie
    $encodage = New-Object System.Text.UTF8Encoding($bom)
    [System.IO.File]::WriteAllText($Fichier, $nouveau, $encodage)
    Protect-FichierSecretJed $copie   # 2.0.3 : la copie contient les mêmes secrets
    Protect-FichierSecretJed $Fichier
}

function Protect-FichierSecretJed([string]$Chemin) {
    <# 2.0.3 (Linux) : fichier réservé au compte de l'utilisateur (comme « chmod 600 ») ; sans effet sous Windows. #>
    if (-not $script:SousLinux -or -not (Test-Path -LiteralPath $Chemin)) { return }
    $ErrorActionPreference = 'Continue'
    & chmod 600 -- $Chemin 2>$null
}

function Get-CommandeAccesRegistreJed {
    <# Docker joint-il Internet ? Télécharge l'image de base de J-ed (nécessaire à la construction, de toute façon). #>
    return ,@('pull', 'python:3.12-slim-bookworm')
}

function Get-ConseilProxyDockerJed([string]$Proxy) {
    if ($script:SousLinux) {
        # 2.0.3 : le service Docker de Linux lit son proxy dans /etc/docker/daemon.json.
        $t = "Le service Docker doit passer par le proxy :`n" +
            "1. écrivez son adresse dans /etc/docker/daemon.json (voir « Avant de commencer (Linux) », partie Proxy)"
        if ($Proxy) { $t += " : $Proxy" }
        $t += " ;`n2. redémarrez Docker : sudo systemctl restart docker ;`n3. recommencez « Docker joint-il Internet ? »."
        return $t
    }
    $t = "Docker Desktop doit passer par le proxy :`n" +
        "1. ouvrez Docker Desktop, puis Settings (roue dentée) → Resources → Proxies ;`n" +
        "2. choisissez « System proxy » pour Docker Desktop et pour les conteneurs ;`n"
    if ($Proxy) { $t += "   si cela ne suffit pas : « Manual configuration », et l'adresse $Proxy pour HTTP et HTTPS ;`n" }
    $t += "3. cliquez sur « Apply & restart », attendez la baleine immobile, puis « Vérifier à nouveau »."
    return $t
}

# --- Nouvelle installation (installer-j-ed.ps1) --------------------------------------------------------

function New-ArgumentsInstallationJed {
    param([string]$Script, [string]$Archive, [string]$Empreinte, [string]$Destination, [string]$Nom, [int]$Port,
          [string]$DossierSauvegardes, [string]$Proxy, [switch]$SansArgos, [string[]]$Autres = @())
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Script, '-Archive', $Archive, '-Destination', $Destination,
           '-Nom', $Nom, '-Port', "$Port")
    if ($Empreinte) { $a += @('-Empreinte', $Empreinte) }
    if ($DossierSauvegardes) { $a += @('-DossierSauvegardes', $DossierSauvegardes) }
    if ($Proxy) { $a += @('-Proxy', $Proxy) }
    if ($SansArgos) { $a += '-SansArgos' }
    $a += $Autres
    return ,$a
}

function Get-MessageInstallationJed([int]$Code, [switch]$PourRestauration, [string[]]$Lignes = @()) {
    $fin = "J-ed est installé et répond. Il reste à créer le compte administrateur dans le navigateur."
    # 2.0.2-rc5 (R16) : avant une restauration, les comptes viendront de la sauvegarde.
    if ($PourRestauration) { $fin = "J-ed est installé et répond. La sauvegarde va maintenant y être restaurée : les comptes viendront de la sauvegarde (aucun compte à créer)." }
    $m = @{
        0 = @('ok', 'Installation réussie', $fin)
        1 = @('attention', 'Installation arrêtée avant de commencer', "Rien n'a été créé. Le message affiché dit pourquoi (nom, port, archive, Docker).")
        3 = @('attention', 'Construction impossible', "Le plus souvent, Docker ne joint pas Internet (ou un proxy le bloque). Le dossier a été créé, rien n'a démarré : il peut être supprimé avant de recommencer.")
        5 = @('erreur', 'J-ed ne démarre pas', "L'installation est faite mais J-ed ne répond pas. Utilisez « Ça ne marche pas » pour préparer un compte rendu.")
    }
    # 2.0.3 (recette du 30/11, R10) : un arrêt (code 1) peut venir après la décompression ; le script dit alors
    # « Le dossier … a été créé ». Ne pas affirmer « Rien n'a été créé » dans ce cas.
    if ($Code -eq 1) {
        foreach ($l in $Lignes) {
            if ($l -match '^Le dossier (.+?) a .{1,3}t.{1,3} cr.{1,3}. ; il peut') {
                $m[1] = @('attention', 'Installation arrêtée',
                    "Le message affiché dit pourquoi. Le dossier de l'installation a été créé, mais rien n'a démarré ; aucune autre installation n'a été touchée.")
            }
        }
    }
    if ($m.ContainsKey($Code)) {
        $v = $m[$Code]
        return [pscustomobject]@{ Code = $Code; Niveau = $v[0]; Titre = $v[1]; Texte = $v[2] }
    }
    return [pscustomobject]@{ Code = $Code; Niveau = 'erreur'; Titre = "Résultat inattendu (code $Code)"; Texte = 'Gardez le journal et utilisez « Ça ne marche pas ».' }
}

function Convert-LigneInstallationJed([string]$Ligne, [switch]$PourRestauration) {
    <# 2.0.2-rc5 (R16) : avant une restauration, la consigne « Créez maintenant le compte administrateur » du script
       d'installation ne vaut pas : elle est remplacée à l'affichage (le journal garde la ligne d'origine). #>
    if ($PourRestauration -and $Ligne -match 'Cr.{1,3}ez maintenant le compte administrateur') {
        return 'La sauvegarde va maintenant être restaurée dans cette installation (les comptes viendront de la sauvegarde).'
    }
    return $Ligne
}

function Get-AdressePremierDemarrageJed($Installation) {
    return "http://localhost:$($Installation.Port)/comptes/premier-demarrage/"
}

# --- Mot de passe oublié -------------------------------------------------------------------------------

function Get-ComptesJed {
    <# Comptes de l'installation (commande « mot_de_passe_oublie --liste », J-ed 2.0.2 ou plus récent). #>
    param($Installation, [scriptblock]$SurAttente)
    $r = Invoke-DockerJed $Installation.Dossier @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'mot_de_passe_oublie', '--liste') -SurAttente $SurAttente
    $res = [pscustomobject]@{ Ok = $false; Comptes = @(); Raison = '' }
    if ($r.Code -ne 0) {
        if ($r.Texte -match 'Unknown command') { $res.Raison = 'Cette installation est trop ancienne : « Mot de passe oublié » demande J-ed 2.0.2 ou plus récent.' }
        else { $res.Raison = "Liste des comptes impossible (J-ed est-il démarré ?).`n$($r.Texte)" }
        return $res
    }
    $debut = $r.Texte.IndexOf('['); $fin = $r.Texte.LastIndexOf(']')
    try { $res.Comptes = @(($r.Texte.Substring($debut, $fin - $debut + 1) | ConvertFrom-Json) | ForEach-Object { $_ }) }
    catch { $res.Raison = 'Réponse illisible.'; return $res }
    $res.Ok = $true
    return $res
}

function Set-MotDePasseJed {
    <# Nouveau mot de passe d'un compte, transmis par l'entrée standard (jamais en argument ni dans un fichier). #>
    param($Installation, [string]$Utilisateur, [string]$MotDePasse, [scriptblock]$SurAttente)
    if (-not $MotDePasse) { return [pscustomobject]@{ Ok = $false; Message = 'Aucun mot de passe saisi.' } }
    $moteur = (Get-Command docker -ErrorAction SilentlyContinue)
    if (-not $moteur) {
        $texteDocker = "Docker Desktop n'est pas installé."
        if ($script:SousLinux) { $texteDocker = "Docker n'est pas installé." }
        return [pscustomobject]@{ Ok = $false; Message = $texteDocker }
    }
    $r = Invoke-ScriptJed -Moteur $moteur.Source -Dossier $Installation.Dossier -Entree "$MotDePasse`n" -SurAttente $SurAttente `
        -Arguments @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'mot_de_passe_oublie', '--utilisateur', $Utilisateur)
    $texte = Protect-TexteJed ((@($r.Lignes) -join "`n").Trim()) @($MotDePasse)
    return [pscustomobject]@{ Ok = ($r.Code -eq 0); Message = $texte }
}

# --- Mode « réseau local » (2.0.4, lot 2) ------------------------------------------------------------------
# Montrer J-ed depuis un autre ordinateur du réseau local, en HTTPS, par le relais Caddy (profil « reseau » de
# docker-compose.yml). Ouvert et refermé depuis les Opérations de maintenance de la fenêtre et du menu. Le .env reçoit
# JED_RESEAU, JED_RESEAU_ADRESSES, JED_RESEAU_JETON, JED_RESEAU_PORT et le profil ; au retour au mode local, seules
# ces lignes sont retirées (un autre réglage changé entre-temps n'est jamais perdu).

$script:ClesReseauJed = @('JED_RESEAU', 'JED_RESEAU_ADRESSES', 'JED_RESEAU_JETON', 'JED_RESEAU_PORT', 'JED_RESEAU_SNI')

function New-JetonJed([int]$Longueur = 32) {
    <# Jeton aléatoire (lettres et chiffres), tiré par le générateur cryptographique. #>
    $alphabet = 'abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789'
    $octets = New-Object byte[] ($Longueur)
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($octets) } finally { $rng.Dispose() }
    return -join ($octets | ForEach-Object { $alphabet[$_ % $alphabet.Length] })
}

function Set-LignesEnvJed {
    <# 2.0.4 : remplace (ou ajoute à la fin) des lignes « CLÉ=valeur » du .env et retire d'autres clés ; tout le reste
       est gardé tel quel, encodage et fins de ligne compris. Une copie « .env.<Suffixe>-AAAAMMJJ-HHMMSS » est faite
       avant (600 sous Linux, comme le .env). Renvoie le chemin de la copie. #>
    param([string]$Fichier, [System.Collections.IDictionary]$Valeurs = @{}, [string[]]$Retirer = @(),
          [string]$Suffixe = 'avant', [string]$Commentaire = '')
    $octets = [System.IO.File]::ReadAllBytes($Fichier)
    $bom = ($octets.Length -ge 3 -and $octets[0] -eq 0xEF -and $octets[1] -eq 0xBB -and $octets[2] -eq 0xBF)
    $texte = [System.Text.Encoding]::UTF8.GetString($octets)
    if ($bom) { $texte = $texte.Substring(1) }
    $fin = "`n"
    if ($texte -match "`r`n") { $fin = "`r`n" }
    $faites = @{}
    $lignes = New-Object System.Collections.Generic.List[string]
    foreach ($l in ($texte -split "`r?`n")) {
        if ($l -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=') {
            $cle = $Matches[1]
            if ($Retirer -contains $cle) { continue }
            if ($Valeurs.Contains($cle)) {
                if (-not $faites.ContainsKey($cle)) { $lignes.Add("$cle=$($Valeurs[$cle])"); $faites[$cle] = $true }
                continue
            }
        }
        $lignes.Add($l)
    }
    while ($lignes.Count -gt 0 -and $lignes[$lignes.Count - 1] -eq '') { $lignes.RemoveAt($lignes.Count - 1) }
    $ajout = @($Valeurs.Keys | Where-Object { -not $faites.ContainsKey($_) })
    if ($ajout.Count -gt 0) {
        $lignes.Add('')
        if ($Commentaire) { $lignes.Add("# $Commentaire") }
        foreach ($cle in $ajout) { $lignes.Add("$cle=$($Valeurs[$cle])") }
    }
    $copie = "$Fichier.$Suffixe-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item -LiteralPath $Fichier -Destination $copie
    [System.IO.File]::WriteAllText($Fichier, (($lignes -join $fin) + $fin), (New-Object System.Text.UTF8Encoding($bom)))
    Protect-FichierSecretJed $copie
    Protect-FichierSecretJed $Fichier
    return $copie
}

function Get-ProfilsJed([string]$Valeur, [string]$Ajouter = '', [string]$Retirer = '') {
    <# Valeur de COMPOSE_PROFILES avec un profil en plus ou en moins (ordre gardé, sans doublon). #>
    $liste = New-Object System.Collections.Generic.List[string]
    foreach ($p in ("$Valeur" -split ',')) {
        $p = $p.Trim()
        if ($p -and $p -ne $Retirer -and -not $liste.Contains($p)) { $liste.Add($p) }
    }
    if ($Ajouter -and -not $liste.Contains($Ajouter)) { $liste.Add($Ajouter) }
    return ($liste -join ',')
}

function Get-EtatReseauJed($Installation) {
    <# Mode réseau d'une installation, d'après son .env : Ouvert, Adresses (https://…, sans localhost), Port,
       Incoherent (une moitié des réglages seulement : par exemple le profil sans JED_RESEAU). #>
    $etat = [pscustomobject]@{ Ouvert = $false; Adresses = @(); Port = 8443; Incoherent = $false }
    $f = Join-CheminJed $Installation.Dossier '.env'
    if (-not $Installation.Dossier -or -not (Test-Path -LiteralPath $f)) { return $etat }
    $e = Read-EnvJed $f
    $actif = ("$($e['JED_RESEAU'])".Trim().ToLower() -eq 'true')
    $profil = @("$($e['COMPOSE_PROFILES'])" -split ',' | ForEach-Object { $_.Trim() }) -contains 'reseau'
    if ("$($e['JED_RESEAU_PORT'])" -match '^\d+$') { $etat.Port = [int]$e['JED_RESEAU_PORT'] }
    $etat.Adresses = @("$($e['JED_RESEAU_ADRESSES'])" -split '[,\s]+' | Where-Object { $_ -and $_ -notmatch '^https://localhost[:/]' })
    $etat.Ouvert = ($actif -and $profil)
    $etat.Incoherent = ($actif -ne $profil)
    return $etat
}

function Test-IpPriveeJed([string]$Ip) {
    <# Vrai pour une adresse IPv4 d'un réseau privé (10/8, 172.16/12, 192.168/16) : celles que Caddy accepte. #>
    if ($Ip -notmatch '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$') { return $false }
    $a = [int]$Matches[1]; $b = [int]$Matches[2]
    return ($a -eq 10 -or ($a -eq 172 -and $b -ge 16 -and $b -le 31) -or ($a -eq 192 -and $b -eq 168))
}

function Get-AdressesOrdinateurJed {
    <# Nom de l'ordinateur et adresses IPv4 de ses cartes réseau réelles (réseaux privés seulement ; cartes virtuelles
       de WSL, Hyper-V, Docker, VirtualBox, VMware et VPN écartées). Renvoie Nom ('' si le nom ne convient pas à une
       adresse) et Ips (objets Adresse, Carte).
       JED_ESSAI_NOM_ORDINATEUR et JED_ESSAI_ADRESSES_IP (« 192.168.1.20=eth0;10.0.0.5=wlan0 ») : réservés aux tests. #>
    $nom = "$env:JED_ESSAI_NOM_ORDINATEUR"
    if (-not $nom) { $nom = [System.Net.Dns]::GetHostName() }
    $nom = "$nom".Trim().ToLower()
    if ($nom -notmatch '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$') { $nom = '' }
    $ips = New-Object System.Collections.Generic.List[object]
    $virtuelles = 'vEthernet|Hyper-V|WSL|Docker|VirtualBox|VMware|Loopback|TAP-|VPN|Tailscale|WireGuard|ZeroTier|Bluetooth'
    if ($env:JED_ESSAI_ADRESSES_IP) {
        foreach ($morceau in ("$env:JED_ESSAI_ADRESSES_IP" -split ';')) {
            if ($morceau -match '^\s*([\d.]+)\s*=\s*(.+?)\s*$') { $ips.Add([pscustomobject]@{ Adresse = $Matches[1]; Carte = $Matches[2] }) }
        }
    } elseif ($script:SousLinux) {
        $ErrorActionPreference = 'Continue'
        $sortie = @(& ip -4 -o addr show scope global 2>$null)
        $global:LASTEXITCODE = 0
        foreach ($l in $sortie) {
            if ("$l" -match '^\d+:\s+(\S+)\s+inet\s+([\d.]+)/\d+') {
                $carte = $Matches[1]; $ip = $Matches[2]
                if ($carte -match '^(docker|br-|veth|virbr|lxc|lxd|cni|flannel|tailscale|wg|tun|tap|zt)') { continue }
                $ips.Add([pscustomobject]@{ Adresse = $ip; Carte = $carte })
            }
        }
    } else {
        $cartes = @{}
        foreach ($c in @(Get-NetAdapter -ErrorAction SilentlyContinue)) { $cartes[[int]$c.ifIndex] = $c }
        foreach ($a in @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue)) {
            $c = $cartes[[int]$a.InterfaceIndex]
            if (-not $c -or "$($c.Status)" -ne 'Up' -or $c.Virtual) { continue }
            if ("$($c.Name) $($c.InterfaceDescription)" -match $virtuelles) { continue }
            if ("$($a.AddressState)" -and "$($a.AddressState)" -ne 'Preferred') { continue }
            $ips.Add([pscustomobject]@{ Adresse = "$($a.IPAddress)"; Carte = "$($c.Name)" })
        }
    }
    $gardees = @($ips | Where-Object { Test-IpPriveeJed $_.Adresse })
    return [pscustomobject]@{ Nom = $nom; Ips = $gardees }
}

function Get-AdressesReseauJed([string]$Nom, [string[]]$Ips, [int]$Port = 8443) {
    <# Adresses que le relais accepte (et que son certificat couvre) : nom.local, nom, chaque adresse IP, et localhost
       (contrôles faits sur l'ordinateur lui-même). #>
    $liste = New-Object System.Collections.Generic.List[string]
    if ($Nom) { $liste.Add("https://$Nom.local:$Port"); $liste.Add("https://${Nom}:$Port") }
    foreach ($ip in @($Ips)) { if ($ip -and -not $liste.Contains("https://${ip}:$Port")) { $liste.Add("https://${ip}:$Port") } }
    $liste.Add("https://localhost:$Port")
    return @($liste)
}

function Wait-RelaisReseauJed {
    <# Attend que le relais réponde en HTTPS (au plus $Secondes) : demande /sante/ faite depuis le conteneur « web »
       vers Caddy, sous le nom localhost (certificat non vérifié ici : c'est un contrôle de marche). #>
    param([string]$Dossier, [int]$Port = 8443, [int]$Secondes = 90, [scriptblock]$SurAttente)
    $fin = (Get-Date).AddSeconds($Secondes)
    do {
        $r = Invoke-DockerJed $Dossier @('compose', 'exec', '-T', 'web', 'curl', '-fsk', '-o', '/dev/null', '--max-time', '10',
            '--connect-to', "localhost:${Port}:caddy:${Port}", "https://localhost:${Port}/sante/")
        if ($r.Code -eq 0) { return $true }
        for ($i = 0; $i -lt 30; $i++) {
            if ($SurAttente) { & $SurAttente }
            Start-Sleep -Milliseconds 100
        }
    } while ((Get-Date) -lt $fin)
    return $false
}

function Open-ModeReseauJed {
    <# 2.0.4 : ouvre (ou met à jour) le mode réseau d'une installation : .env (copie gardée), J-ed recréé par
       « up -d », relais vérifié, certificat racine de Caddy copié dans $DossierCertificat (le Bureau par défaut).
       En cas d'échec au démarrage, les lignes du .env sont remises et J-ed relancé : rien ne reste à moitié ouvert.
       Le pare-feu de Windows est réglé à part (Set-PareFeuReseauJed). #>
    param($Installation, [string]$Nom, [string[]]$Ips, [int]$Port = 8443, [string]$DossierCertificat,
          [scriptblock]$SurAttente, [scriptblock]$SurLigne)
    $res = [pscustomobject]@{ Ok = $false; Message = ''; Adresses = @(); Certificat = ''; CopieEnv = '' }
    $d = $Installation.Dossier
    $f = Join-CheminJed $d '.env'
    if (-not $Nom -and @($Ips).Count -eq 0) { $res.Message = 'Aucune adresse : ni nom d''ordinateur utilisable, ni adresse IP.'; return $res }
    $avant = Get-EtatReseauJed $Installation
    if (-not ($avant.Ouvert -and $avant.Port -eq $Port)) {
        if (-not (Test-EcouteLibreJed $Port)) { $res.Message = "Le port $Port est déjà utilisé par un autre programme."; return $res }
    }
    $e = Read-EnvJed $f
    $jeton = "$($e['JED_RESEAU_JETON'])"
    if ($jeton.Length -lt 24) { $jeton = New-JetonJed 32 }
    $adresses = Get-AdressesReseauJed $Nom $Ips $Port
    $valeurs = [ordered]@{
        JED_RESEAU          = 'true'
        JED_RESEAU_PORT     = "$Port"
        JED_RESEAU_ADRESSES = ($adresses -join ', ')
        JED_RESEAU_JETON    = $jeton
        # Essais Docker du 02/12 : certificat présenté quand on tape l'adresse IP (aucun nom envoyé par le navigateur).
        # Une seule adresse IP peut l'être ; par le nom de l'ordinateur, toutes les adresses marchent.
        JED_RESEAU_SNI      = $(if (@($Ips | Where-Object { $_ }).Count -gt 0) { "$(@($Ips | Where-Object { $_ })[0])" } else { 'localhost' })
        COMPOSE_PROFILES    = (Get-ProfilsJed "$($e['COMPOSE_PROFILES'])" -Ajouter 'reseau')
    }
    if (-not "$($e['SETUP_TOKEN'])") { $valeurs['SETUP_TOKEN'] = New-JetonJed 24 }
    $res.CopieEnv = Set-LignesEnvJed $f $valeurs -Suffixe 'avant-reseau' -Commentaire "Mode « réseau local » (assistant J-ed, $(Get-Date -Format 'yyyy-MM-dd'))"
    $up = Invoke-DockerJed $d @('compose', 'up', '-d') -SurAttente $SurAttente -SurLigne $SurLigne
    $pret = ($up.Code -eq 0) -and (Wait-RelaisReseauJed $d $Port -SurAttente $SurAttente)
    if (-not $pret) {
        $null = Close-ModeReseauJed $Installation -SurAttente $SurAttente -SurLigne $SurLigne
        $res.Message = "Le mode réseau n'a pas pu démarrer : J-ed est revenu au mode local.`n$($up.Texte)".Trim()
        return $res
    }
    # Certificat racine de l'autorité locale de Caddy (créée au premier démarrage, gardée dans le volume caddy-data).
    # Copié d'abord dans le dossier de l'installation, sous un nom sans « : » (docker compose cp lit « C:\… » comme un
    # service), puis sur le Bureau.
    $nomCert = "J-ed-certificat-reseau-$($Installation.Nom).crt"
    $cp = Invoke-DockerJed $d @('compose', 'cp', 'caddy:/data/caddy/pki/authorities/local/root.crt', $nomCert)
    $local = Join-CheminJed $d $nomCert
    if ($cp.Code -eq 0 -and (Test-Path -LiteralPath $local)) {
        if (-not $DossierCertificat) { $DossierCertificat = Get-DossierBureauJed }
        $res.Certificat = Join-CheminJed $DossierCertificat $nomCert
        Copy-Item -LiteralPath $local -Destination $res.Certificat -Force
    }
    $res.Adresses = @($adresses | Where-Object { $_ -notmatch '^https://localhost[:/]' })
    $res.Ok = $true
    $res.Message = "J-ed est ouvert au réseau local. Sur l'autre ordinateur, ouvrez : $($res.Adresses -join ' ou ')"
    if ($res.Certificat) { $res.Message += "`nCertificat à importer sur l'autre ordinateur : $($res.Certificat)" }
    else { $res.Message += "`nLe certificat n'a pas pu être copié : relancez « Montrer J-ed sur le réseau local »." }
    return $res
}

function Close-ModeReseauJed {
    <# 2.0.4 : revient au mode local : lignes du mode réseau retirées du .env (copie gardée), relais arrêté et retiré
       (son volume, donc son certificat, est gardé), J-ed recréé par « up -d ». La règle du pare-feu de Windows est
       gardée (décision B du 02/12) : rien n'écoute plus sur ce port. #>
    param($Installation, [scriptblock]$SurAttente, [scriptblock]$SurLigne)
    $res = [pscustomobject]@{ Ok = $false; Message = ''; CopieEnv = '' }
    $d = $Installation.Dossier
    $f = Join-CheminJed $d '.env'
    $e = Read-EnvJed $f
    $res.CopieEnv = Set-LignesEnvJed $f ([ordered]@{ COMPOSE_PROFILES = (Get-ProfilsJed "$($e['COMPOSE_PROFILES'])" -Retirer 'reseau') }) `
        -Retirer $script:ClesReseauJed -Suffixe 'avant-local'
    $null = Invoke-DockerJed $d @('compose', '--profile', 'reseau', 'rm', '-s', '-f', 'caddy') -SurAttente $SurAttente -SurLigne $SurLigne
    $up = Invoke-DockerJed $d @('compose', 'up', '-d') -SurAttente $SurAttente -SurLigne $SurLigne
    if ($up.Code -ne 0) { $res.Message = "Mode local remis dans le .env, mais J-ed n'a pas redémarré : utilisez « Démarrer ».`n$($up.Texte)"; return $res }
    $res.Ok = $true
    $res.Message = "J-ed est revenu au mode local : il n'est plus joignable depuis le réseau."
    return $res
}

# --- Mode « réseau local » : pare-feu, type de réseau, mode d'emploi (2.0.4, lot 2b) -----------------------
# Un seul port réseau (8443) pour l'ordinateur (demande de l'utilisateur du 02/12) : une seule installation ouverte au
# réseau à la fois, et autant d'ordinateurs clients qu'on veut (chaque personne avec son propre compte J-ed, D10).

function Get-NomRegleReseauJed([int]$Port = 8443) {
    return "J-ed – réseau local (port $Port)"
}

function Test-AdministrateurJed {
    <# Vrai si l'assistant tourne déjà en administrateur (Windows ; sous Linux : root). #>
    if ($script:SousLinux) { return ((Get-UidJed) -eq 0) }
    try {
        $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
        return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Get-PareFeuReseauJed([int]$Port = 8443) {
    <# Règle d'entrée du pare-feu de Windows pour le mode réseau. Gere : faux hors de Windows (rien à régler ici) ;
       Presente : une règle active de ce nom autorise ce port en TCP pour les réseaux privés.
       JED_ESSAI_PAREFEU (present, absent, refus) : réservé aux tests. #>
    $r = [pscustomobject]@{ Gere = $false; Presente = $false; Nom = (Get-NomRegleReseauJed $Port) }
    if ($env:JED_ESSAI_PAREFEU) {
        $r.Gere = $true
        $r.Presente = ("$env:JED_ESSAI_PAREFEU" -eq 'present')
        return $r
    }
    if ($script:SousLinux -or -not (Get-Command Get-NetFirewallRule -ErrorAction SilentlyContinue)) { return $r }
    $r.Gere = $true
    foreach ($g in @(Get-NetFirewallRule -DisplayName $r.Nom -ErrorAction SilentlyContinue)) {
        if ("$($g.Enabled)" -ne 'True' -or "$($g.Direction)" -ne 'Inbound' -or "$($g.Action)" -ne 'Allow') { continue }
        if ("$($g.Profile)" -notmatch 'Private|Any') { continue }
        $f = $g | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue
        if ($f -and "$($f.Protocol)" -eq 'TCP' -and (@($f.LocalPort) -contains "$Port")) { $r.Presente = $true }
    }
    return $r
}

function Set-PareFeuReseauJed([int]$Port = 8443) {
    <# Crée la règle « J-ed – réseau local (port 8443) » si elle manque : entrée, TCP, ce port, réseaux PRIVÉS
       seulement (jamais un réseau public : café, gare, hôtel). Windows demande son accord (« Voulez-vous autoriser
       cette application… ? ») sauf si l'assistant tourne déjà en administrateur. Le type de réseau (public, privé)
       n'est jamais changé. Renvoie Ok, Creee (règle créée maintenant), Message. #>
    $res = [pscustomobject]@{ Ok = $false; Creee = $false; Message = '' }
    $avant = Get-PareFeuReseauJed $Port
    if (-not $avant.Gere) {
        $res.Ok = $true
        if ($script:SousLinux) { $res.Message = "Pare-feu : si celui d'Ubuntu (ufw) est actif, autorisez le port : sudo ufw allow $Port/tcp" }
        return $res
    }
    if ($avant.Presente) {
        $res.Ok = $true
        $res.Message = "Pare-feu de Windows : la règle « $($avant.Nom) » existe déjà."
        return $res
    }
    $refus = ("Windows n'a pas donné son accord : la règle du pare-feu n'est pas créée, et les autres ordinateurs ne " +
        "joindront pas J-ed. Relancez « Montrer J-ed sur le réseau local » et répondez Oui à la fenêtre de Windows.")
    if ($env:JED_ESSAI_PAREFEU) {
        if ("$env:JED_ESSAI_PAREFEU" -eq 'refus') { $res.Message = $refus; return $res }
        $env:JED_ESSAI_PAREFEU = 'present'
    } else {
        $description = 'Ouverte par l''assistant J-ed (mode réseau local). Réseaux privés seulement.'
        $admin = Test-AdministrateurJed
        try {
            if ($admin) {
                $null = New-NetFirewallRule -DisplayName $avant.Nom -Group 'J-ed' -Description $description -Direction Inbound `
                    -Action Allow -Protocol TCP -LocalPort $Port -Profile Private -ErrorAction Stop
            } else {
                # Commande passée encodée (UTF-16) : le tiret et les accents du nom arrivent intacts.
                $nomEchappe = $avant.Nom -replace "'", "''"
                $descEchappee = $description -replace "'", "''"
                $commande = "`$ErrorActionPreference = 'Stop'; try { `$null = New-NetFirewallRule -DisplayName '$nomEchappe' " +
                    "-Group 'J-ed' -Description '$descEchappee' -Direction Inbound -Action Allow -Protocol TCP -LocalPort $Port " +
                    "-Profile Private; exit 0 } catch { exit 1 }"
                $code = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($commande))
                $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -WindowStyle Hidden -Wait -PassThru `
                    -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $code)
                if ($p.ExitCode -ne 0) { $res.Message = "La règle « $($avant.Nom) » n'a pas pu être créée (code $($p.ExitCode))."; return $res }
            }
        } catch {
            if ($admin) { $res.Message = "La règle « $($avant.Nom) » n'a pas pu être créée : $($_.Exception.Message)" }
            else { $res.Message = $refus }
            return $res
        }
    }
    $apres = Get-PareFeuReseauJed $Port
    if (-not $apres.Presente) { $res.Message = "La règle « $($avant.Nom) » reste introuvable dans le pare-feu de Windows."; return $res }
    $res.Ok = $true
    $res.Creee = $true
    $res.Message = "Pare-feu de Windows : règle « $($avant.Nom) » créée (réseaux privés seulement)."
    return $res
}

function Get-ProfilsReseauJed {
    <# Type de chaque réseau auquel l'ordinateur est relié (Windows) : nom de la carte → Prive, Public ou Domaine.
       Vide sous Linux. JED_ESSAI_PROFILS_RESEAU (« Wi-Fi=Public;Ethernet=Private ») : réservé aux tests. #>
    $t = @{}
    $brut = New-Object System.Collections.Generic.List[object]
    if ($env:JED_ESSAI_PROFILS_RESEAU) {
        foreach ($m in ("$env:JED_ESSAI_PROFILS_RESEAU" -split ';')) {
            if ($m -match '^\s*(.+?)\s*=\s*(\S+)\s*$') { $brut.Add(@($Matches[1], $Matches[2])) }
        }
    } elseif (-not $script:SousLinux -and (Get-Command Get-NetConnectionProfile -ErrorAction SilentlyContinue)) {
        foreach ($p in @(Get-NetConnectionProfile -ErrorAction SilentlyContinue)) { $brut.Add(@("$($p.InterfaceAlias)", "$($p.NetworkCategory)")) }
    }
    foreach ($b in $brut) {
        $t[$b[0]] = switch ($b[1]) { 'Public' { 'Public' } 'Private' { 'Prive' } 'DomainAuthenticated' { 'Domaine' } default { '' } }
    }
    return $t
}

function Get-AvisReseauJed {
    <# Avertissements pour les cartes réseau par lesquelles J-ed sera joint : réseau « public » (le pare-feu y bloque
       J-ed, c'est voulu), réseau d'entreprise, règle du pare-feu absente. Liste de textes, vide si tout va bien. #>
    param([string[]]$Cartes = @(), [int]$Port = 8443, $PareFeu = $null)
    $avis = New-Object System.Collections.Generic.List[string]
    $profils = Get-ProfilsReseauJed
    foreach ($c in @($Cartes | Where-Object { $_ } | Select-Object -Unique)) {
        $p = $profils[$c]
        if ($p -eq 'Public') {
            $avis.Add("Le réseau « $c » est de type « public » dans Windows : le pare-feu y bloque J-ed (c'est voulu : café, " +
                "gare, hôtel…). Si c'est le réseau de votre maison ou de votre bureau, choisissez « Privé » : Paramètres → " +
                "Réseau et Internet → $c → Type de profil réseau. L'assistant ne change pas ce réglage lui-même.")
        } elseif ($p -eq 'Domaine') {
            $avis.Add("Le réseau « $c » est géré par une entreprise (domaine) : son pare-feu dépend du service informatique ; " +
                "demandez-lui d'autoriser le port $Port en TCP.")
        }
    }
    if ($null -eq $PareFeu) { $PareFeu = Get-PareFeuReseauJed $Port }
    if ($PareFeu.Gere -and -not $PareFeu.Presente) {
        $avis.Add("La règle « $($PareFeu.Nom) » manque dans le pare-feu de Windows : les autres ordinateurs ne joignent " +
            "pas J-ed. « Montrer J-ed sur le réseau local » la crée (avec l'accord de Windows).")
    }
    return @($avis)
}

function Get-AdresseIpChangeeJed($Installation) {
    <# Mode réseau ouvert avec une adresse IP que l'ordinateur n'a plus (box redémarrée, autre réseau) : renvoie
       cette ancienne adresse, sinon ''. Les adresses par le nom de l'ordinateur marchent encore. #>
    $f = Join-CheminJed $Installation.Dossier '.env'
    if (-not $Installation.Dossier -or -not (Test-Path -LiteralPath $f)) { return '' }
    if (-not (Get-EtatReseauJed $Installation).Ouvert) { return '' }
    $sni = "$((Read-EnvJed $f)['JED_RESEAU_SNI'])".Trim()
    if ($sni -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { return '' }
    $ici = @((Get-AdressesOrdinateurJed).Ips | ForEach-Object { $_.Adresse })
    if ($ici.Count -eq 0 -or $ici -contains $sni) { return '' }
    return $sni
}

function Find-ReseauOuvertJed {
    <# Autres installations déjà ouvertes au réseau local (un seul port réseau : une seule à la fois). Les anciens
       dossiers gardés après une mise à jour ne comptent pas. #>
    param($Installations, $Installation)
    $cle = Get-CleCheminJed $Installation.Dossier
    return @(@($Installations) | Where-Object {
        $_ -and $_.Valide -and -not $_.Ancien -and (Get-CleCheminJed $_.Dossier) -ne $cle -and (Get-EtatReseauJed $_).Ouvert })
}

function Get-EmpreintesCertificatJed([string]$Fichier) {
    <# Empreintes SHA-1 (celle que montre Windows) et SHA-256 d'un certificat, pour vérifier qu'on importe le bon. #>
    try {
        $c = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($Fichier)
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { $h = $sha.ComputeHash($c.RawData) } finally { $sha.Dispose() }
        return [pscustomobject]@{ Sha1 = $c.Thumbprint; Sha256 = (($h | ForEach-Object { $_.ToString('X2') }) -join ':'); Fin = $c.NotAfter }
    } catch { return $null }
}

function New-LisezMoiReseauJed {
    <# Mode d'emploi HTML posé à côté du certificat : importer le certificat sur chaque autre ordinateur (Windows avec
       Edge ou Chrome, Firefox, Ubuntu), puis ouvrir J-ed. Renvoie le chemin du fichier. #>
    param([string]$Certificat, [string[]]$Adresses, [string]$NomInstallation, [int]$Port = 8443)
    $dossier = Split-Path -Parent $Certificat
    $nomCert = [System.Net.WebUtility]::HtmlEncode((Split-Path -Leaf $Certificat))
    $nom = [System.Net.WebUtility]::HtmlEncode($NomInstallation)
    $fichier = Join-CheminJed $dossier "J-ed-reseau-LISEZ-MOI-$NomInstallation.html"
    $liste = (@($Adresses) | ForEach-Object { "<li><code>$([System.Net.WebUtility]::HtmlEncode($_))</code></li>" }) -join "`n"
    $e = Get-EmpreintesCertificatJed $Certificat
    $empreintes = '<p>Empreintes non lues : comparez au moins le nom du fichier.</p>'
    if ($e) {
        $empreintes = "<p>Empreinte SHA-1 (celle que montre Windows) : <code>$($e.Sha1)</code><br>" +
            "Empreinte SHA-256 (celle que montre Firefox) : <code>$($e.Sha256)</code><br>" +
            "Valable jusqu'au $($e.Fin.ToString('dd/MM/yyyy')).</p>"
    }
    $html = @"
<!DOCTYPE html>
<html lang="fr"><head><meta charset="utf-8"><title>J-ed sur le réseau local ($nom)</title>
<style>body{font-family:Segoe UI,Ubuntu,Arial,sans-serif;max-width:52em;margin:2em auto;padding:0 1em;line-height:1.5;color:#222}
h1{font-size:1.5em}h2{font-size:1.15em;margin-top:1.6em;border-bottom:1px solid #ccc}code{background:#f2f2f2;padding:0 .2em}
.note{background:#fdf0d7;border-left:4px solid #be6e00;padding:.5em 1em}li{margin:.2em 0}</style></head>
<body>
<h1>Ouvrir J-ed « $nom » depuis un autre ordinateur</h1>
<p>J-ed est installé sur un ordinateur de votre réseau (maison, bureau). Les autres ordinateurs du <b>même réseau</b>
l'ouvrent dans leur navigateur, en HTTPS. Rien n'est ouvert vers Internet.</p>

<h2>1. Ce qu'il faut</h2>
<ul>
<li>L'ordinateur où J-ed est installé allumé, et J-ed démarré.</li>
<li>L'autre ordinateur relié au même réseau (même box, même Wi-Fi).</li>
<li>Le fichier <code>$nomCert</code>, copié sur l'autre ordinateur (clé USB, dossier partagé…).</li>
<li>Un compte J-ed à votre nom : une personne, un compte. L'administrateur le crée dans J-ed
(Administration, Comptes et rôles).</li>
</ul>

<h2>2. Importer le certificat (une seule fois par ordinateur)</h2>
<p>Le certificat dit à votre navigateur que la connexion vient bien de votre ordinateur J-ed. Sans lui, le navigateur
affiche « Votre connexion n'est pas privée ». N'importez ce fichier que s'il vient de votre ordinateur J-ed.</p>
<p><b>Windows, avec Edge ou Chrome</b></p>
<ol>
<li>Double-cliquez sur le fichier <code>$nomCert</code>, puis cliquez sur « Installer le certificat… ».</li>
<li>Choisissez « Utilisateur actuel », puis Suivant.</li>
<li>Choisissez « Placer tous les certificats dans le magasin suivant », cliquez sur Parcourir et choisissez
« Autorités de certification racines de confiance ». OK, Suivant, Terminer.</li>
<li>Windows affiche un avertissement de sécurité : vérifiez que l'empreinte est celle du point 3 ci-dessous, puis Oui.</li>
<li>Fermez complètement le navigateur, puis rouvrez-le.</li>
</ol>
<p><b>Firefox (Windows et Ubuntu)</b> : Firefox garde ses propres certificats.</p>
<ol>
<li>Menu ☰, Paramètres, Vie privée et sécurité ; tout en bas, « Afficher les certificats… ».</li>
<li>Onglet « Autorités », bouton « Importer… », choisissez le fichier <code>$nomCert</code>.</li>
<li>Cochez « Confirmer cette AC pour identifier des sites web », puis OK.</li>
</ol>
<p><b>Ubuntu, avec Chrome ou Chromium</b></p>
<ol>
<li>Paramètres, Confidentialité et sécurité, Sécurité, « Gérer les certificats ».</li>
<li>Partie des certificats installés par vous (ou onglet « Autorités »), bouton « Importer », choisissez le fichier.</li>
<li>Cochez la case qui fait confiance à ce certificat pour identifier des sites web, puis OK.</li>
</ol>
<p>Pour un Mac, une tablette ou un téléphone : cherchez « installer un certificat racine » dans l'aide de l'appareil.</p>

<h2>3. Vérifier que c'est le bon certificat</h2>
$empreintes
<p>Ce certificat est propre à cette installation de J-ed et ne sert à rien d'autre.</p>

<h2>4. Ouvrir J-ed</h2>
<p>Dans le navigateur de l'autre ordinateur, tapez l'une de ces adresses. Si la première ne répond pas, essayez la
suivante : l'adresse en chiffres marche presque toujours.</p>
<ul>
$liste
</ul>
<p>Puis connectez-vous avec <b>votre</b> compte J-ed.</p>

<h2>5. Si ça ne marche pas</h2>
<ul>
<li><b>La page ne s'ouvre pas</b> : l'ordinateur J-ed est-il allumé, J-ed démarré, sur le même réseau ? Sur l'ordinateur
J-ed, lancez « Vérifier » dans l'assistant : il signale un réseau de type « public » ou une règle du pare-feu absente.</li>
<li><b>« Votre connexion n'est pas privée »</b> : le certificat n'est pas importé, ou le navigateur n'a pas été
redémarré.</li>
<li><b>L'adresse en chiffres ne marche plus</b> (box redémarrée) : sur l'ordinateur J-ed, assistant, Opérations de
maintenance, « Revenir au mode local », puis « Mettre à jour les adresses ».</li>
<li><b>Une page d'erreur d'un proxy, ou une attente sans fin</b>, alors que tout le reste est en ordre : le navigateur
de cet ordinateur passe par un proxy (réseau d'entreprise, d'école…), qui ne sait pas joindre les ordinateurs de votre
réseau. Ajoutez l'adresse de J-ed aux exceptions du proxy, par exemple <code>192.168.1.20;*.local</code> (l'adresse en
chiffres, puis les noms en .local) :
<ul>
<li>Windows : Paramètres, Réseau et Internet, Proxy, « Configuration manuelle du proxy » (bouton Configurer ou
Modifier, selon la version de Windows) ; zone des adresses pour lesquelles le proxy n'est pas utilisé (entrées
séparées par des points-virgules) ; puis Enregistrer ;</li>
<li>Ubuntu : Paramètres, Réseau, Proxy réseau, « Hôtes à ignorer » (entrées séparées par des virgules) ;</li>
<li>Firefox réglé à part : Paramètres, Général, Paramètres réseau, « Paramètres… », zone « Pas de proxy pour ».</li>
</ul>
Fermez puis rouvrez le navigateur.</li>
</ul>
<p class="note">Aide complète : dans J-ed, page d'aide « Montrer J-ed depuis un autre PC ».</p>
</body></html>
"@
    [System.IO.File]::WriteAllText($fichier, $html, (New-Object System.Text.UTF8Encoding($true)))
    return $fichier
}

function Get-LigneVisibleDockerJed {
    <# 2.0.4-rc3 (R2, recette du 07/12 ; idée de l'utilisateur) : pendant l'ouverture du réseau local, la sortie de
       Docker (téléchargement couche par couche, conteneurs et volumes un par un, lignes en double) va entière dans le
       journal ; à l'écran, un résumé. Renvoie la ligne à afficher, un résumé (une seule fois par sorte), ou $null.
       Toute autre ligne (erreur de Docker comprise) est affichée telle quelle. $Vu garde ce qui a déjà été résumé. #>
    param([string]$Ligne, [hashtable]$Vu)
    $t = "$Ligne".Trim()
    if ($t -match '^Image\s+(\S+)\s+Pulled$') { return "Image téléchargée : $($Matches[1])" }
    if ($t -match '^(Image\s+\S+\s+Pulling|[0-9a-f]{12}\s+(Pulling fs layer|Waiting|Downloading|Verifying Checksum|Download complete|Extracting|Pull complete|Already exists))') {
        if ($Vu.ContainsKey('telechargement')) { return $null }
        $Vu['telechargement'] = $true
        return 'Téléchargement d''une image Docker, une seule fois (détail dans le journal)…'
    }
    if ($t -match '^(Container|Volume|Network)\s+\S+\s+(Creating|Created|Recreate|Recreated|Starting|Started|Running|Stopping|Stopped|Removing|Removed|Waiting|Healthy)$') {
        if ($Vu.ContainsKey('conteneurs')) { return $null }
        $Vu['conteneurs'] = $true
        return 'Conteneurs de J-ed : création et démarrage (détail dans le journal)…'
    }
    return $Ligne
}

function New-JournalOperationJed([string]$Dossier, [string]$Prefixe, [string]$Titre) {
    <# 2.0.4-rc3 (R2, R10) : crée le journal « <Prefixe>-<date>.log » d'une opération dans $Dossier (UTF-8 avec BOM,
       lisible par le Bloc-notes) et renvoie son chemin, ou '' s'il ne peut pas être écrit (l'opération continue). #>
    if (-not $Dossier -or -not (Test-Path -LiteralPath $Dossier -PathType Container)) { return '' }
    $f = Join-CheminJed $Dossier ("$Prefixe-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
    try {
        [System.IO.File]::AppendAllText($f, "$Titre, $(Get-Date -Format 'dd/MM/yyyy HH:mm:ss')`r`n", (New-Object System.Text.UTF8Encoding($true)))
        return $f
    } catch { return '' }
}

function Start-ModeReseauJed {
    <# 2.0.4 (lot 2b) : tout le parcours « Montrer J-ed sur le réseau local », commun à la fenêtre et au menu :
       1. remet d'abord en mode local les installations de $Fermer (un seul port réseau) ;
       2. ouvre le mode réseau (Open-ModeReseauJed) avec l'adresse IP choisie ;
       3. crée la règle du pare-feu de Windows si elle manque (accord de Windows) ;
       4. pose le mode d'emploi HTML à côté du certificat ;
       5. rassemble les avertissements (réseau public, règle absente).
       Renvoie Ok, Niveau (ok, attention, erreur), Message, Adresses, Certificat, LisezMoi, Avis, Copie.
       2.0.4-rc2 (remarque de la recette du 07/12) : sous Linux, un fichier du Bureau d'Ubuntu ne se copie pas toujours
       directement vers un autre ordinateur ; le certificat et le mode d'emploi sont donc aussi copiés dans
       $DossierCopie (par défaut ~/J-ed, visible dans Fichiers ; seulement quand le Bureau est pris par défaut).
       2.0.4-rc3 (R2) : toute la sortie va dans le journal reseau-local-<date>.log du dossier de l'installation
       (champ Journal) ; $SurLigne n'en reçoit qu'un résumé (Get-LigneVisibleDockerJed). #>
    param($Installation, [string]$Nom, $Ip = $null, [int]$Port = 8443, [string]$DossierCertificat, $Fermer = @(),
          [scriptblock]$SurAttente, [scriptblock]$SurLigne, [scriptblock]$SurEtape, [string]$DossierCopie)
    $res = [pscustomobject]@{ Ok = $false; Niveau = 'erreur'; Message = ''; Adresses = @(); Certificat = ''; LisezMoi = ''; Avis = @(); Copie = ''; Journal = '' }
    # Noms de variables propres à cette fonction : le bloc ci-dessous est appelé plus bas dans la pile (Invoke-DockerJed),
    # où « $SurLigne » désigne ce bloc lui-même (portée dynamique de PowerShell).
    $reseauAffiche = $SurLigne
    $reseauVu = @{}
    $reseauJournal = New-JournalOperationJed $Installation.Dossier 'reseau-local' "Montrer J-ed sur le réseau local : « $($Installation.Nom) »"
    $reseauEncodage = New-Object System.Text.UTF8Encoding($true)
    $res.Journal = $reseauJournal
    $SurLigne = {
        param($l)
        if ($reseauJournal) { try { [System.IO.File]::AppendAllText($reseauJournal, "$l`r`n", $reseauEncodage) } catch { } }
        $visible = Get-LigneVisibleDockerJed $l $reseauVu
        if ($null -ne $visible -and $reseauAffiche) { & $reseauAffiche $visible }
    }
    foreach ($autre in @($Fermer | Where-Object { $_ })) {
        if ($SurEtape) { & $SurEtape "« $($autre.Nom) » revient au mode local…" }
        $c = Close-ModeReseauJed $autre -SurAttente $SurAttente -SurLigne $SurLigne
        if (-not $c.Ok) { $res.Message = "« $($autre.Nom) » n'a pas pu revenir au mode local : rien d'autre n'a été changé.`n$($c.Message)"; return $res }
        if ($SurLigne) { & $SurLigne $c.Message }
    }
    $ips = @()
    $cartes = @()
    if ($Ip) { $ips = @("$($Ip.Adresse)"); $cartes = @("$($Ip.Carte)") }
    if ($SurEtape) { & $SurEtape "Ouverture de « $($Installation.Nom) » au réseau local (une à deux minutes)…" }
    $o = Open-ModeReseauJed $Installation $Nom $ips $Port $DossierCertificat -SurAttente $SurAttente -SurLigne $SurLigne
    if (-not $o.Ok) {
        $res.Message = $o.Message
        if ($res.Journal) { $res.Message += "`nDétail complet (sortie de Docker) : $($res.Journal)" }
        return $res
    }
    $res.Adresses = $o.Adresses
    $res.Certificat = $o.Certificat
    $lignes = New-Object System.Collections.Generic.List[string]
    $lignes.Add("J-ed « $($Installation.Nom) » est ouvert au réseau local. Sur l'autre ordinateur, ouvrez :")
    foreach ($a in $o.Adresses) { $lignes.Add("   $a") }
    if ($SurEtape) { & $SurEtape 'Pare-feu…' }
    $pf = Set-PareFeuReseauJed $Port
    if ($pf.Message) { $lignes.Add($pf.Message) }
    if ($o.Certificat) {
        $res.LisezMoi = New-LisezMoiReseauJed -Certificat $o.Certificat -Adresses $o.Adresses -NomInstallation $Installation.Nom -Port $Port
        $lignes.Add("Sur le Bureau : le certificat à importer sur chaque autre ordinateur, et son mode d'emploi :")
        $lignes.Add("   $($o.Certificat)")
        $lignes.Add("   $($res.LisezMoi)")
        if ($script:SousLinux -and ($DossierCopie -or -not $DossierCertificat)) {
            if (-not $DossierCopie) { $DossierCopie = Join-CheminJed ([Environment]::GetFolderPath('UserProfile')) 'J-ed' }
            try {
                if (-not (Test-Path -LiteralPath $DossierCopie)) { New-Item -ItemType Directory -Path $DossierCopie -Force | Out-Null }
                Copy-Item -LiteralPath $o.Certificat -Destination $DossierCopie -Force -ErrorAction Stop
                Copy-Item -LiteralPath $res.LisezMoi -Destination $DossierCopie -Force -ErrorAction Stop
                $res.Copie = $DossierCopie
                $lignes.Add("Les mêmes fichiers sont aussi dans Fichiers → Dossier personnel → J-ed, d'où ils se copient")
                $lignes.Add("plus facilement vers un autre ordinateur ou une clé USB : $DossierCopie")
            } catch {
                $lignes.Add("(Copie dans $DossierCopie impossible : prenez les fichiers sur le Bureau.)")
            }
        }
    } else {
        $lignes.Add("Le certificat n'a pas pu être copié : relancez « Montrer J-ed sur le réseau local ».")
    }
    $lignes.Add('Chaque personne se connecte avec son propre compte J-ed.')
    # 2.0.4 (lot 2 bis) : rappel de la page des sessions (une seule session par compte par défaut).
    $lignes.Add('Chacun voit où son compte est connecté dans J-ed : menu à son nom, « Mes sessions ouvertes ».')
    # La règle du pare-feu est déjà traitée juste au-dessus (créée, ou message de refus) : pas de second avis.
    $res.Avis = @(Get-AvisReseauJed -Cartes $cartes -Port $Port -PareFeu ([pscustomobject]@{ Gere = $false; Presente = $false; Nom = '' }))
    foreach ($a in $res.Avis) { $lignes.Add("Attention : $a") }
    $res.Ok = $true
    $res.Niveau = 'ok'
    if ($res.Avis.Count -gt 0 -or -not $pf.Ok -or -not $o.Certificat) { $res.Niveau = 'attention' }
    if ($res.Journal) { $lignes.Add("Détail complet de l'opération (sortie de Docker) : $($res.Journal)") }
    $res.Message = $lignes -join "`n"
    return $res
}

function Stop-ModeReseauJed {
    <# 2.0.5 (R28, recette 2.0.4) : « Revenir au mode local » comme l'ouverture (R2) : toute la sortie de Docker va
       dans le journal reseau-local-<date>.log du dossier de l'installation ; $SurLigne n'en reçoit qu'un résumé.
       Renvoie le résultat de Close-ModeReseauJed (Ok, Message, CopieEnv) avec Journal ; le message dit où est le
       journal. #>
    param($Installation, [scriptblock]$SurAttente, [scriptblock]$SurLigne)
    # Noms propres à cette fonction : le bloc ci-dessous est appelé plus bas dans la pile (voir Start-ModeReseauJed).
    $retourAffiche = $SurLigne
    $retourVu = @{}
    $retourJournal = New-JournalOperationJed $Installation.Dossier 'reseau-local' "Revenir au mode local : « $($Installation.Nom) »"
    $retourEncodage = New-Object System.Text.UTF8Encoding($true)
    $SurLigne = {
        param($l)
        if ($retourJournal) { try { [System.IO.File]::AppendAllText($retourJournal, "$l`r`n", $retourEncodage) } catch { } }
        $visible = Get-LigneVisibleDockerJed $l $retourVu
        if ($null -ne $visible -and $retourAffiche) { & $retourAffiche $visible }
    }
    $c = Close-ModeReseauJed $Installation -SurAttente $SurAttente -SurLigne $SurLigne
    if ($retourJournal) {
        try { [System.IO.File]::AppendAllText($retourJournal, "$($c.Message)`r`n", $retourEncodage) } catch { }
        $c.Message += "`nDétail complet de l'opération (sortie de Docker) : $retourJournal"
    }
    $c | Add-Member -NotePropertyName Journal -NotePropertyValue $retourJournal -Force
    return $c
}

# --- IA locale : ajouter ou retirer (2.0.5, lot 3 ; R16, R19, R20, D6) ------------------------------------------
# Sur le modèle du réseau local : copie du .env, seule la ligne COMPOSE_PROFILES changée, J-ed relancé depuis le
# dossier EN SERVICE (celui que Docker désigne, R19), journal complet, résumé à l'écran, retour à la copie en cas
# d'échec. Retirer l'IA locale garde ses modèles (D6) : le ménage peut les enlever, ligne non cochée d'office.

function Test-IaLocaleJed([string]$Dossier) {
    <# Vrai si « ollama » figure dans la ligne COMPOSE_PROFILES du .env de ce dossier. #>
    if (-not $Dossier) { return $false }
    $f = Join-CheminJed $Dossier '.env'
    if (-not (Test-Path -LiteralPath $f)) { return $false }
    return (@("$((Read-EnvJed $f)['COMPOSE_PROFILES'])" -split ',' | ForEach-Object { $_.Trim() }) -contains 'ollama')
}

function Get-NomVolumeModelesJed([string]$Nom) {
    <# Volume Docker des modèles d'IA locale d'une installation (projet Compose $Nom). #>
    return "$($Nom)_ollama-models"
}

function Get-TailleVolumeJed([string]$Volume, [scriptblock]$SurAttente) {
    <# Taille d'un volume Docker (octets) d'après « docker system df --verbose » ; -2 s'il n'existe pas ; -1 si
       Docker ne répond pas. #>
    $df = Invoke-DockerJed '' @('system', 'df', '--verbose') -SurAttente $SurAttente
    if ($df.Code -ne 0) { return [int64]-1 }
    $lu = Read-DfDockerJed $df.Texte
    if (-not $lu.Volumes.ContainsKey($Volume)) { return [int64]-2 }
    return [int64]$lu.Volumes[$Volume]
}

function Get-DossierServiceJed {
    <# R19 : dossier en service d'une installation, celui que Docker désigne (étiquette working_dir de ses
       conteneurs) ; sans aucun conteneur, le dossier choisi. Ok = $false si Docker ne répond pas, ou si les
       conteneurs viennent de plusieurs dossiers (R20 : Melange, la liste de ces dossiers). #>
    param($Installation, [scriptblock]$SurAttente)
    $res = [pscustomobject]@{ Ok = $false; Dossier = ''; Melange = @(); Raison = ''; Conteneurs = 0 }
    $c = Get-DossiersConteneursJed $Installation.Nom -SurAttente $SurAttente
    if (-not $c.Ok) {
        $res.Raison = "Docker ne répond pas. Si l'ordinateur vient de démarrer, Docker peut mettre plusieurs minutes à être prêt : recommencez un peu plus tard."
        return $res
    }
    $res.Conteneurs = $c.Conteneurs
    if ($c.Dossiers.Count -gt 1) {
        $res.Melange = @($c.Dossiers)
        $res.Raison = "Les conteneurs de « $($Installation.Nom) » viennent de plusieurs dossiers (dossiers mélangés) :`n   " +
            ($c.Dossiers -join "`n   ") + "`nRemettez-les d'abord en ordre : choisissez cette installation dans la liste, l'assistant le propose."
        return $res
    }
    if ($c.Dossiers.Count -eq 1) { $res.Dossier = $c.Dossiers[0] } else { $res.Dossier = $Installation.Dossier }
    if (-not (Test-Path -LiteralPath (Join-CheminJed $res.Dossier '.env'))) {
        $res.Raison = "Le dossier en service (désigné par Docker) est introuvable ou n'a pas de fichier .env : $($res.Dossier)"
        return $res
    }
    $res.Ok = $true
    return $res
}

function Test-EnMarcheJed([string]$Dossier, [scriptblock]$SurAttente) {
    <# Vrai si au moins un service de l'installation de ce dossier tourne. #>
    $r = Invoke-DockerJed $Dossier @('compose', 'ps', '--services', '--status', 'running') -SurAttente $SurAttente
    return ($r.Code -eq 0 -and "$($r.Texte)".Trim().Length -gt 0)
}

function Set-IaLocaleJed {
    <# Ajoute ($Activer) ou retire l'IA locale d'une installation. Renvoie Ok, Niveau, Message, Journal, CopieEnv,
       Dossier (en service), Modeles (taille du volume des modèles après un retrait ; -2 : absent ; -1 : inconnue).
       Journal « ia-locale-<date>.log » dans le dossier en service ; $SurLigne n'en reçoit qu'un résumé. #>
    param($Installation, [bool]$Activer, [scriptblock]$SurAttente, [scriptblock]$SurLigne, [scriptblock]$SurEtape)
    $res = [pscustomobject]@{ Ok = $false; Niveau = 'erreur'; Message = ''; Journal = ''; CopieEnv = ''; Dossier = ''; Modeles = [int64]-1 }
    $s = Get-DossierServiceJed $Installation -SurAttente $SurAttente
    if (-not $s.Ok) { $res.Message = $s.Raison; return $res }
    $d = $s.Dossier
    $res.Dossier = $d
    $f = Join-CheminJed $d '.env'
    $quoi = 'retirer'
    if ($Activer) { $quoi = 'ajouter' }
    if ((Test-IaLocaleJed $d) -eq $Activer) {
        $res.Ok = $true
        $res.Niveau = 'ok'
        if ($Activer) { $res.Message = "L'IA locale fait déjà partie de « $($Installation.Nom) » : rien n'a été changé." }
        else { $res.Message = "L'IA locale ne fait pas partie de « $($Installation.Nom) » : rien n'a été changé." }
        return $res
    }
    $iaAffiche = $SurLigne
    $iaVu = @{}
    $iaJournal = New-JournalOperationJed $d 'ia-locale' "IA locale : $quoi, « $($Installation.Nom) »"
    $iaEncodage = New-Object System.Text.UTF8Encoding($true)
    $res.Journal = $iaJournal
    $SurLigne = {
        param($l)
        if ($iaJournal) { try { [System.IO.File]::AppendAllText($iaJournal, "$l`r`n", $iaEncodage) } catch { } }
        $visible = Get-LigneVisibleDockerJed $l $iaVu
        if ($null -ne $visible -and $iaAffiche) { & $iaAffiche $visible }
    }
    $avant = "$((Read-EnvJed $f)['COMPOSE_PROFILES'])"
    if ($Activer) { $apres = Get-ProfilsJed $avant -Ajouter 'ollama' } else { $apres = Get-ProfilsJed $avant -Retirer 'ollama' }
    $enMarche = Test-EnMarcheJed $d -SurAttente $SurAttente
    & $SurLigne "Dossier en service (désigné par Docker) : $d"
    & $SurLigne "COMPOSE_PROFILES : « $avant » → « $apres »"
    $res.CopieEnv = Set-LignesEnvJed $f ([ordered]@{ COMPOSE_PROFILES = $apres }) -Suffixe 'avant-ia-locale'
    & $SurLigne "Copie du fichier .env d'avant : $($res.CopieEnv)"
    $echec = ''
    if (-not $Activer) {
        if ($SurEtape) { & $SurEtape 'Arrêt de l''IA locale…' }
        # Le conteneur « ollama » est arrêté et retiré ; son volume (les modèles) est gardé (D6).
        $rm = Invoke-DockerJed $d @('compose', '--profile', 'ollama', 'rm', '-s', '-f', 'ollama') -SurAttente $SurAttente -SurLigne $SurLigne
        if ($rm.Code -ne 0) { $echec = "L'IA locale n'a pas pu être arrêtée." }
    }
    if (-not $echec -and $enMarche) {
        if ($SurEtape) {
            if ($Activer) { & $SurEtape 'Démarrage de l''IA locale (la première fois, Docker télécharge son image, plus d''un Go : plusieurs minutes)…' }
            else { & $SurEtape 'J-ed redémarre sans l''IA locale…' }
        }
        $up = Invoke-DockerJed $d @('compose', 'up', '-d') -SurAttente $SurAttente -SurLigne $SurLigne
        if ($up.Code -ne 0) { $echec = "J-ed n'a pas redémarré avec ce réglage." }
    }
    if ($echec) {
        # Retour à la copie : le .env redevient exactement celui d'avant, et J-ed est relancé comme avant.
        $remis = $false
        try { Copy-Item -LiteralPath $res.CopieEnv -Destination $f -Force -ErrorAction Stop; Protect-FichierSecretJed $f; $remis = $true } catch { }
        if ($remis -and $enMarche) { $null = Invoke-DockerJed $d @('compose', 'up', '-d') -SurAttente $SurAttente -SurLigne $SurLigne }
        $lignes = @($echec)
        if ($remis) { $lignes += "Le fichier .env a été remis comme avant (copie : $($res.CopieEnv))." }
        else { $lignes += "Le fichier .env n'a pas pu être remis comme avant : remettez vous-même la copie $($res.CopieEnv) à la place de .env." }
        if ($iaJournal) { $lignes += "Détail complet (sortie de Docker) : $iaJournal" }
        $res.Message = $lignes -join "`n"
        & $SurLigne $res.Message
        return $res
    }
    $lignes = New-Object System.Collections.Generic.List[string]
    $res.Ok = $true
    $res.Niveau = 'ok'
    if ($Activer) {
        $lignes.Add("L'IA locale fait maintenant partie de « $($Installation.Nom) ».")
        if ($enMarche) { $lignes.Add('Elle est démarrée.') }
        else { $lignes.Add('J-ed est arrêté : elle démarrera avec lui (« Démarrer »).') }
        $lignes.Add('Pour vous en servir : dans J-ed, Traduction → Moteurs locaux, section « IA locale », choisissez et téléchargez un modèle.')
        $lignes.Add('Un modèle moyen occupe environ 4 Go de mémoire pendant un résumé : sur un ordinateur modeste, prenez un petit modèle.')
    } else {
        $lignes.Add("L'IA locale ne fait plus partie de « $($Installation.Nom) » : J-ed fonctionne sans elle.")
        $res.Modeles = Get-TailleVolumeJed (Get-NomVolumeModelesJed $Installation.Nom) -SurAttente $SurAttente
        if ($res.Modeles -ge 0) {
            $lignes.Add("Ses modèles sont gardés ($(Format-TailleJed $res.Modeles)) : si vous remettez l'IA locale, elle les retrouve.")
            $lignes.Add('Pour libérer cette place : « Faire du ménage », ligne des modèles d''IA locale (à cocher vous-même).')
        }
    }
    $lignes.Add("Copie du fichier .env d'avant : $($res.CopieEnv)")
    & $SurLigne ($lignes -join "`n")
    if ($iaJournal) { $lignes.Add("Détail complet de l'opération (sortie de Docker) : $iaJournal") }
    $res.Message = $lignes -join "`n"
    return $res
}

function Get-InstallationMelangeeJed($Installations) {
    <# R20 : installation de la liste (en service) dont les conteneurs viennent aussi d'autres dossiers, ou $null. #>
    foreach ($i in @($Installations)) { if ($i -and $i.Valide -and @($i.Melange).Count -gt 0) { return $i } }
    return $null
}

function Repair-MelangeJed {
    <# R20 (recette 2.0.4) : un « docker compose up -d » lancé depuis un ancien dossier y rattache des conteneurs ;
       un conteneur non recréé (par exemple « ollama ») garde l'étiquette de son dossier d'origine. Remise en ordre
       depuis le dossier en service de $Installation : les conteneurs des services facultatifs que ce dossier
       n'utilise pas (IA locale, relais du réseau local) sont retirés (leurs volumes sont gardés), puis tous les
       conteneurs sont recréés depuis ce dossier (« up -d --force-recreate »). Données intactes. Journal
       « remise-en-ordre-<date>.log ». Renvoie Ok, Message, Journal. #>
    param($Installation, [scriptblock]$SurAttente, [scriptblock]$SurLigne)
    $res = [pscustomobject]@{ Ok = $false; Message = ''; Journal = '' }
    $d = $Installation.Dossier
    $ordreAffiche = $SurLigne
    $ordreVu = @{}
    $ordreJournal = New-JournalOperationJed $d 'remise-en-ordre' "Remise en ordre des conteneurs : « $($Installation.Nom) »"
    $ordreEncodage = New-Object System.Text.UTF8Encoding($true)
    $res.Journal = $ordreJournal
    $SurLigne = {
        param($l)
        if ($ordreJournal) { try { [System.IO.File]::AppendAllText($ordreJournal, "$l`r`n", $ordreEncodage) } catch { } }
        $visible = Get-LigneVisibleDockerJed $l $ordreVu
        if ($null -ne $visible -and $ordreAffiche) { & $ordreAffiche $visible }
    }
    & $SurLigne "Dossier en service : $d"
    $profils = @("$((Read-EnvJed (Join-CheminJed $d '.env'))['COMPOSE_PROFILES'])" -split ',' | ForEach-Object { $_.Trim() })
    foreach ($facultatif in @(@('ollama', 'ollama'), @('reseau', 'caddy'))) {
        if ($profils -contains $facultatif[0]) { continue }
        $null = Invoke-DockerJed $d @('compose', '--profile', $facultatif[0], 'rm', '-s', '-f', $facultatif[1]) -SurAttente $SurAttente -SurLigne $SurLigne
    }
    $up = Invoke-DockerJed $d @('compose', 'up', '-d', '--force-recreate') -SurAttente $SurAttente -SurLigne $SurLigne
    $apres = Get-DossiersConteneursJed $Installation.Nom -SurAttente $SurAttente
    $lignes = @()
    if ($up.Code -ne 0) {
        $lignes += "J-ed n'a pas redémarré depuis $d."
    } elseif ($apres.Ok -and $apres.Dossiers.Count -le 1) {
        $res.Ok = $true
        $lignes += "Remis en ordre : tous les conteneurs de « $($Installation.Nom) » viennent maintenant de $d. Données intactes."
    } else {
        $lignes += "Des conteneurs viennent encore d'un autre dossier : $(@($apres.Dossiers) -join ' ; ')."
    }
    & $SurLigne ($lignes -join "`n")
    if ($ordreJournal) { $lignes += "Détail complet (sortie de Docker) : $ordreJournal" }
    $res.Message = $lignes -join "`n"
    return $res
}

function Remove-ModelesIaJed {
    <# 2.0.5 (lot 3, D6) : efface le volume des modèles d'IA locale de l'installation $Nom, seulement si son dossier en
       service ($Dossier) n'utilise plus l'IA locale et si aucun conteneur ne s'en sert. Le seul effacement de volume
       de l'assistant : nom fixe (<nom>_ollama-models), jamais forcé. Renvoie Ok, Message. #>
    param([string]$Nom, [string]$Dossier, [scriptblock]$SurAttente)
    $res = [pscustomobject]@{ Ok = $false; Message = '' }
    $volume = Get-NomVolumeModelesJed $Nom
    if (-not $Nom -or (Test-IaLocaleJed $Dossier)) { $res.Message = 'l''IA locale fait de nouveau partie de cette installation : modèles gardés'; return $res }
    $ps = Invoke-DockerJed '' @('ps', '-a', '-q', '--filter', "volume=$volume") -SurAttente $SurAttente
    if ($ps.Code -ne 0) { $res.Message = 'Docker ne répond pas : modèles gardés'; return $res }
    if ("$($ps.Texte)".Trim()) { $res.Message = 'un conteneur se sert encore de ces modèles : gardés'; return $res }
    $r = Invoke-DockerJed '' @('volume', 'rm', $volume) -SurAttente $SurAttente
    $res.Ok = ($r.Code -eq 0)
    if (-not $res.Ok) { $res.Message = "$($r.Texte)".Trim() }
    return $res
}

function Get-CommandeRemiseEnOrdreJed([string]$Dossier) {
    <# R20 : la correction à la main, pour l'aide et les messages (une commande, depuis le dossier en service). #>
    return "docker compose --project-directory `"$Dossier`" -f `"$(Join-CheminJed $Dossier 'docker-compose.yml')`" up -d --force-recreate"
}

# --- Désinstaller (2.0.5, lot 4 ; D7, décisions de l'utilisateur du 09/12) --------------------------------------
# Toujours une dernière sauvegarde vérifiée, hors de Docker, d'abord (dossier de migration avec les clés secrètes, ou
# copie de la sauvegarde seulement : au choix de la personne). (a) « en gardant les données » : conteneurs retirés,
# raccourcis retirés, dossiers à la Corbeille, installation retirée de la liste, images inutilisées enlevées ; les
# volumes restent : on revient en arrière en remettant le dossier depuis la Corbeille (« Ajouter une installation… »,
# « Démarrer »). Une NOUVELLE installation du même nom reste refusée tant que ces données existent (isolation). (b) « tout effacer » : en plus, les volumes de CETTE installation (mot SUPPRIMER tapé ; nom de
# l'installation tapé aussi si elle est protégée). Une installation montrée sur le réseau local revient d'abord au
# mode local. Jamais : le dossier des sauvegardes, la dernière sauvegarde, les autres installations.

function Get-RaccourcisInstallationJed {
    <# Raccourcis « J-ed - <nom> » de cette installation qui existent (Windows : .url du Bureau et du menu Démarrer ;
       Linux : .desktop du menu Applications et du Bureau). $Dossiers : pour les essais. #>
    param($Installation, [string[]]$Dossiers)
    if (-not $Dossiers) {
        if ($script:SousLinux) { $Dossiers = @((Get-DossierApplicationsJed), (Get-DossierBureauLinuxJed)) }
        else { $Dossiers = @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs')) }
    }
    $noms = @((Get-NomRaccourciJed $Installation) + '.url')
    $noms += "j-ed-$("$($Installation.Nom)" -replace '[^A-Za-z0-9-]', '-').desktop"
    $trouves = New-Object System.Collections.Generic.List[string]
    foreach ($d in @($Dossiers | Where-Object { $_ })) {
        foreach ($n in $noms) {
            $f = Join-CheminJed $d $n
            if (Test-Path -LiteralPath $f -PathType Leaf) { $trouves.Add($f) }
        }
    }
    return ,$trouves.ToArray()
}

function Get-RaccourcisAssistantJed {
    <# Raccourcis « Assistant J-ed » qui existent, avec le dossier qu'ils lancent (Cible). Windows : .lnk (cible lue
       par WScript.Shell) ; Linux : .desktop (ligne Path=). $Dossiers : pour les essais. #>
    param([string[]]$Dossiers)
    if (-not $Dossiers) {
        if ($script:SousLinux) { $Dossiers = @((Get-DossierApplicationsJed), (Get-DossierBureauLinuxJed)) }
        else { $Dossiers = @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs')) }
    }
    $res = New-Object System.Collections.Generic.List[object]
    foreach ($d in @($Dossiers | Where-Object { $_ })) {
        $lnk = Join-CheminJed $d 'Assistant J-ed.lnk'
        if (Test-Path -LiteralPath $lnk -PathType Leaf) {
            $cible = ''
            try { $cible = Split-Path -Parent ((New-Object -ComObject WScript.Shell).CreateShortcut($lnk).TargetPath) } catch { }
            $res.Add([pscustomobject]@{ Fichier = $lnk; Cible = $cible })
        }
        $desktop = Join-CheminJed $d 'j-ed-assistant.desktop'
        if (Test-Path -LiteralPath $desktop -PathType Leaf) {
            $cible = ''
            foreach ($l in [System.IO.File]::ReadAllLines($desktop)) { if ($l -match '^Path=(.+)$') { $cible = $Matches[1].Trim() } }
            $res.Add([pscustomobject]@{ Fichier = $desktop; Cible = $cible })
        }
    }
    return ,$res.ToArray()
}

function Get-PlanDesinstallationJed {
    <# Ce que la désinstallation ferait, sans rien modifier. Renvoie Ok, Raison, Nom, Service (dossier en service),
       Dossiers (Dossier, Version, Taille, Garde : raison de le garder, '' s'il va à la Corbeille), Volumes (Nom,
       Taille), Raccourcis, Protegee, Reseau (montrée sur le réseau local), Autres (installations qui restent). #>
    param($Installation, $Installations, [scriptblock]$SurAttente, [string[]]$DossiersRaccourcis)
    $res = [pscustomobject]@{ Ok = $false; Raison = ''; Nom = $Installation.Nom; Service = ''; Dossiers = @(); Volumes = @()
        TailleVolumes = [int64]0; Raccourcis = @(); Protegee = $false; Reseau = $false; Autres = @(); Installation = $null }
    $valides = @($Installations | Where-Object { $_ -and $_.Valide })
    $nom = $Installation.Nom
    if (-not $nom) { $res.Raison = 'Installation sans nom de projet : rien ne peut être fait.'; return $res }
    $c = Get-DossiersConteneursJed $nom -SurAttente $SurAttente
    if (-not $c.Ok) {
        $res.Raison = "Docker ne répond pas : rien ne peut être fait. Si l'ordinateur vient de démarrer, Docker peut mettre plusieurs minutes à être prêt : recommencez un peu plus tard."
        return $res
    }
    if ($c.Dossiers.Count -gt 1) {
        $res.Raison = "Les conteneurs de « $nom » viennent de plusieurs dossiers (dossiers mélangés) : remettez-les d'abord en ordre (choisissez l'installation dans la liste, l'assistant le propose)."
        return $res
    }
    $res.Service = $Installation.Dossier
    if ($c.Dossiers.Count -eq 1) { $res.Service = $c.Dossiers[0] }
    $groupe = @($valides | Where-Object { $_.Nom -eq $nom })
    $connus = @{}
    foreach ($g in $groupe) { $connus[(Get-CleCheminJed $g.Dossier)] = $true }
    if (-not $connus.ContainsKey((Get-CleCheminJed $res.Service))) {
        $s = Get-InstallationJed $res.Service
        if ($s.Valide) { $groupe += $s; $connus[(Get-CleCheminJed $s.Dossier)] = $true }
    }
    # Comme le ménage : les dossiers voisins du dossier en service qui portent le même nom (anciennes versions).
    $parent = Split-Path -Parent $res.Service
    if ($parent -and (Test-Path -LiteralPath $parent -PathType Container)) {
        foreach ($v in @(Get-ChildItem -LiteralPath $parent -Directory -ErrorAction SilentlyContinue)) {
            if ($connus.ContainsKey((Get-CleCheminJed $v.FullName))) { continue }
            if (-not (Test-Path -LiteralPath (Join-CheminJed $v.FullName 'docker-compose.yml'))) { continue }
            $iv = Get-InstallationJed $v.FullName
            if ($iv.Valide -and $iv.Nom -eq $nom) { $groupe += $iv; $connus[(Get-CleCheminJed $iv.Dossier)] = $true }
        }
    }
    $res.Installation = @($groupe | Where-Object { (Get-CleCheminJed $_.Dossier) -eq (Get-CleCheminJed $res.Service) } | Select-Object -First 1)[0]
    if (-not $res.Installation) { $res.Installation = $Installation }
    $dossiers = New-Object System.Collections.Generic.List[object]
    foreach ($g in $groupe) {
        $garde = Test-DossierSansSauvegardeJed $g.Dossier $valides
        if (-not $garde) { $garde = Test-CorbeilleJed $g.Dossier }
        $dossiers.Add([pscustomobject]@{ Dossier = $g.Dossier; Version = $g.Version; Taille = (Get-TailleDossierJed $g.Dossier); Garde = $garde })
        if ($g.Protegee) { $res.Protegee = $true }
    }
    $res.Dossiers = $dossiers.ToArray()
    $vol = Get-VolumesProjetJed $nom -SurAttente $SurAttente
    if ($null -eq $vol) { $res.Raison = "Docker ne répond pas (volumes) : rien ne peut être fait."; return $res }
    $tailles = @{}
    $df = Invoke-DockerJed '' @('system', 'df', '--verbose') -SurAttente $SurAttente
    if ($df.Code -eq 0) { $tailles = (Read-DfDockerJed $df.Texte).Volumes }
    $volumes = New-Object System.Collections.Generic.List[object]
    foreach ($v in @($vol | Where-Object { "$_".StartsWith("$($nom)_") })) {
        $t = [int64]-1
        if ($tailles.ContainsKey($v)) { $t = [int64]$tailles[$v]; if ($t -gt 0) { $res.TailleVolumes += $t } }
        $volumes.Add([pscustomobject]@{ Nom = $v; Taille = $t })
    }
    $res.Volumes = $volumes.ToArray()
    $res.Raccourcis = Get-RaccourcisInstallationJed $res.Installation -Dossiers $DossiersRaccourcis
    $res.Reseau = [bool](Get-EtatReseauJed $res.Installation).Ouvert
    $res.Autres = @($valides | Where-Object { $_.Nom -ne $nom })
    $res.Ok = $true
    return $res
}

function Format-PlanDesinstallationJed($Plan) {
    <# Récapitulatif lisible du plan (fenêtre et menu), avant le choix entre (a) et (b). #>
    $l = New-Object System.Collections.Generic.List[string]
    $l.Add("Installation « $($Plan.Nom) » ; dossier en service : $($Plan.Service)")
    if ($Plan.Protegee) { $l.Add('ATTENTION : installation protégée (vos données réelles).') }
    if ($Plan.Reseau) { $l.Add('Elle est montrée sur le réseau local : elle reviendra d''abord au mode local.') }
    $l.Add('Toujours, et d''abord : une dernière sauvegarde vérifiée, copiée hors de Docker.')
    $l.Add('Dans les deux cas :')
    $l.Add('  - J-ed est arrêté, ses conteneurs retirés ;')
    foreach ($d in @($Plan.Dossiers)) {
        if ($d.Garde) { $l.Add("  - dossier GARDÉ ($($d.Garde)) : $($d.Dossier)") }
        else { $l.Add("  - à la Corbeille (récupérable) : $($d.Dossier) (J-ed $($d.Version), $(Format-TailleJed $d.Taille))") }
    }
    foreach ($r in @($Plan.Raccourcis)) { $l.Add("  - raccourci retiré : $r") }
    $l.Add('  - installation retirée de la liste ; images de J-ed de ses versions enlevées si plus rien ne s''en sert.')
    $l.Add("(a) En gardant les données : $(@($Plan.Volumes).Count) volume(s) gardé(s) dans Docker ($(Format-TailleJed $Plan.TailleVolumes)). Retour en arrière possible : remettre le dossier depuis la Corbeille, « Ajouter une installation… », puis « Démarrer ».")
    $l.Add('(b) Tout effacer : en plus, ces données sont effacées pour de bon :')
    foreach ($v in @($Plan.Volumes)) { $l.Add("  - $($v.Nom) ($(Format-TailleJed $v.Taille))") }
    $l.Add('Jamais touchés : le dossier des sauvegardes, la dernière sauvegarde, les autres installations.')
    return ,$l.ToArray()
}

function Test-DestinationSauvegardeFinaleJed([string]$Destination, $Plan) {
    <# La dernière sauvegarde ne doit pas aller dans un dossier qui part à la Corbeille. '' si la destination
       convient, sinon la raison. #>
    if (-not $Destination) { return 'Choisissez où mettre la dernière sauvegarde.' }
    if (-not (Test-Path -LiteralPath $Destination -PathType Container)) { return "Dossier introuvable : $Destination" }
    $cle = Get-CleCheminJed $Destination
    foreach ($d in @($Plan.Dossiers)) {
        $k = Get-CleCheminJed $d.Dossier
        if ($cle -eq $k -or $cle.StartsWith($k + [System.IO.Path]::DirectorySeparatorChar)) {
            return "Ce dossier est dans l'installation qui va être désinstallée ($($d.Dossier)) : choisissez-en un autre (clé USB, disque externe, dossier des sauvegardes…)."
        }
    }
    return ''
}

function Save-SauvegardeFinaleJed {
    <# Dernière sauvegarde avant la désinstallation, au choix de la personne : -Migration (dossier de migration :
       sauvegarde vérifiée et les deux clés secrètes, mot de passe proposé ; Export-InstallationJed), sinon copie de
       la sauvegarde seulement (vérifiée, empreinte de la copie contrôlée). Renvoie Ok, Chemin, Message. #>
    param($Installation, [string]$Destination, [switch]$Migration, [string]$MotDePasse = '', [scriptblock]$SurAttente,
          [scriptblock]$SurLigne, [scriptblock]$SurEtape)
    $res = [pscustomobject]@{ Ok = $false; Chemin = ''; Message = '' }
    if ($Migration) {
        $x = Export-InstallationJed -Installation $Installation -Destination $Destination -MotDePasse $MotDePasse `
            -SurAttente $SurAttente -SurLigne $SurLigne -SurEtape $SurEtape
        $res.Ok = [bool]$x.Ok
        $res.Chemin = $x.Dossier
        $res.Message = $x.Message
        return $res
    }
    if ($SurEtape) { & $SurEtape 'Dernière sauvegarde (vérifiée)…' }
    $s = Invoke-SauvegardeJed $Installation -SurAttente $SurAttente -SurLigne $SurLigne
    if (-not $s.Ok) { $res.Message = $s.Message; return $res }
    $copie = Join-CheminJed $Destination (Split-Path -Leaf $s.Fichier)
    if ($s.Copie -and (Get-CleCheminJed $s.Copie) -ne (Get-CleCheminJed $copie)) {
        Copy-Item -LiteralPath $s.Copie -Destination $copie -Force
    } elseif (-not $s.Copie) {
        $cp = Invoke-DockerJed $Installation.Dossier @('compose', 'cp', "web:$($s.Fichier)", $copie) -SurAttente $SurAttente
        if ($cp.Code -ne 0) { $res.Message = "Sauvegarde faite, mais sa copie dans $Destination a échoué.`n$($cp.Texte)"; return $res }
    }
    $sha = Invoke-DockerJed $Installation.Dossier @('compose', 'exec', '-T', 'web', 'sha256sum', $s.Fichier) -SurAttente $SurAttente
    if (-not (Test-Path -LiteralPath $copie) -or $sha.Code -ne 0 -or
        (($sha.Texte -split '\s+')[0]).ToLowerInvariant() -ne (Get-FileHash -LiteralPath $copie -Algorithm SHA256).Hash.ToLowerInvariant()) {
        $res.Message = "La copie de la dernière sauvegarde ($copie) ne correspond pas à l'original : rien d'autre n'est fait."
        return $res
    }
    $res.Ok = $true
    $res.Chemin = $copie
    $res.Message = "Dernière sauvegarde vérifiée : $copie"
    return $res
}

function Remove-VolumesInstallationJed {
    <# 2.0.5 (lot 4, D7 : accord explicite de l'utilisateur du 08/12) : « Tout effacer » efface les volumes de
       l'installation $Nom, et seulement eux : volumes portant l'étiquette de ce projet ET dont le nom commence par
       « <nom>_ », sans forcer, aucun conteneur ne s'en servant. Renvoie Ok, Faits, Gardes (raisons). #>
    param([string]$Nom, [scriptblock]$SurAttente)
    $res = [pscustomobject]@{ Ok = $false; Faits = @(); Gardes = @() }
    if (-not $Nom -or $Nom -notmatch '^[a-z0-9][a-z0-9_-]*$') { $res.Gardes = @('nom d''installation incorrect'); return $res }
    $vol = Get-VolumesProjetJed $Nom -SurAttente $SurAttente
    if ($null -eq $vol) { $res.Gardes = @('Docker ne répond pas'); return $res }
    $faits = New-Object System.Collections.Generic.List[string]
    $gardes = New-Object System.Collections.Generic.List[string]
    foreach ($v in @($vol | Where-Object { "$_".StartsWith("$($Nom)_") })) {
        $ps = Invoke-DockerJed '' @('ps', '-a', '-q', '--filter', "volume=$v") -SurAttente $SurAttente
        if ($ps.Code -ne 0 -or "$($ps.Texte)".Trim()) { $gardes.Add("$v : un conteneur s'en sert encore"); continue }
        $r = Invoke-DockerJed '' @('volume', 'rm', $v) -SurAttente $SurAttente
        if ($r.Code -eq 0) { $faits.Add($v) } else { $gardes.Add("$v : $("$($r.Texte)".Trim())") }
    }
    $res.Faits = $faits.ToArray()
    $res.Gardes = $gardes.ToArray()
    $res.Ok = ($gardes.Count -eq 0)
    return $res
}

function Invoke-DesinstallationJed {
    <# Désinstalle d'après $Plan (Get-PlanDesinstallationJed), une fois la dernière sauvegarde faite ($Sauvegarde :
       son chemin, obligatoire). Ordre : retour au mode local s'il le faut ; conteneurs et réseau retirés (jamais
       « down ») ; avec -ToutEffacer, volumes de cette installation ; images de J-ed que plus rien n'utilise ;
       raccourcis ; dossiers à la Corbeille et liste. Journal « desinstallation-<date>.log » dans $DossierJournal.
       Renvoie Ok, Lignes, Journal, Gardes. #>
    param($Plan, [string]$Sauvegarde, [switch]$ToutEffacer, [string]$DossierJournal, [string]$FichierListe = (Get-FichierListeJed),
          [string[]]$DossiersRaccourcis, [scriptblock]$SurLigne, [scriptblock]$SurAttente, [scriptblock]$SurEtape)
    $res = [pscustomobject]@{ Ok = $false; Lignes = @(); Journal = ''; Gardes = @() }
    if (-not $Plan -or -not $Plan.Ok) { $res.Lignes = @('Rien n''a été fait : le récapitulatif n''a pas pu être établi.'); return $res }
    if (-not $Sauvegarde -or -not (Test-Path -LiteralPath $Sauvegarde)) {
        $res.Lignes = @('Rien n''a été fait : la dernière sauvegarde est introuvable.')
        return $res
    }
    $desAffiche = $SurLigne
    $desVu = @{}
    $desJournal = New-JournalOperationJed $DossierJournal 'desinstallation' "Désinstaller « $($Plan.Nom) »"
    $desEncodage = New-Object System.Text.UTF8Encoding($true)
    $res.Journal = $desJournal
    $lignes = New-Object System.Collections.Generic.List[string]
    $gardes = New-Object System.Collections.Generic.List[string]
    $SurLigne = {
        param($l)
        if ($desJournal) { try { [System.IO.File]::AppendAllText($desJournal, "$l`r`n", $desEncodage) } catch { } }
        $visible = Get-LigneVisibleDockerJed $l $desVu
        if ($null -ne $visible -and $desAffiche) { & $desAffiche $visible }
    }
    $noter = { param([string]$t) $lignes.Add($t); & $SurLigne $t }
    $nom = $Plan.Nom
    & $noter "Dernière sauvegarde : $Sauvegarde"
    if ($ToutEffacer) { & $noter 'Mode : tout effacer (données de cette installation comprises).' }
    else { & $noter 'Mode : en gardant les données (volumes de Docker gardés).' }
    # 1. Réseau local (décision du 09/12 : retour au mode local fait d'abord, sans question).
    if ($Plan.Reseau) {
        if ($SurEtape) { & $SurEtape 'Retour au mode local…' }
        $c = Close-ModeReseauJed $Plan.Installation -SurAttente $SurAttente -SurLigne $SurLigne
        if (-not $c.Ok) {
            & $noter "Le retour au mode local a échoué : rien d'autre n'est fait.`n$($c.Message)"
            $res.Lignes = $lignes.ToArray()
            return $res
        }
        & $noter 'Revenue au mode local.'
    }
    # 2. Conteneurs (même arrêtés) et réseau du projet. Si un conteneur reste, on s'arrête là.
    if ($SurEtape) { & $SurEtape 'Arrêt de J-ed et retrait de ses conteneurs…' }
    $ids = Invoke-DockerJed '' @('ps', '-a', '-q', '--filter', "label=com.docker.compose.project=$nom") -SurAttente $SurAttente
    $liste = @("$($ids.Texte)" -split "`r?`n" | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim() })
    if ($ids.Code -ne 0) { & $noter 'Docker ne répond pas : rien d''autre n''est fait.'; $res.Lignes = $lignes.ToArray(); return $res }
    if ($liste.Count) {
        $null = Invoke-DockerJed '' (@('rm', '-f') + $liste) -SurAttente $SurAttente -SurLigne $SurLigne
        $reste = Invoke-DockerJed '' @('ps', '-a', '-q', '--filter', "label=com.docker.compose.project=$nom") -SurAttente $SurAttente
        if ($reste.Code -ne 0 -or "$($reste.Texte)".Trim()) {
            & $noter 'Des conteneurs de J-ed n''ont pas pu être retirés : rien d''autre n''est fait (dossiers et données gardés).'
            $res.Lignes = $lignes.ToArray()
            return $res
        }
    }
    & $noter "Conteneurs retirés ($($liste.Count))."
    $reseaux = Invoke-DockerJed '' @('network', 'ls', '-q', '--filter', "label=com.docker.compose.project=$nom") -SurAttente $SurAttente
    foreach ($r in @("$($reseaux.Texte)" -split "`r?`n" | Where-Object { $_.Trim() })) {
        $null = Invoke-DockerJed '' @('network', 'rm', $r.Trim()) -SurAttente $SurAttente
    }
    # 3. Données (seulement « tout effacer »).
    if ($ToutEffacer) {
        if ($SurEtape) { & $SurEtape 'Effacement des données de cette installation…' }
        $v = Remove-VolumesInstallationJed $nom -SurAttente $SurAttente
        foreach ($f in $v.Faits) { & $noter "Données effacées : $f" }
        foreach ($g in $v.Gardes) { $gardes.Add($g); & $noter "PAS EFFACÉ : $g" }
    }
    # 4. Images de J-ed des versions de cette installation que plus aucun conteneur n'utilise, sauf celles d'une
    #    version d'une autre installation de la liste (elle en a besoin pour redémarrer sans reconstruire).
    $versions = @{}
    foreach ($a in @($Plan.Autres)) { if ($a.Version) { $versions["$($a.Version)"] = $true } }
    $siennes = @{}
    foreach ($d in @($Plan.Dossiers)) { if ($d.Version) { $siennes["$($d.Version)"] = $true } }
    $utilisees = @{}
    $ps = Invoke-DockerJed '' @('ps', '-a', '--format', '{{.Image}}') -SurAttente $SurAttente
    $img = Invoke-DockerJed '' @('image', 'ls', '--format', '{{.Repository}}|{{.Tag}}|{{.Size}}') -SurAttente $SurAttente
    if ($ps.Code -eq 0 -and $img.Code -eq 0) {
        foreach ($l in ("$($ps.Texte)" -split "`r?`n")) { if ($l.Trim()) { $utilisees[$l.Trim()] = $true } }
        foreach ($ligne in ("$($img.Texte)" -split "`r?`n")) {
            $m = @($ligne.Trim() -split '\|')
            if ($m.Count -lt 3 -or $m[0] -notmatch '^japon-explorateur' -or $m[1] -eq '<none>') { continue }
            $image = "$($m[0]):$($m[1])"
            $versionImage = ($m[1] -replace '-avant-maj.*$', '')
            if (-not $siennes.ContainsKey($versionImage) -or $utilisees.ContainsKey($image) -or $versions.ContainsKey($versionImage)) { continue }
            $r = Invoke-DockerJed '' @('image', 'rm', $image) -SurAttente $SurAttente
            if ($r.Code -eq 0) { & $noter "Image enlevée : $image" }
        }
    }
    # 5. Raccourcis de cette installation ; « Assistant J-ed » seulement s'il lance un dossier qui part.
    $partent = @{}
    foreach ($d in @($Plan.Dossiers | Where-Object { -not $_.Garde })) { $partent[(Get-CleCheminJed $d.Dossier)] = $true }
    foreach ($f in @($Plan.Raccourcis)) {
        try { Remove-Item -LiteralPath $f -Force -ErrorAction Stop; & $noter "Raccourci retiré : $f" } catch { & $noter "Raccourci gardé ($f) : $($_.Exception.Message)" }
    }
    $assistantRetire = $false
    $assistants = Get-RaccourcisAssistantJed -Dossiers $DossiersRaccourcis   # « ,tableau » : pas de @() autour
    foreach ($a in $assistants) {
        if (-not $a.Cible -or -not $partent.ContainsKey((Get-CleCheminJed $a.Cible))) { continue }
        try { Remove-Item -LiteralPath $a.Fichier -Force -ErrorAction Stop; $assistantRetire = $true; & $noter "Raccourci retiré : $($a.Fichier)" } catch { }
    }
    if ($assistantRetire -and @($Plan.Autres).Count) {
        & $noter 'Le raccourci « Assistant J-ed » lançait cette installation : recréez-le depuis une autre (« Créer les raccourcis »).'
    }
    # 6. Dossiers à la Corbeille (jamais effacés pour de bon), puis liste de l'assistant.
    if ($SurEtape) { & $SurEtape 'Dossiers de l''installation à la Corbeille…' }
    $ailleurs = Split-Path -Parent $DossierJournal
    if (-not $ailleurs) { $ailleurs = [Environment]::GetFolderPath('UserProfile') }
    try { Set-Location -LiteralPath $ailleurs; [Environment]::CurrentDirectory = $ailleurs } catch { }
    foreach ($d in @($Plan.Dossiers)) {
        if ($d.Garde) { $gardes.Add("$($d.Dossier) : $($d.Garde)"); & $noter "Dossier gardé ($($d.Garde)) : $($d.Dossier)"; continue }
        $c = Send-CorbeilleJed $d.Dossier
        if ($c.Ok) {
            Remove-InstallationListeJed $FichierListe $d.Dossier
            & $noter "Dossier envoyé à la Corbeille : $($d.Dossier)"
        } else {
            $gardes.Add("$($d.Dossier) : $($c.Message)")
            & $noter "Dossier gardé ($($c.Message)) : $($d.Dossier)"
        }
    }
    if (-not $ToutEffacer -and @($Plan.Volumes).Count) {
        & $noter "Données gardées dans Docker ($(@($Plan.Volumes).Count) volume(s)). Pour revenir en arrière : remettez le dossier depuis la Corbeille, « Ajouter une installation… », puis « Démarrer »."
    }
    & $noter "Sauvegardes : non touchées. Dernière sauvegarde : $Sauvegarde"
    $res.Gardes = $gardes.ToArray()
    $res.Ok = ($gardes.Count -eq 0)
    $res.Lignes = $lignes.ToArray()
    return $res
}

# --- Démarrer avec l'ordinateur (2.0.5, lot 3 ; D5) ---------------------------------------------------------------
# L'assistant dit seulement si c'est réglé (lecture seule) ; il ne change pas les réglages de Docker Desktop.

function Get-DemarrageDockerDesktopJed([string]$DossierReglages = '') {
    <# Docker Desktop démarre-t-il avec la session Windows ? $true, $false, ou $null (réglage introuvable). Lit
       %APPDATA%\Docker\settings-store.json (versions récentes), sinon settings.json (anciennes) : clé AutoStart. #>
    if (-not $DossierReglages) {
        if (-not $env:APPDATA) { return $null }
        $DossierReglages = Join-CheminJed $env:APPDATA 'Docker'
    }
    foreach ($nom in @('settings-store.json', 'settings.json')) {
        $f = Join-CheminJed $DossierReglages $nom
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { continue }
        try { $json = [System.IO.File]::ReadAllText($f) | ConvertFrom-Json } catch { continue }
        foreach ($cle in @('AutoStart', 'autoStart')) {
            $p = $json.PSObject.Properties[$cle]
            if ($p -and $p.Value -is [bool]) { return [bool]$p.Value }
        }
    }
    return $null
}

function Get-DemarrageDockerLinuxJed {
    <# Docker Engine démarre-t-il avec l'ordinateur (systemctl is-enabled docker) ? $true, $false, ou $null. #>
    if (-not (Get-Command systemctl -ErrorAction SilentlyContinue)) { return $null }
    $ErrorActionPreference = 'Continue'   # voir Invoke-DockerJed (Windows PowerShell 5.1)
    $t = "$(& systemctl is-enabled docker 2>$null)".Trim()
    if ($t -eq 'enabled') { return $true }
    if ($t -in @('disabled', 'masked')) { return $false }
    return $null
}

function Test-DockerDemarreJed {
    <# 'pret' si Docker répond ; 'demarre' s'il est en train de démarrer (Windows : Docker Desktop est lancé ; Linux :
       service docker « activating ») ; sinon 'arrete' ; 'absent' sans commande docker. #>
    param([scriptblock]$SurAttente)
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { return 'absent' }
    $info = Invoke-DockerJed '' @('info') -SurAttente $SurAttente
    if ($info.Code -eq 0) { return 'pret' }
    if ($info.Texte -match '(?i)permission denied') { return 'arrete' }
    if ($script:SousLinux) {
        if (Get-Command systemctl -ErrorAction SilentlyContinue) {
            $ErrorActionPreference = 'Continue'
            $t = "$(& systemctl is-active docker 2>$null)".Trim()
            if ($t -in @('activating', 'reloading')) { return 'demarre' }
        }
        return 'arrete'
    }
    if (Get-Process -Name 'Docker Desktop', 'com.docker.backend' -ErrorAction SilentlyContinue) { return 'demarre' }
    return 'arrete'
}

function Wait-DockerJed {
    <# D5 (remarque de l'utilisateur : le démarrage de Docker peut être long) : attend que Docker réponde, au plus
       $Secondes, tant qu'il est en train de démarrer. Renvoie l'état final (Test-DockerDemarreJed). $SurAttente est
       appelé souvent (la fenêtre reste vivante) ; $SurEtape reçoit le temps écoulé. #>
    param([int]$Secondes = 300, [scriptblock]$SurAttente, [scriptblock]$SurEtape)
    $debut = [DateTime]::Now
    while ($true) {
        $etat = Test-DockerDemarreJed -SurAttente $SurAttente
        if ($etat -ne 'demarre') { return $etat }
        $ecoule = [int]([DateTime]::Now - $debut).TotalSeconds
        if ($ecoule -ge $Secondes) { return $etat }
        if ($SurEtape) { & $SurEtape "Docker démarre… ($ecoule s ; après l'allumage, cela peut prendre plusieurs minutes)" }
        for ($k = 0; $k -lt 20; $k++) {
            Start-Sleep -Milliseconds 250
            if ($SurAttente) { & $SurAttente }
        }
    }
}

# --- Clés d'API après une restauration (2.0.4, lot 1) ----------------------------------------------------

function Get-CleChiffrementJed([string]$Dossier) {
    <# Valeur de AI_KEYS_ENCRYPTION_KEY dans le .env d'une installation, ou ''. Usage interne : jamais affichée ni
       journalisée (elle protège les clés d'API des utilisateurs). #>
    $f = Join-CheminJed $Dossier '.env'
    if (-not $Dossier -or -not (Test-Path -LiteralPath $f)) { return '' }
    return "$((Read-EnvJed $f)['AI_KEYS_ENCRYPTION_KEY'])"
}

function Get-BilanClesRestaurationJed([string]$Texte) {
    <# Repère « JED-CLES total=N illisibles=M » écrit par restore_backup (J-ed 2.0.4 ou plus récent), ou $null. #>
    if ($Texte -match 'JED-CLES total=(\d+) illisibles=(\d+)') {
        return [pscustomobject]@{ Total = [int]$Matches[1]; Illisibles = [int]$Matches[2] }
    }
    return $null
}

function Find-CleOrigineJed {
    <# Parmi les autres installations de l'ordinateur, celle dont la clé de chiffrement relit TOUTES les clés d'API de
       l'installation $Cible (qui vient d'être restaurée) ; $null si aucune. Les clés essayées partent par l'entrée
       standard de la commande J-ed « essayer_cle_chiffrement » : jamais en argument, jamais affichées. #>
    param($Cible, $Installations, [scriptblock]$SurAttente)
    $propre = Get-CleChiffrementJed $Cible.Dossier
    $candidates = New-Object System.Collections.Generic.List[object]
    $vues = @{}
    foreach ($i in @($Installations)) {
        if (-not $i -or -not $i.Valide) { continue }
        if ((Get-CleCheminJed $i.Dossier) -eq (Get-CleCheminJed $Cible.Dossier)) { continue }
        $cle = Get-CleChiffrementJed $i.Dossier
        if (-not $cle -or $cle -eq $propre -or $vues.ContainsKey($cle)) { continue }
        $vues[$cle] = $true
        $candidates.Add([pscustomobject]@{ Installation = $i; Cle = $cle })
    }
    if ($candidates.Count -eq 0) { return $null }
    $moteur = Get-Command docker -ErrorAction SilentlyContinue
    if (-not $moteur) { return $null }
    $entree = (@($candidates | ForEach-Object { $_.Cle }) -join "`n") + "`n"
    $r = Invoke-ScriptJed -Moteur $moteur.Source -Dossier $Cible.Dossier -Entree $entree -SurAttente $SurAttente `
        -Arguments @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'essayer_cle_chiffrement')
    if ($r.Code -ne 0) { return $null }
    foreach ($l in @($r.Lignes)) {
        if ($l -match '^JED-CLE-CANDIDATE (\d+) (\d+) (\d+)\s*$') {
            $rang = [int]$Matches[1]; $lisibles = [int]$Matches[2]; $total = [int]$Matches[3]
            if ($total -gt 0 -and $lisibles -eq $total -and $rang -lt $candidates.Count) { return $candidates[$rang].Installation }
        }
    }
    return $null
}

function Set-CleChiffrementEnvJed {
    <# 2.0.4 : écrit AI_KEYS_ENCRYPTION_KEY dans le .env (l'ancienne ligne est remplacée, tout le reste est gardé tel
       quel, encodage et fins de ligne compris), après une copie « .env.avant-cle-AAAAMMJJ-HHMMSS » à côté de lui.
       Renvoie le chemin de la copie. #>
    param([string]$Fichier, [string]$Cle)
    if ($Cle -notmatch '^[A-Za-z0-9_-]{43}=$') { throw 'Clé de chiffrement incorrecte (44 caractères attendus).' }
    $octets = [System.IO.File]::ReadAllBytes($Fichier)
    $bom = ($octets.Length -ge 3 -and $octets[0] -eq 0xEF -and $octets[1] -eq 0xBB -and $octets[2] -eq 0xBF)
    $texte = [System.Text.Encoding]::UTF8.GetString($octets)
    if ($bom) { $texte = $texte.Substring(1) }
    $fin = "`n"
    if ($texte -match "`r`n") { $fin = "`r`n" }
    $lignes = New-Object System.Collections.Generic.List[string]
    $remplacee = $false
    foreach ($l in ($texte -split "`r?`n")) {
        if ($l -match '^\s*AI_KEYS_ENCRYPTION_KEY\s*=') {
            if (-not $remplacee) { $lignes.Add("AI_KEYS_ENCRYPTION_KEY=$Cle"); $remplacee = $true }
            continue
        }
        $lignes.Add($l)
    }
    while ($lignes.Count -gt 0 -and $lignes[$lignes.Count - 1] -eq '') { $lignes.RemoveAt($lignes.Count - 1) }
    if (-not $remplacee) {
        $lignes.Add('')
        $lignes.Add("# Clé de chiffrement des clés d'API, reprise de l'installation d'origine (assistant J-ed).")
        $lignes.Add("AI_KEYS_ENCRYPTION_KEY=$Cle")
    }
    $nouveau = ($lignes -join $fin) + $fin
    $copie = "$Fichier.avant-cle-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item -LiteralPath $Fichier -Destination $copie
    $encodage = New-Object System.Text.UTF8Encoding($bom)
    [System.IO.File]::WriteAllText($Fichier, $nouveau, $encodage)
    Protect-FichierSecretJed $copie
    Protect-FichierSecretJed $Fichier
    return $copie
}

function Get-MessageClesRestaurationJed($Bilan, [string]$Reprise) {
    <# 2.0.4 : phrase de fin de restauration sur les clés d'API ('' s'il n'y a rien à dire). #>
    if (-not $Bilan -or $Bilan.Total -eq 0) { return '' }
    if ($Reprise) {
        return ("Clés d'API : la clé de chiffrement de « $Reprise » a été reprise ; les $($Bilan.Total) clé(s) d'API " +
            "de la sauvegarde restent utilisables (rien à ressaisir).")
    }
    if ($Bilan.Illisibles -eq 0) { return "Clés d'API : les $($Bilan.Total) clé(s) de la sauvegarde sont lisibles ici (rien à ressaisir)." }
    return ("Clés d'API : $($Bilan.Illisibles) clé(s) sur $($Bilan.Total) ne sont pas lisibles ici. Elles seront " +
        "marquées « à ressaisir » au redémarrage, et chaque utilisateur concerné sera prévenu dans J-ed. Pour les garder " +
        "sans les ressaisir : recopiez la ligne AI_KEYS_ENCRYPTION_KEY de l'ancienne installation dans le fichier .env " +
        "de celle-ci, puis « Arrêter » et « Démarrer ».")
}

# --- Restaurer une sauvegarde ----------------------------------------------------------------------------

function Read-ManifesteSauvegardeJed([string]$Fichier) {
    <# 2.0.4 (lot 3) : manifeste (manifest.json) d'une sauvegarde .tar, lu sans rien décompresser ni démarrer
       (lecture des en-têtes du format tar, en sautant les gros éléments). $null si illisible. #>
    if (-not (Test-Path -LiteralPath $Fichier -PathType Leaf)) { return $null }
    $fs = $null
    try {
        $fs = [System.IO.File]::OpenRead($Fichier)
        $entete = New-Object byte[] 512
        for ($n = 0; $n -lt 64; $n++) {
            if ($fs.Read($entete, 0, 512) -ne 512) { return $null }
            $nom = [System.Text.Encoding]::ASCII.GetString($entete, 0, 100).Trim([char]0)
            if (-not $nom) { return $null }
            [long]$taille = 0
            if (($entete[124] -band 0x80) -ne 0) {
                for ($i = 125; $i -lt 136; $i++) { $taille = ($taille * 256) + $entete[$i] }
            } else {
                $t = [System.Text.Encoding]::ASCII.GetString($entete, 124, 12).Trim([char]0, ' ')
                if ($t) { $taille = [Convert]::ToInt64($t, 8) }
            }
            # Type d'élément : seul un fichier ordinaire compte (pas un en-tête « pax » ou GNU, qui peut porter le
            # même nom, par exemple « PaxHeaders.0/manifest.json » avec le tar de Linux).
            $type = [char]$entete[156]
            if (($type -eq '0' -or $type -eq [char]0) -and ($nom -eq 'manifest.json' -or $nom.EndsWith('/manifest.json'))) {
                if ($taille -le 0 -or $taille -gt 1MB) { return $null }
                $donnees = New-Object byte[] $taille
                $lu = 0
                while ($lu -lt $taille) {
                    $k = $fs.Read($donnees, $lu, [int]($taille - $lu))
                    if ($k -le 0) { return $null }
                    $lu += $k
                }
                return ([System.Text.Encoding]::UTF8.GetString($donnees) | ConvertFrom-Json)
            }
            [void]$fs.Seek([long]([Math]::Ceiling($taille / 512.0) * 512), [System.IO.SeekOrigin]::Current)
        }
    } catch { return $null } finally { if ($fs) { $fs.Dispose() } }
    return $null
}

function Format-DateLocaleJed($Valeur) {
    <# 2.0.4-rc3 (R11, recette du 07/12) : une date de manifeste en heure de l'ordinateur, « 07/12/2026 à 16:33 ».
       PowerShell 7 (Linux) lit les dates des fichiers JSON comme des [datetime] : une date en « Z » devient une heure
       UTC, dont la nature se perd si on la remet en texte ; d'où une origine affichée une heure trop tôt en hiver.
       Windows PowerShell 5.1 garde du texte. Les deux cas sont traités ici. Renvoie '' si la date est illisible. #>
    try {
        if ($Valeur -is [datetime]) { $d = [DateTimeOffset]$Valeur }
        else { $d = [DateTimeOffset]::Parse("$Valeur", [Globalization.CultureInfo]::InvariantCulture) }
        return $d.ToLocalTime().ToString('dd/MM/yyyy à HH:mm')
    } catch { return '' }
}

function Get-OrigineSauvegardeJed([string]$Fichier) {
    <# 2.0.4 (lot 3, décision du 01/12) : d'où vient une sauvegarde, lu dans son manifeste (aussi pour les anciennes
       sauvegardes, dont le nom ne le dit pas). Version, Systeme (windows, linux ou ''), Installation, Date, Texte
       (« faite par J-ed 2.0.2 sous Windows le 03/12/2026 à 06:10 (installation « jed »)… »). #>
    $m = Read-ManifesteSauvegardeJed $Fichier
    $r = [pscustomobject]@{ Lu = $false; Version = ''; Systeme = ''; Installation = ''; Date = ''; Texte = '' }
    if ($null -eq $m) {
        $r.Texte = 'Origine inconnue : le contenu de ce fichier n''a pas pu être lu (est-ce bien une sauvegarde de J-ed ?).'
        return $r
    }
    $r.Lu = $true
    $r.Version = "$($m.application_version)"
    $r.Systeme = "$($m.systeme)".ToLower()
    $r.Installation = "$($m.installation)"
    $r.Date = Format-DateLocaleJed $m.created_at   # 2.0.4-rc3 (R11)
    $texte = 'Faite par J-ed'
    if ($r.Version) { $texte += " $($r.Version)" }
    switch ($r.Systeme) {
        'windows' { $texte += ' sous Windows' }
        'linux' { $texte += ' sous Linux' }
        default { $texte += ' (système non indiqué : sauvegarde d''avant la 2.0.4, ou installation pas encore mise à jour)' }
    }
    if ($r.Date) { $texte += ", le $($r.Date)" }
    if ($r.Installation) { $texte += ", installation « $($r.Installation) »" }
    $r.Texte = $texte + '.'
    return $r
}

function Invoke-RestaurationJed {
    <# Restaure une sauvegarde (.tar) dans une installation démarrée : copie dans le conteneur, puis
       « restore_backup --yes » (l'utilisateur a tapé RESTAURER dans l'assistant) ; J-ed fait toujours sa
       sauvegarde de sécurité avant (jamais --sans-securite) ; redémarrage ensuite (la base est mise à niveau au
       démarrage si la sauvegarde vient d'une version plus ancienne).
       2.0.4 (lot 1) : si des clés d'API de la sauvegarde sont illisibles ici, l'installation d'origine est cherchée
       parmi celles de l'ordinateur ($Installations, sinon toutes) ; -SurReprise reçoit cette installation et répond
       vrai pour reprendre sa clé de chiffrement (sans -SurReprise : jamais reprise). Le .env est alors modifié
       (copie gardée) et J-ed relancé par « up -d », car « restart » ne relit pas le .env. #>
    param($Installation, [string]$Fichier, [scriptblock]$SurAttente, [scriptblock]$SurLigne, [scriptblock]$SurReprise,
          $Installations)
    $res = [pscustomobject]@{ Ok = $false; Message = ''; Securite = ''; Cles = $null; CleReprise = ''; CopieEnv = '' }
    if (-not (Test-Path -LiteralPath $Fichier -PathType Leaf) -or $Fichier -notmatch '\.tar$') {
        $res.Message = "Fichier de sauvegarde introuvable ou incorrect (un fichier .tar est attendu) : $Fichier"
        return $res
    }
    $nom = 'restauration-' + ([System.IO.Path]::GetFileName($Fichier) -replace '[^A-Za-z0-9._-]', '_')
    $d = $Installation.Dossier
    $cp = Invoke-DockerJed $d @('compose', 'cp', $Fichier, "web:/data/$nom") -SurAttente $SurAttente -SurLigne $SurLigne
    if ($cp.Code -ne 0) { $res.Message = "Copie de la sauvegarde dans J-ed impossible (J-ed est-il démarré ?).`n$($cp.Texte)"; return $res }
    # 2.0.2-rc5 (R17) : lignes techniques de restore_backup traduites pour l'affichage (nom de variable propre,
    # pour ne pas être confondu avec le -SurLigne des fonctions appelées).
    $afficherRestauration = $SurLigne
    $filtre = $null
    if ($afficherRestauration) {
        $filtre = { param($l) $c = Convert-LigneRestaurationJed $l; if ($null -ne $c) { & $afficherRestauration $c } }
    }
    $r = Invoke-DockerJed $d @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'restore_backup', "/data/$nom", '--yes') -SurAttente $SurAttente -SurLigne $filtre
    if ($r.Texte -match 'Sauvegarde de s.{1,3}curit.{1,3} cr.{1,3}.{1,3}e : (\S+)') { $res.Securite = $Matches[1] }
    if ($r.Code -ne 0) {
        $res.Message = "La restauration a échoué.`n$($r.Texte)"
        if ($res.Securite) { $res.Message += "`nSauvegarde de sécurité faite juste avant : $($res.Securite)" }
        return $res
    }
    # 2.0.4 (lot 1) : clés d'API de la sauvegarde illisibles ici → reprise proposée de la clé d'origine.
    $res.Cles = Get-BilanClesRestaurationJed $r.Texte
    $relance = @('compose', 'restart')
    $avis = ''
    if ($res.Cles -and $res.Cles.Illisibles -gt 0 -and $SurReprise) {
        $liste = $Installations
        if ($null -eq $liste) { $liste = Find-InstallationsJed }
        $origine = Find-CleOrigineJed -Cible $Installation -Installations $liste -SurAttente $SurAttente
        if ($origine -and [bool](& $SurReprise $origine)) {
            try {
                $res.CopieEnv = Set-CleChiffrementEnvJed (Join-CheminJed $d '.env') (Get-CleChiffrementJed $origine.Dossier)
                $res.CleReprise = $origine.Nom
                $relance = @('compose', 'up', '-d')
            } catch {
                $avis = "La clé de chiffrement de « $($origine.Nom) » n'a pas pu être reprise : $($_.Exception.Message)"
            }
        }
    }
    $redemarrage = Invoke-DockerJed $d $relance -SurAttente $SurAttente -SurLigne $SurLigne
    if ($redemarrage.Code -ne 0) { $res.Message = "Sauvegarde restaurée, mais le redémarrage a échoué : utilisez « Démarrer ».`n$($redemarrage.Texte)"; return $res }
    $res.Ok = $true
    $res.Message = "Sauvegarde restaurée. J-ed redémarre (une minute environ)."
    $phrase = Get-MessageClesRestaurationJed $res.Cles $res.CleReprise
    if ($phrase) { $res.Message += "`n$phrase" }
    if ($avis) { $res.Message += "`n$avis" }
    if ($res.CopieEnv) { $res.Message += "`nCopie de l'ancien fichier .env : $($res.CopieEnv)" }
    if ($res.Securite) { $res.Message += "`nSauvegarde de sécurité faite juste avant : $($res.Securite)" }
    return $res
}

function Convert-LigneRestaurationJed([string]$Ligne) {
    <# 2.0.2-rc5 (R17) : la consigne technique de restore_backup (variables du fichier .env) devient une phrase
       simple : dans la même installation il n'y a rien à faire ; depuis une autre, seules les clés d'API des IA
       sont à saisir de nouveau, et il faut se reconnecter.
       2.0.4 : le repère JED-CLES et le bilan détaillé des clés d'API ne sont pas affichés ($null) : l'assistant donne
       sa propre phrase à la fin, après avoir essayé de reprendre la clé d'origine. #>
    if ($Ligne -match '^JED-CLES ' -or $Ligne -match '^Cl.{1,3}s d.API : ') { return $null }
    if ($Ligne -match 'r.{1,3}introduire DJANGO_SECRET_KEY') {
        return ("Si la sauvegarde vient d'une autre installation : reconnectez-vous, et saisissez de nouveau les clés d'API " +
            "des services d'IA (elles restent illisibles ailleurs). Rien d'autre à faire.")
    }
    return $Ligne
}

# --- Exporter / importer l'installation (2.0.4, lot 3b) ----------------------------------------------------
# Décisions D6 et D7 (27/11), précisions du 03/12 : un dossier de migration (sauvegarde vérifiée, deux clés secrètes,
# paquets en option, liste des fichiers avec empreintes, mode d'emploi) ; le mot de passe, proposé et jamais
# obligatoire, protège SEULEMENT les deux clés secrètes ; l'import crée toujours une NOUVELLE installation.
# Rien n'est jamais modifié ni effacé sur l'ancien ordinateur.

$script:FormatMigrationJed = 'jed-migration-1'
$script:FormatClesJed = 'jed-cles-1'
$script:IterationsClesJed = 200000

function Protect-TexteMotDePasseJed {
    <# Chiffre un petit texte avec un mot de passe : PBKDF2-SHA256 (200 000 tours, sel aléatoire), AES-256-CBC, puis
       HMAC-SHA256 sur l'IV et le texte chiffré (un mauvais mot de passe est reconnu). Renvoie un texte JSON. #>
    param([string]$Texte, [string]$MotDePasse, [int]$Iterations = $script:IterationsClesJed)
    if (-not $MotDePasse) { throw 'Mot de passe vide.' }
    $sel = New-Object byte[] 16
    $iv = New-Object byte[] 16
    $alea = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $alea.GetBytes($sel); $alea.GetBytes($iv) } finally { $alea.Dispose() }
    $cles = Get-ClesMotDePasseJed $MotDePasse $sel $Iterations
    $aes = [System.Security.Cryptography.Aes]::Create()
    try {
        $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
        $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
        $aes.Key = $cles.Chiffrement
        $aes.IV = $iv
        $clair = [System.Text.Encoding]::UTF8.GetBytes($Texte)
        $chiffre = $aes.CreateEncryptor().TransformFinalBlock($clair, 0, $clair.Length)
    } finally { $aes.Dispose() }
    $mac = Get-MacJed $cles.Controle $iv $chiffre
    return ([ordered]@{ format = $script:FormatClesJed; kdf = 'pbkdf2-sha256'; iterations = $Iterations
        sel = [Convert]::ToBase64String($sel); iv = [Convert]::ToBase64String($iv)
        donnees = [Convert]::ToBase64String($chiffre); mac = [Convert]::ToBase64String($mac) } | ConvertTo-Json -Compress)
}

function Get-ClesMotDePasseJed([string]$MotDePasse, [byte[]]$Sel, [int]$Iterations) {
    # Windows PowerShell 5.1 : PBKDF2 avec SHA-256 demande .NET Framework 4.7.2 (Windows 10 de 2018 et plus récent).
    $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($MotDePasse, $Sel, $Iterations,
        [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    try { $o = $kdf.GetBytes(64) } finally { $kdf.Dispose() }
    return [pscustomobject]@{ Chiffrement = [byte[]]$o[0..31]; Controle = [byte[]]$o[32..63] }
}

function Get-MacJed([byte[]]$Cle, [byte[]]$Iv, [byte[]]$Donnees) {
    $h = New-Object System.Security.Cryptography.HMACSHA256(, $Cle)
    try {
        $tout = New-Object byte[] ($Iv.Length + $Donnees.Length)
        [Array]::Copy($Iv, 0, $tout, 0, $Iv.Length)
        [Array]::Copy($Donnees, 0, $tout, $Iv.Length, $Donnees.Length)
        return $h.ComputeHash($tout)
    } finally { $h.Dispose() }
}

function Unprotect-TexteMotDePasseJed {
    <# Inverse de Protect-TexteMotDePasseJed. Renvoie Ok, Texte, Message (« mot de passe incorrect », format…). #>
    param([string]$Json, [string]$MotDePasse)
    $res = [pscustomobject]@{ Ok = $false; Texte = ''; Message = '' }
    try { $d = $Json | ConvertFrom-Json } catch { $res.Message = 'Fichier des clés illisible.'; return $res }
    if ("$($d.format)" -ne $script:FormatClesJed -or "$($d.kdf)" -ne 'pbkdf2-sha256') {
        $res.Message = "Fichier des clés d'un format inconnu ($($d.format))."
        return $res
    }
    try {
        $sel = [Convert]::FromBase64String("$($d.sel)"); $iv = [Convert]::FromBase64String("$($d.iv)")
        $chiffre = [Convert]::FromBase64String("$($d.donnees)"); $mac = [Convert]::FromBase64String("$($d.mac)")
        $cles = Get-ClesMotDePasseJed $MotDePasse $sel ([int]$d.iterations)
        $attendu = Get-MacJed $cles.Controle $iv $chiffre
        $diff = $attendu.Length -bxor $mac.Length
        for ($i = 0; $i -lt [Math]::Min($attendu.Length, $mac.Length); $i++) { $diff = $diff -bor ($attendu[$i] -bxor $mac[$i]) }
        if ($diff -ne 0) { $res.Message = 'Mot de passe incorrect.'; return $res }
        $aes = [System.Security.Cryptography.Aes]::Create()
        try {
            $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
            $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
            $aes.Key = $cles.Chiffrement
            $aes.IV = $iv
            $clair = $aes.CreateDecryptor().TransformFinalBlock($chiffre, 0, $chiffre.Length)
        } finally { $aes.Dispose() }
        $res.Texte = [System.Text.Encoding]::UTF8.GetString($clair)
        $res.Ok = $true
    } catch { $res.Message = "Fichier des clés abîmé : $($_.Exception.Message)" }
    return $res
}

function Get-DossierLibreJed([string]$Parent, [string]$Nom) {
    $chemin = Join-CheminJed $Parent $Nom
    $n = 2
    while ((Test-Path -LiteralPath $chemin) -or (Test-Path -LiteralPath "$chemin.incomplet")) {
        $chemin = Join-CheminJed $Parent "$Nom-$n"
        $n++
    }
    return $chemin
}

function Get-InfosFichierJed([string]$Chemin) {
    $f = Get-Item -LiteralPath $Chemin
    return [ordered]@{ nom = $f.Name; taille = $f.Length
        sha256 = (Get-FileHash -LiteralPath $Chemin -Algorithm SHA256).Hash.ToLowerInvariant() }
}

function Get-PaquetsMigrationJed {
    <# Volumes facultatifs du dossier de migration : service, chemin dans le conteneur, fichier, propriétaire. #>
    return @(
        [pscustomobject]@{ Cle = 'argos'; Service = 'argos'; Profil = 'argos'; Chemin = '/argos'; Fichier = 'argos-paquets.tar'
            Proprietaire = '1000:1000'; Libelle = 'Paquets de traduction Argos'; Moteur = 'Traduction hors ligne (Argos)' },
        [pscustomobject]@{ Cle = 'ollama'; Service = 'ollama'; Profil = 'ollama'; Chemin = '/root/.ollama'; Fichier = 'ollama-modeles.tar'
            Proprietaire = ''; Libelle = "Modèles d'IA locale"; Moteur = 'IA locale (Ollama)' }
    )
}

function Get-ProfilsMigrationJed($Installation) {
    <# 2.0.4-rc4 (R15) : moteurs locaux (argos, ollama) actifs dans une installation, d'après la ligne COMPOSE_PROFILES
       de son .env. Notés dans migration.json : l'import les active dans la nouvelle installation. #>
    return @(Get-PaquetsMigrationJed | Where-Object { Test-ProfilActifJed $Installation $_.Profil } | ForEach-Object { $_.Profil })
}

function Test-ProfilActifJed($Installation, [string]$Profil) {
    $f = Join-CheminJed $Installation.Dossier '.env'
    if (-not (Test-Path -LiteralPath $f)) { return $false }
    return (@("$((Read-EnvJed $f)['COMPOSE_PROFILES'])" -split ',' | ForEach-Object { $_.Trim() }) -contains $Profil)
}

function Invoke-VolumeMigrationJed {
    <# Copie un volume de données vers une archive .tar (Sens 'export'), ou l'inverse ('import'), par un conteneur
       temporaire du service (« compose run --rm », en root, sans démarrer les autres services). L'archive passe par
       le dossier « migration-tmp » de l'installation (chemin absolu, sur le disque où Docker sait aller). #>
    param($Installation, $Paquet, [ValidateSet('export', 'import')][string]$Sens, [string]$Archive,
          [scriptblock]$SurAttente, [scriptblock]$SurLigne)
    $tmp = Join-CheminJed $Installation.Dossier 'migration-tmp'
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    $local = Join-CheminJed $tmp $Paquet.Fichier
    if ($Sens -eq 'export') {
        $cmd = "cd $($Paquet.Chemin) && tar -cf /migration/$($Paquet.Fichier) ."
        $uid = Get-UidJed
        if ($null -ne $uid) { $cmd += " && chown ${uid}:${uid} /migration/$($Paquet.Fichier)" }
    } else {
        Copy-Item -LiteralPath $Archive -Destination $local -Force
        $cmd = "mkdir -p $($Paquet.Chemin) && tar -xf /migration/$($Paquet.Fichier) -C $($Paquet.Chemin)"
        if ($Paquet.Proprietaire) { $cmd += " && chown -R $($Paquet.Proprietaire) $($Paquet.Chemin)" }
    }
    $r = Invoke-DockerJed $Installation.Dossier @('compose', '--profile', $Paquet.Profil, 'run', '--rm', '--no-deps', '--user', 'root',
        '--volume', "${tmp}:/migration", '--entrypoint', 'sh', $Paquet.Service, '-c', $cmd) -SurAttente $SurAttente -SurLigne $SurLigne
    $ok = ($r.Code -eq 0)
    if ($ok -and $Sens -eq 'export') {
        if (Test-Path -LiteralPath $local) { Move-Item -LiteralPath $local -Destination $Archive -Force } else { $ok = $false }
    }
    if (Test-Path -LiteralPath $local) { Remove-Item -LiteralPath $local -Force -ErrorAction SilentlyContinue }
    if (@(Get-ChildItem -LiteralPath $tmp -Force -ErrorAction SilentlyContinue).Count -eq 0) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    return [pscustomobject]@{ Ok = $ok; Texte = $r.Texte }
}

function Export-InstallationJed {
    <# 2.0.4 (lot 3b) : « Exporter l'installation » pour un autre ordinateur. Crée le dossier
       « J-ed-migration-<nom>-<date> » dans $Destination : sauvegarde neuve et vérifiée, les deux clés secrètes
       (chiffrées par $MotDePasse s'il est donné), paquets en option, migration.json (liste des fichiers avec leurs
       empreintes), LISEZ-MOI.html. Le dossier porte « .incomplet » tant que tout n'est pas fini. Rien n'est modifié
       dans l'installation. Renvoie Ok, Dossier, Message, Avis, Prevenus. #>
    param($Installation, [string]$Destination, [string]$MotDePasse = '', [switch]$AvecArgos, [switch]$AvecOllama,
          [switch]$Prevenir, [string]$DatePrevue = '', [scriptblock]$SurAttente, [scriptblock]$SurLigne, [scriptblock]$SurEtape)
    $res = [pscustomobject]@{ Ok = $false; Dossier = ''; Message = ''; Avis = @(); Prevenus = -1; DejaPrevenus = 0; Journal = '' }
    # 2.0.4-rc3 (R10) : journal complet dans le dossier de l'installation ; à l'écran, un résumé des lignes de Docker.
    # Noms propres à cette fonction : le bloc est appelé plus bas dans la pile, où « $SurLigne » est ce bloc lui-même.
    $exportAffiche = $SurLigne
    $exportVu = @{}
    $exportJournal = New-JournalOperationJed $Installation.Dossier 'export' "Exporter l'installation « $($Installation.Nom) »"
    $exportEncodage = New-Object System.Text.UTF8Encoding($true)
    $res.Journal = $exportJournal
    $SurLigne = {
        param($l)
        if ($exportJournal) { try { [System.IO.File]::AppendAllText($exportJournal, "$l`r`n", $exportEncodage) } catch { } }
        $visible = Get-LigneVisibleDockerJed $l $exportVu
        if ($null -ne $visible -and $exportAffiche) { & $exportAffiche $visible }
    }
    $env = Read-EnvJed (Join-CheminJed $Installation.Dossier '.env')
    $django = "$($env['DJANGO_SECRET_KEY'])"
    $chiffrement = "$($env['AI_KEYS_ENCRYPTION_KEY'])"
    if (-not $django -or -not $chiffrement) { $res.Message = "Le fichier .env de « $($Installation.Nom) » n'a pas ses deux clés secrètes : export impossible."; return $res }
    if (-not $Destination -or -not (Test-Path -LiteralPath $Destination -PathType Container)) { $res.Message = "Dossier de destination introuvable : $Destination"; return $res }
    $final = Get-DossierLibreJed $Destination "J-ed-migration-$($Installation.Nom)-$(Get-Date -Format 'yyyyMMdd-HHmm')"
    $dossier = "$final.incomplet"
    New-Item -ItemType Directory -Force -Path $dossier | Out-Null
    $avis = New-Object System.Collections.Generic.List[string]
    if ($Prevenir) {
        if ($SurEtape) { & $SurEtape 'Prévenir les comptes qui ont des clés d''API…' }
        $a = @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'prevenir_migration')
        if ($DatePrevue) { $a += @('--date', $DatePrevue) }
        $p = Invoke-DockerJed $Installation.Dossier $a -SurAttente $SurAttente
        if ($p.Code -eq 0 -and $p.Texte -match 'JED-PREVENUS n=(\d+)') {
            $res.Prevenus = [int]$Matches[1]
            # 2.0.4-rc3 (R9) : comptes déjà prévenus, dont la notification n'est pas encore lue (pas de seconde).
            if ($p.Texte -match 'JED-PREVENUS n=\d+ deja=(\d+)') { $res.DejaPrevenus = [int]$Matches[1] }
        }
        else { $avis.Add("Les comptes n'ont pas pu être prévenus (Administration → Sauvegardes, pour le faire depuis J-ed).") }
    }
    if ($SurEtape) { & $SurEtape 'Sauvegarde vérifiée (une à quelques minutes)…' }
    $s = Invoke-SauvegardeJed $Installation -SurAttente $SurAttente -SurLigne $SurLigne
    if (-not $s.Fichier) { $res.Message = "$($s.Message)`nLe dossier $dossier est incomplet : il peut être supprimé."; $res.Dossier = $dossier; return $res }
    $nomSauvegarde = Split-Path -Leaf $s.Fichier
    $cible = Join-CheminJed $dossier $nomSauvegarde
    if ($s.Copie -and (Test-Path -LiteralPath $s.Copie)) {
        Copy-Item -LiteralPath $s.Copie -Destination $cible
    } else {
        # Copie depuis le conteneur vers un nom relatif (docker compose cp lit « C:\… » comme un nom de service).
        $relatif = "migration-$nomSauvegarde"
        $cp = Invoke-DockerJed $Installation.Dossier @('compose', 'cp', "web:$($s.Fichier)", $relatif) -SurAttente $SurAttente
        $source = Join-CheminJed $Installation.Dossier $relatif
        if ($cp.Code -ne 0 -or -not (Test-Path -LiteralPath $source)) {
            $res.Message = "La sauvegarde n'a pas pu être copiée hors de Docker.`n$($cp.Texte)`nLe dossier $dossier est incomplet : il peut être supprimé."
            $res.Dossier = $dossier
            return $res
        }
        Move-Item -LiteralPath $source -Destination $cible
    }
    if ($SurEtape) { & $SurEtape 'Clés secrètes…' }
    $lignesCles = "DJANGO_SECRET_KEY=$django`nAI_KEYS_ENCRYPTION_KEY=$chiffrement`n"
    if ($MotDePasse) {
        $fichierCles = Join-CheminJed $dossier 'cles-secretes.jed'
        [System.IO.File]::WriteAllText($fichierCles, (Protect-TexteMotDePasseJed $lignesCles $MotDePasse), (New-Object System.Text.UTF8Encoding($false)))
    } else {
        $fichierCles = Join-CheminJed $dossier 'cles-secretes.txt'
        $entete = "# Clés secrètes de l'installation J-ed « $($Installation.Nom) ». À NE PAS DIFFUSER : avec elles, on relit les`n" +
            "# clés d'API des utilisateurs. Gardez ce dossier en lieu sûr, et effacez-le une fois la migration vérifiée.`n"
        [System.IO.File]::WriteAllText($fichierCles, $entete + $lignesCles, (New-Object System.Text.UTF8Encoding($false)))
        $avis.Add('Sans mot de passe : les clés secrètes sont lisibles dans le dossier. Gardez-le en lieu sûr (clé USB rangée) et effacez-le une fois la migration vérifiée.')
    }
    Protect-FichierSecretJed $fichierCles
    $paquets = @()
    foreach ($p in (Get-PaquetsMigrationJed)) {
        $voulu = ($p.Cle -eq 'argos' -and $AvecArgos) -or ($p.Cle -eq 'ollama' -and $AvecOllama)
        if (-not $voulu) { continue }
        if (-not (Test-ProfilActifJed $Installation $p.Profil)) { $avis.Add("$($p.Libelle) : non utilisés par cette installation, rien à copier."); continue }
        if ($SurEtape) { & $SurEtape "$($p.Libelle) (cela peut être long)…" }
        $v = Invoke-VolumeMigrationJed $Installation $p 'export' (Join-CheminJed $dossier $p.Fichier) -SurAttente $SurAttente -SurLigne $SurLigne
        if ($v.Ok) { $paquets += $p.Cle } else { $avis.Add("$($p.Libelle) : copie impossible ; ils seront à retélécharger sur le nouvel ordinateur.") }
    }
    if ($SurEtape) { & $SurEtape 'Liste des fichiers et empreintes…' }
    $origine = Get-OrigineSauvegardeJed $cible
    New-LisezMoiMigrationJed $dossier $Installation ([bool]$MotDePasse) $paquets
    $fichiers = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $dossier -File | Sort-Object Name)) { $fichiers += (Get-InfosFichierJed $f.FullName) }
    $manifeste = [ordered]@{
        format = $script:FormatMigrationJed; cree_le = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        installation = $Installation.Nom; version = $Installation.Version
        systeme = $(if ($script:SousLinux) { 'linux' } else { 'windows' })
        sauvegarde = $nomSauvegarde; origine_sauvegarde = $origine.Texte
        cles = [ordered]@{ fichier = (Split-Path -Leaf $fichierCles); mot_de_passe = [bool]$MotDePasse }
        paquets = @($paquets); profils = @(Get-ProfilsMigrationJed $Installation); fichiers = @($fichiers)
    }
    [System.IO.File]::WriteAllText((Join-CheminJed $dossier 'migration.json'), ($manifeste | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
    Rename-Item -LiteralPath $dossier -NewName (Split-Path -Leaf $final)
    $res.Dossier = $final
    $taille = ($fichiers | ForEach-Object { [long]$_.taille } | Measure-Object -Sum).Sum
    $lignes = New-Object System.Collections.Generic.List[string]
    $lignes.Add("Dossier de migration prêt ($([Math]::Round($taille / 1MB, 1)) Mo) : $final")
    $lignes.Add("Sauvegarde : $nomSauvegarde")
    if ($MotDePasse) { $lignes.Add('Clés secrètes : chiffrées par votre mot de passe (sans lui, l''import est impossible).') }
    else { $lignes.Add('Clés secrètes : en clair dans le dossier (aucun mot de passe).') }
    foreach ($p in (Get-PaquetsMigrationJed)) { if ($paquets -contains $p.Cle) { $lignes.Add("$($p.Libelle) : copiés.") } }
    if ($res.Prevenus -ge 0) {
        if ($res.Prevenus -gt 0 -or $res.DejaPrevenus -eq 0) { $lignes.Add("$($res.Prevenus) compte(s) prévenu(s) de garder une copie de leurs clés d'API.") }
        if ($res.DejaPrevenus -gt 0) { $lignes.Add("$($res.DejaPrevenus) compte(s) déjà prévenu(s) : leur notification n'est pas encore lue, elle n'est pas envoyée une seconde fois.") }
    }
    $lignes.Add("Copiez ce dossier sur le nouvel ordinateur, puis : assistant J-ed → Opérations de maintenance → « Importer une installation ». « $($Installation.Nom) » n'a pas été modifiée.")
    $res.Avis = @($avis)
    foreach ($a in $avis) { $lignes.Add("Attention : $a") }
    $res.Message = $lignes -join "`n"
    $res.Ok = $true
    return $res
}

function New-LisezMoiMigrationJed([string]$Dossier, $Installation, [bool]$AvecMotDePasse, [string[]]$Paquets) {
    $nom = [System.Net.WebUtility]::HtmlEncode($Installation.Nom)
    $mdp = 'Les deux clés secrètes ne sont <b>pas</b> protégées par un mot de passe : gardez ce dossier en lieu sûr et effacez-le une fois la migration vérifiée.'
    if ($AvecMotDePasse) { $mdp = 'Les deux clés secrètes sont chiffrées par un mot de passe : il sera demandé à l''import. <b>Sans lui, l''import est impossible.</b>' }
    $html = @"
<!DOCTYPE html>
<html lang="fr"><head><meta charset="utf-8"><title>Dossier de migration J-ed ($nom)</title>
<style>body{font-family:Segoe UI,Ubuntu,Arial,sans-serif;max-width:50em;margin:2em auto;padding:0 1em;line-height:1.5;color:#222}
h1{font-size:1.4em}h2{font-size:1.1em;margin-top:1.5em;border-bottom:1px solid #ccc}code{background:#f2f2f2;padding:0 .2em}
.note{background:#fdf0d7;border-left:4px solid #be6e00;padding:.5em 1em}</style></head><body>
<h1>Dossier de migration de J-ed « $nom »</h1>
<p>Ce dossier sert à passer J-ed « $nom » sur un autre ordinateur (Windows ou Linux), avec ses notices, sa bibliothèque,
ses comptes et les clés d'API de ses utilisateurs.</p>
<p class="note">$mdp Ce dossier contient aussi toutes les données de J-ed : ne le confiez à personne.</p>
<h2>Sur le nouvel ordinateur</h2>
<ol>
<li>Installez Docker et l'assistant J-ed en suivant le guide « Avant de commencer » (Windows ou Linux), avec la même
version de J-ed que l'ancien ordinateur ou une plus récente.</li>
<li>Copiez ce dossier entier sur le nouvel ordinateur, sans rien y changer : <b>tous ses fichiers sont nécessaires</b>, ce mode d'emploi compris. L'import contrôle chacun d'eux et refuse un dossier incomplet ou modifié (rien n'est alors créé : recopiez le dossier complet).</li>
<li>Dans l'assistant J-ed : Opérations de maintenance, « Importer une installation » (menu Linux : 10, puis 9), et
choisissez ce dossier. L'assistant vérifie chaque fichier, crée une nouvelle installation, y reprend les clés,
restaure la sauvegarde et vérifie la migration.</li>
<li>Connectez-vous avec votre compte habituel.</li>
</ol>
<h2>Contenu</h2>
<ul>
<li><code>sauvegarde-….tar</code> : la sauvegarde de J-ed, faite et vérifiée au moment de l'export ;</li>
<li><code>cles-secretes.…</code> : les deux clés secrètes de l'installation ;</li>
"@
    if ($Paquets -contains 'argos') { $html += "<li><code>argos-paquets.tar</code> : les paquets de traduction Argos ;</li>`n" }
    if ($Paquets -contains 'ollama') { $html += "<li><code>ollama-modeles.tar</code> : les modèles d'IA locale ;</li>`n" }
    $html += @"
<li><code>migration.json</code> : la liste des fichiers et leurs empreintes (l'import refuse un fichier abîmé).</li>
</ul>
<p>L'ancien ordinateur n'a pas été modifié : gardez-le tel quel jusqu'à ce que tout soit vérifié sur le nouveau.
Aide complète : dans J-ed, page « Passer J-ed sur un autre ordinateur ».</p>
</body></html>
"@
    [System.IO.File]::WriteAllText((Join-CheminJed $Dossier 'LISEZ-MOI.html'), $html, (New-Object System.Text.UTF8Encoding($true)))
}

function Read-DossierMigrationJed([string]$Dossier) {
    <# 2.0.4 (lot 3b) : lit et contrôle un dossier de migration (chaque fichier, sa taille et son empreinte).
       Renvoie Ok, Probleme, Texte (origine), Version, Installation, Sauvegarde, Cles, MotDePasse, Paquets
       (@{argos=chemin…}), Profils (moteurs locaux actifs à l'origine : argos, ollama), Fichiers. #>
    $res = [pscustomobject]@{ Ok = $false; Probleme = ''; Texte = ''; Version = ''; Installation = ''; Systeme = ''
        Sauvegarde = ''; Cles = ''; MotDePasse = $false; Paquets = @{}; Profils = @(); Fichiers = 0 }
    $m = Join-CheminJed $Dossier 'migration.json'
    if (-not $Dossier -or -not (Test-Path -LiteralPath $m)) {
        $res.Probleme = 'Ce dossier n''est pas un dossier de migration de J-ed (fichier migration.json absent).'
        if ($Dossier -match '\.incomplet$') { $res.Probleme = 'Ce dossier de migration est incomplet (l''export ne s''est pas terminé) : refaites l''export.' }
        return $res
    }
    try { $d = [System.IO.File]::ReadAllText($m) | ConvertFrom-Json } catch { $res.Probleme = 'migration.json est illisible.'; return $res }
    if ("$($d.format)" -ne $script:FormatMigrationJed) { $res.Probleme = "Format de dossier inconnu ($($d.format)) : une version plus récente de J-ed l'a peut-être fait."; return $res }
    foreach ($f in @($d.fichiers)) {
        $chemin = Join-CheminJed $Dossier "$($f.nom)"
        if ("$($f.nom)" -match '[\\/]' -or -not (Test-Path -LiteralPath $chemin -PathType Leaf)) { $res.Probleme = "Fichier manquant : $($f.nom)"; return $res }
        if ((Get-Item -LiteralPath $chemin).Length -ne [long]$f.taille -or
            (Get-FileHash -LiteralPath $chemin -Algorithm SHA256).Hash.ToLowerInvariant() -ne "$($f.sha256)") {
            $res.Probleme = "Fichier abîmé ou modifié : $($f.nom) (empreinte différente). Recopiez le dossier depuis l'ancien ordinateur."
            return $res
        }
        $res.Fichiers++
    }
    $res.Version = "$($d.version)"; $res.Installation = "$($d.installation)"; $res.Systeme = "$($d.systeme)"
    $res.Sauvegarde = Join-CheminJed $Dossier "$($d.sauvegarde)"
    $res.Cles = Join-CheminJed $Dossier "$($d.cles.fichier)"
    $res.MotDePasse = [bool]$d.cles.mot_de_passe
    foreach ($p in (Get-PaquetsMigrationJed)) {
        if (@($d.paquets) -contains $p.Cle) { $res.Paquets[$p.Cle] = (Join-CheminJed $Dossier $p.Fichier) }
    }
    # 2.0.4-rc4 (R15) : moteurs locaux actifs à l'origine. Un dossier fait par la rc3 ne les note pas : des paquets
    # emportés montrent au moins que leur moteur l'était.
    $notes = @()
    if ($d.PSObject.Properties.Name -contains 'profils') { $notes = @($d.profils | ForEach-Object { "$_" }) }
    $res.Profils = @(Get-PaquetsMigrationJed | Where-Object { ($notes -contains $_.Profil) -or $res.Paquets.ContainsKey($_.Cle) } |
        ForEach-Object { $_.Profil })
    $sys = 'Windows'
    if ($res.Systeme -eq 'linux') { $sys = 'Linux' }
    $quand = ''
    $date = Format-DateLocaleJed $d.cree_le   # 2.0.4-rc3 (R11) : l'heure était UTC sous Linux
    if ($date) { $quand = ", le $date" }
    $res.Texte = "Contenu vérifié ($($res.Fichiers) fichiers, empreintes correctes). Origine : « $($res.Installation) », J-ed $($res.Version) sous $sys$quand."
    $res.Ok = $true
    return $res
}

function Read-ClesMigrationJed {
    <# Les deux clés secrètes d'un dossier de migration (mot de passe si elles sont chiffrées). Renvoie Ok, Django,
       Chiffrement, Message. Jamais affichées ni journalisées. #>
    param($Lecture, [string]$MotDePasse = '')
    $res = [pscustomobject]@{ Ok = $false; Django = ''; Chiffrement = ''; Message = '' }
    $texte = [System.IO.File]::ReadAllText($Lecture.Cles)
    if ($Lecture.MotDePasse) {
        if (-not $MotDePasse) { $res.Message = 'Ce dossier est protégé par un mot de passe : il faut le taper.'; return $res }
        $u = Unprotect-TexteMotDePasseJed $texte $MotDePasse
        if (-not $u.Ok) { $res.Message = $u.Message; return $res }
        $texte = $u.Texte
    }
    foreach ($l in ($texte -split "`r?`n")) {
        if ($l -match '^\s*DJANGO_SECRET_KEY=(.+)$') { $res.Django = $Matches[1].Trim() }
        if ($l -match '^\s*AI_KEYS_ENCRYPTION_KEY=(.+)$') { $res.Chiffrement = $Matches[1].Trim() }
    }
    if (-not $res.Django -or $res.Chiffrement -notmatch '^[A-Za-z0-9_-]{43}=$') { $res.Message = 'Le fichier des clés secrètes est incomplet.'; return $res }
    $res.Ok = $true
    return $res
}

function Wait-SanteWebJed {
    <# Attend que J-ed réponde (page de santé, depuis le conteneur « web ») ; au plus $Secondes. #>
    param([string]$Dossier, [int]$Secondes = 180, [scriptblock]$SurAttente)
    $fin = (Get-Date).AddSeconds($Secondes)
    do {
        $r = Invoke-DockerJed $Dossier @('compose', 'exec', '-T', 'web', 'curl', '-fsS', 'http://localhost:8000/sante/')
        if ($r.Code -eq 0) { return $true }
        for ($i = 0; $i -lt 30; $i++) { if ($SurAttente) { & $SurAttente }; Start-Sleep -Milliseconds 100 }
    } while ((Get-Date) -lt $fin)
    return $false
}

function Import-InstallationJed {
    <# 2.0.4 (lot 3b) : « Importer une installation », dans une installation NOUVELLE et démarrée ($Installation,
       faite juste avant pour cela) : 1. les deux clés secrètes dans son .env (copie gardée), J-ed recréé ;
       2. restauration de la sauvegarde ; 3. paquets ; 4. vérification de la migration ($ScriptMigration).
       Renvoie Ok, Niveau, Message. #>
    param($Installation, $Lecture, $Cles, [string]$ScriptMigration = '', [scriptblock]$SurAttente, [scriptblock]$SurLigne,
          [scriptblock]$SurEtape)
    $res = [pscustomobject]@{ Ok = $false; Niveau = 'erreur'; Message = ''; Journal = '' }
    $d = $Installation.Dossier
    # 2.0.4-rc3 (R10) : journal complet dans le dossier de la nouvelle installation ; à l'écran, un résumé.
    $importAffiche = $SurLigne
    $importVu = @{}
    $importJournal = New-JournalOperationJed $d 'import' "Importer « $($Lecture.Installation) » dans « $($Installation.Nom) »"
    $importEncodage = New-Object System.Text.UTF8Encoding($true)
    $res.Journal = $importJournal
    $SurLigne = {
        param($l)
        if ($importJournal) { try { [System.IO.File]::AppendAllText($importJournal, "$l`r`n", $importEncodage) } catch { } }
        $visible = Get-LigneVisibleDockerJed $l $importVu
        if ($null -ne $visible -and $importAffiche) { & $importAffiche $visible }
    }
    if ($Lecture.Version -and $Installation.Version -and (Compare-VersionJed $Lecture.Version $Installation.Version) -gt 0) {
        $res.Message = ("La sauvegarde vient de J-ed $($Lecture.Version), plus récent que cette installation ($($Installation.Version)) : " +
            "rien n'a été restauré. Mettez d'abord « $($Installation.Nom) » à jour (même version ou plus récente), puis recommencez l'import.")
        return $res
    }
    if ($SurEtape) { & $SurEtape 'Reprise des deux clés secrètes…' }
    $valeursEnv = [ordered]@{ DJANGO_SECRET_KEY = $Cles.Django; AI_KEYS_ENCRYPTION_KEY = $Cles.Chiffrement }
    # 2.0.4-rc4 (R15) : les moteurs locaux actifs sur l'ancienne installation (IA locale surtout) le sont aussi dans
    # la nouvelle, avant le démarrage : sinon leurs paquets n'étaient pas copiés (« non utilisés »).
    $importActives = @(Get-PaquetsMigrationJed | Where-Object { (@($Lecture.Profils) -contains $_.Profil) -and -not (Test-ProfilActifJed $Installation $_.Profil) })
    if ($importActives.Count -gt 0) {
        $importProfils = "$((Read-EnvJed (Join-CheminJed $d '.env'))['COMPOSE_PROFILES'])"
        foreach ($p in $importActives) { $importProfils = Get-ProfilsJed $importProfils -Ajouter $p.Profil }
        $valeursEnv['COMPOSE_PROFILES'] = $importProfils
        if ($SurEtape) { & $SurEtape "Activation de : $(@($importActives | ForEach-Object { $_.Moteur }) -join ', ') (comme sur l'ancienne installation)…" }
    }
    $copie = Set-LignesEnvJed (Join-CheminJed $d '.env') $valeursEnv `
        -Suffixe 'avant-import' -Commentaire "Clés secrètes reprises de « $($Lecture.Installation) » (import, assistant J-ed)."
    $up = Invoke-DockerJed $d @('compose', 'up', '-d') -SurAttente $SurAttente -SurLigne $SurLigne
    if ($up.Code -ne 0) { $res.Message = "J-ed n'a pas redémarré avec les clés reprises.`n$($up.Texte)`nCopie de l'ancien .env : $copie"; return $res }
    if ($SurEtape) { & $SurEtape 'Attente de J-ed…' }
    if (-not (Wait-SanteWebJed $d -SurAttente $SurAttente)) { $res.Message = "J-ed ne répond pas après la reprise des clés.`nCopie de l'ancien .env : $copie"; return $res }
    if ($SurEtape) { & $SurEtape 'Restauration de la sauvegarde (une à quelques minutes)…' }
    $r = Invoke-RestaurationJed $Installation $Lecture.Sauvegarde -SurAttente $SurAttente -SurLigne $SurLigne
    if (-not $r.Ok) { $res.Message = $r.Message; return $res }
    $lignes = New-Object System.Collections.Generic.List[string]
    $lignes.Add("« $($Lecture.Installation) » est importée dans « $($Installation.Nom) » : clés secrètes reprises, sauvegarde restaurée.")
    foreach ($l in ($r.Message -split "`n" | Select-Object -Skip 1)) { if ($l) { $lignes.Add($l) } }
    $avis = New-Object System.Collections.Generic.List[string]
    foreach ($p in $importActives) {
        $suite = ''
        if (-not $Lecture.Paquets.ContainsKey($p.Cle)) { $suite = " ; $($p.Libelle.Substring(0,1).ToLower())$($p.Libelle.Substring(1)) à retélécharger (Traduction → Moteurs locaux)" }
        $lignes.Add("$($p.Moteur) : activée, comme sur l'ancienne installation$suite.")
    }
    foreach ($p in (Get-PaquetsMigrationJed)) {
        if (-not $Lecture.Paquets.ContainsKey($p.Cle)) { continue }
        if (-not (Test-ProfilActifJed $Installation $p.Profil)) { $avis.Add("$($p.Libelle) : non utilisés par « $($Installation.Nom) », non copiés."); continue }
        if ($SurEtape) { & $SurEtape "$($p.Libelle) (cela peut être long)…" }
        $v = Invoke-VolumeMigrationJed $Installation $p 'import' $Lecture.Paquets[$p.Cle] -SurAttente $SurAttente -SurLigne $SurLigne
        if ($v.Ok) {
            [void](Invoke-DockerJed $d @('compose', 'restart', $p.Service) -SurAttente $SurAttente)
            $lignes.Add("$($p.Libelle) : copiés.")
        } else { $avis.Add("$($p.Libelle) : copie impossible ; retéléchargez-les (Traduction → Moteurs → Moteurs locaux).") }
    }
    [void](Wait-SanteWebJed $d -SurAttente $SurAttente)
    if ($ScriptMigration -and (Test-Path -LiteralPath $ScriptMigration)) {
        if ($SurEtape) { & $SurEtape 'Vérification de la migration…' }
        $vm = Invoke-ScriptJed -Arguments (New-ArgumentsMigrationJed $ScriptMigration $d) -SurLigne $SurLigne -SurAttente $SurAttente -Dossier $d
        if ($vm.Code -eq 0) { $lignes.Add('Vérification de la migration : rien à signaler.') }
        else { $avis.Add("La vérification de la migration signale un point (code $($vm.Code)) : lisez son rapport dans le journal.") }
    }
    $lignes.Add("Copie de l'ancien fichier .env : $copie")
    $lignes.Add('Connectez-vous avec votre compte habituel. Gardez l''ancien ordinateur tel quel jusqu''à ce que tout soit vérifié.')
    foreach ($a in $avis) { $lignes.Add("Attention : $a") }
    $res.Ok = $true
    $res.Niveau = 'ok'
    if ($avis.Count -gt 0) { $res.Niveau = 'attention' }
    $res.Message = $lignes -join "`n"
    return $res
}

# --- Vérifier la migration, réinitialiser l'essai --------------------------------------------------------

function New-ArgumentsMigrationJed([string]$Script, [string]$Dossier) {
    return ,@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Script, '-Dossiers', $Dossier)
}

function Get-ScriptInstallationJed($Installation, [string]$Nom, [string]$DossierAssistant) {
    <# Script de l'installation elle-même (celui de sa version) ; à défaut, celui du dossier de l'assistant. #>
    $propre = Join-CheminJed $Installation.Dossier $Nom
    if (Test-Path -LiteralPath $propre) { return $propre }
    return Join-CheminJed $DossierAssistant $Nom
}

function New-ArgumentsReinitialisationJed([string]$Script, [switch]$Complet) {
    <# Toujours -SansSauvegarde : l'assistant fait lui-même la sauvegarde avant, si l'utilisateur la demande. #>
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Script, '-SansSauvegarde')
    if ($Complet) { $a += '-Complet' }
    return ,$a
}

function Format-TitreEtapeJed([string]$Titre, [int]$Minutes) {
    <# 2.0.2-rc6 (N5) : titre de l'étape en cours, avec sa durée à partir d'une minute. #>
    if ($Minutes -lt 1) { return $Titre }
    return "$Titre — en cours depuis $Minutes min"
}

function Get-MessageReinitialisationJed {
    <# 2.0.2-rc5 (R21) : message de fin de la réinitialisation d'un essai. En mode complet, le script ne redémarre
       pas l'essai : le dire, avec ce qu'il faut faire ensuite. #>
    param([int]$Code, [string[]]$Lignes = @(), [switch]$Complet, [string]$Dossier)
    if ($Code -ne 0) {
        return [pscustomobject]@{ Niveau = 'erreur'; Titre = 'Réinitialisation arrêtée'; Texte = 'Le message affiché dit pourquoi.' }
    }
    if (@($Lignes | Where-Object { $_ -match '^Annul' }).Count -gt 0) {
        return [pscustomobject]@{ Niveau = 'attention'; Titre = 'Annulée'; Texte = 'Rien n''a été effacé.' }
    }
    if ($Complet) {
        return [pscustomobject]@{ Niveau = 'ok'; Titre = 'Essai réinitialisé (réinitialisation complète)'
            Texte = ("L'essai est arrêté et vide. Pour vous en servir de nouveau : choisissez-le dans la liste et cliquez sur " +
                "« Démarrer » (J-ed se reconstruit si besoin), puis créez le compte administrateur. Si vous n'en avez plus " +
                "besoin, vous pouvez supprimer son dossier : $Dossier") }
    }
    return [pscustomobject]@{ Niveau = 'ok'; Titre = 'Essai réinitialisé'; Texte = 'L''essai redémarre avec une base vide : créez le compte administrateur dans le navigateur.' }
}

Export-ModuleMember -Function *-*Jed, Join-CheminJed
