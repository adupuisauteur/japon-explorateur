<#
.SYNOPSIS
    J-ed 2.0.3 — « Essais Windows » : les scripts de J-ed sous le vrai Windows PowerShell 5.1 (outil de recette).

.DESCRIPTION
    À lancer avec powershell.exe (Windows PowerShell 5.1), sur une machine Windows jetable de GitHub
    (.github/workflows/essais-docker.yml). Le Docker de ces machines ne fait tourner que des conteneurs Windows :
    J-ed ne peut pas y démarrer. L'outil vérifie donc ce qui ne demande pas J-ed en marche, avec le vrai moteur
    de l'assistant Windows (powershell.exe, lancé par Invoke-ScriptJed comme le fait la fenêtre) :
      W1  syntaxe de tous les .ps1 et .psm1 pour Windows PowerShell 5.1 ; marque UTF-8 (BOM) présente ;
      W2  module de l'assistant chargé en mode strict ; Windows bien reconnu (pas Linux) ; fonctions sans Docker ;
      W3  docker-compose.yml lu par « docker compose config » puis par ConvertFrom-Json de 5.1 (défaut de la
          2.0.2-rc1) ; limite des journaux présente pour chaque service ;
      W4  archives d'essai fabriquées sous 5.1 (outil tests/outils/archives-essai.ps1) ;
      W5  « Vérifier » sur une installation arrêtée : un code prévu, jamais une exception de PowerShell ;
      W6  mise à jour d'une installation arrêtée : arrêt propre (code 1, journal FIN code=1), rien de modifié ;
      W7  les mêmes scripts sans Docker du tout : message clair, jamais une exception (défaut R13 de la 2.0.2).
    Données fictives uniquement ; aucun secret ; rien n'est installé.

.PARAMETER Dossier
    Dossier de travail (copies, archives, journaux).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Dossier,
    [switch]$MachineDEssai
)

$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -and -not $MachineDEssai) {
    Write-Host "ARRÊT : cet outil est fait pour une machine jetable de GitHub (ou, avec -MachineDEssai, une machine d'essai)."
    exit 2
}
if ($PSVersionTable.PSVersion.Major -ne 5) {
    Write-Host "ARRÊT : lancez cet outil avec Windows PowerShell 5.1 (powershell.exe), pas $($PSVersionTable.PSVersion)."
    exit 2
}
$Racine = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$Version = ([System.IO.File]::ReadAllText([System.IO.Path]::Combine($Racine, 'VERSION'))).Trim()
New-Item -ItemType Directory -Force -Path $Dossier | Out-Null
$Dossier = (Resolve-Path -LiteralPath $Dossier).Path
$Journaux = [System.IO.Path]::Combine($Dossier, 'journaux')
New-Item -ItemType Directory -Force -Path $Journaux | Out-Null
$script:Echecs = New-Object System.Collections.Generic.List[string]

function Etape([string]$Titre) { Write-Host ''; Write-Host "==== $Titre"; Write-Host "::notice::$Titre" }
function Verifier([bool]$Condition, [string]$Texte) {
    if ($Condition) { Write-Host "  OK : $Texte" } else { Write-Host "  ÉCHEC : $Texte"; Write-Host "::error::$Texte"; $script:Echecs.Add($Texte) }
}
function Terminer {
    Write-Host ''
    if ($script:Echecs.Count) {
        Write-Host "Essai Windows : $($script:Echecs.Count) échec(s) :"
        $script:Echecs | ForEach-Object { Write-Host "  - $_" }
        exit 1
    }
    Write-Host "Essai Windows réussi : toutes les étapes sont conformes (J-ed $Version, Windows PowerShell $($PSVersionTable.PSVersion))."
    exit 0
}
function Test-SansException([string[]]$Lignes) {
    # Une exception de PowerShell laisse ces traces ; un message prévu par J-ed, non.
    $texte = $Lignes -join "`n"
    return -not ($texte -match 'NativeCommandError|RemoteException|CategoryInfo|FullyQualifiedErrorId|Exception lev|Exception calling')
}
function Lancer-CommeAssistant([string[]]$Arguments, [string]$Nom, [string]$Ici = $Dossier) {
    # Comme la fenêtre : Invoke-ScriptJed lance powershell.exe et lit sortie et erreurs ; aucune question n'est acceptée.
    $r = Invoke-ScriptJed -Arguments $Arguments -Dossier $Ici -SurQuestion { $false }
    $r.Lignes | Set-Content -LiteralPath ([System.IO.Path]::Combine($Journaux, "$Nom.txt")) -Encoding UTF8
    $r.Lignes | ForEach-Object { Write-Host "    $_" }
    return $r
}

Write-Host "Essai Windows de J-ed $Version — Windows PowerShell $($PSVersionTable.PSVersion), $([Environment]::OSVersion.VersionString)"
Write-Host "Dossier de travail : $Dossier"

# --- W1 Syntaxe 5.1 -----------------------------------------------------------------------------------------
Etape 'W1 Syntaxe de tous les scripts pour Windows PowerShell 5.1, marque UTF-8'
# Avec -LiteralPath, Windows PowerShell 5.1 ignore -Include : le tri se fait sur l'extension.
$fichiers = @(Get-ChildItem -LiteralPath $Racine -Recurse -File |
    Where-Object { @('.ps1', '.psm1') -contains $_.Extension.ToLowerInvariant() -and $_.FullName -notmatch '[\\/](\.git|node_modules)[\\/]' })
$mauvais = @()
foreach ($f in $fichiers) {
    $erreurs = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$erreurs)
    if ($erreurs -and $erreurs.Count) { $mauvais += "$($f.Name) : $($erreurs[0].Message) (ligne $($erreurs[0].Extent.StartLineNumber))" }
    $debut = [System.IO.File]::ReadAllBytes($f.FullName)
    if ($debut.Length -lt 3 -or $debut[0] -ne 0xEF -or $debut[1] -ne 0xBB -or $debut[2] -ne 0xBF) { $mauvais += "$($f.Name) : pas de marque UTF-8 (BOM)" }
}
$mauvais | ForEach-Object { Write-Host "    $_" }
Verifier ($fichiers.Count -ge 10 -and $mauvais.Count -eq 0) "$($fichiers.Count) fichiers lus par Windows PowerShell 5.1 sans erreur, tous avec la marque UTF-8"

# --- W2 Module ----------------------------------------------------------------------------------------------
Etape 'W2 Module de l''assistant (mode strict), Windows reconnu, fonctions sans Docker'
try {
    Set-StrictMode -Version Latest
    Import-Module ([System.IO.Path]::Combine($Racine, 'assistant', 'AssistantJed.psm1')) -Force
    Verifier $true 'module AssistantJed.psm1 chargé en mode strict'
} catch { Verifier $false "module non chargé : $($_.Exception.Message)"; Terminer }
Verifier (-not (Test-LinuxJed)) 'Windows reconnu (Test-LinuxJed faux)'
Verifier ((Get-MoteurPowerShellJed) -eq 'powershell.exe') 'les scripts seront lancés par powershell.exe (5.1)'
$temp = Get-DossierTemporaireJed -Nom 'essai'
Verifier ($temp -like "$([System.IO.Path]::GetTempPath().TrimEnd('\'))*" -and $temp -notmatch 'J-ed-\d+') "dossier temporaire de Windows, sans numéro de compte ($temp)"
Verifier ((Compare-VersionJed '2.0.3' '2.0.2') -eq 1 -and (Compare-VersionJed '2.0.2' '2.0.10') -eq -1) 'comparaison des versions'
Verifier ((Test-AdresseProxyJed 'http://proxy.exemple.fr:3128').Ok -and -not (Test-AdresseProxyJed 'proxy sans forme').Ok) 'contrôle d''une adresse de proxy'
Verifier ((Join-ArgumentsJed @('-File', 'C:\Dossier avec espace\a.ps1', 'x"y')) -eq '-File "C:\Dossier avec espace\a.ps1" "x\"y"') 'arguments écrits selon les règles de Windows'
$secret = [System.IO.Path]::Combine($Dossier, 'secret-fictif.env')
Set-Content -LiteralPath $secret -Value 'CLE=fictive' -Encoding UTF8
try { Protect-FichierSecretJed $secret; Verifier $true 'Protect-FichierSecretJed sans effet ni erreur sous Windows (chmod est propre à Linux)' }
catch { Verifier $false "Protect-FichierSecretJed : $($_.Exception.Message)" }
try {
    $faits = Get-FaitsSystemeJed
    # Test-PrerequisJed renvoie une liste protégée (,$liste) : la parcourir, ne pas l'entourer de @() (piège du lot 1).
    $controles = @(Test-PrerequisJed $faits | ForEach-Object { $_ })
    $controles | ForEach-Object { Write-Host "    [$($_.Niveau)] $($_.Libelle) : $($_.Detail)" }
    Verifier ($controles.Count -ge 4) "prérequis de Windows évalués sans exception ($($controles.Count) points)"
} catch { Verifier $false "prérequis : $($_.Exception.Message)" }
Set-StrictMode -Off

# --- W3 docker-compose.yml lu par 5.1 ------------------------------------------------------------------------
Etape 'W3 docker-compose.yml : docker compose config, puis ConvertFrom-Json de Windows PowerShell 5.1'
$copie = [System.IO.Path]::Combine($Dossier, 'config')
New-Item -ItemType Directory -Force -Path $copie | Out-Null
Copy-Item -LiteralPath ([System.IO.Path]::Combine($Racine, 'docker-compose.yml')) -Destination $copie
$modele = Get-Content -LiteralPath ([System.IO.Path]::Combine($Racine, '.env.example')) -Encoding UTF8
$modele | ForEach-Object { if ($_ -match '^COMPOSE_PROJECT_NAME=') { 'COMPOSE_PROJECT_NAME=jed-essai-win' } else { $_ } } |
    Set-Content -LiteralPath ([System.IO.Path]::Combine($copie, '.env')) -Encoding UTF8
foreach ($d in @('docker')) { $s = [System.IO.Path]::Combine($Racine, $d); if (Test-Path -LiteralPath $s) { Copy-Item -LiteralPath $s -Destination $copie -Recurse } }
$cfg = Invoke-DockerJed -Dossier $copie -Arguments @('compose', '--profile', 'argos', '--profile', 'ollama', 'config', '--format', 'json')
if ($cfg.Code -ne 0) { Write-Host $cfg.Texte }
Verifier ($cfg.Code -eq 0) "docker compose config (code $($cfg.Code))"
$objet = $null
try { $objet = $cfg.Texte | ConvertFrom-Json } catch { Write-Host "    $($_.Exception.Message)" }
Verifier ($null -ne $objet) 'configuration lisible par ConvertFrom-Json de 5.1'
if ($objet) {
    $services = @($objet.services.PSObject.Properties | ForEach-Object { $_.Name })
    $limites = @($services | Where-Object {
        $l = $objet.services.$_.logging
        $l -and $l.driver -eq 'json-file' -and $l.options.'max-size' -eq '10m' -and "$($l.options.'max-file')" -eq '3'
    })
    Write-Host "    services : $($services -join ', ')"
    Verifier ($services.Count -ge 7 -and $limites.Count -eq $services.Count) "journaux limités pour chaque service ($($limites.Count) sur $($services.Count))"
}

# --- W4 Archives d'essai sous 5.1 ---------------------------------------------------------------------------
Etape 'W4 Archives d''essai fabriquées sous Windows PowerShell 5.1'
$Archives = [System.IO.Path]::Combine($Dossier, 'archives')
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File ([System.IO.Path]::Combine($Racine, 'tests', 'outils', 'archives-essai.ps1')) -Version $Version -Sortie $Archives 2>&1 | Out-Host
$Normale = [System.IO.Path]::Combine($Archives, "japon-explorateur-$Version-essai.zip")
$e = Test-EmpreinteJed -Archive $Normale -Empreinte "$Normale.sha256"
Verifier ($LASTEXITCODE -eq 0 -and $e.Ok) 'archive normale et son empreinte, contrôlée par l''assistant'
Verifier ((Get-VersionArchiveJed $Normale) -eq $Version) "l'assistant lit la version de l'archive ($Version)"
if (-not $e.Ok) { Terminer }

# --- Une installation arrêtée (jamais démarrée : le Docker de cette machine ne fait pas tourner J-ed) -------
$Install = [System.IO.Path]::Combine($Dossier, 'jed-essai-win')
Expand-Archive -LiteralPath $Normale -DestinationPath ([System.IO.Path]::Combine($Dossier, 'decompresse')) -Force
Move-Item -LiteralPath ([System.IO.Path]::Combine($Dossier, 'decompresse', "japon-explorateur-$Version")) -Destination $Install
$modele | ForEach-Object { if ($_ -match '^COMPOSE_PROJECT_NAME=') { 'COMPOSE_PROJECT_NAME=jed-essai-win' } elseif ($_ -match '^WEB_PORT=') { 'WEB_PORT=8071' } else { $_ } } |
    Set-Content -LiteralPath ([System.IO.Path]::Combine($Install, '.env')) -Encoding UTF8
$Sauv = [System.IO.Path]::Combine($Dossier, 'sauvegardes-jed-essai-win')
New-Item -ItemType Directory -Force -Path $Sauv | Out-Null
$i = Get-InstallationJed -Dossier $Install
Verifier ($i.Valide -and $i.Nom -eq 'jed-essai-win' -and $i.Version -eq $Version) "l'assistant reconnaît l'installation (nom $($i.Nom), version $($i.Version), état $($i.Etat))"

# --- W5 Vérifier ---------------------------------------------------------------------------------------------
Etape 'W5 « Vérifier » sur une installation arrêtée, lancé comme par la fenêtre'
$r = Lancer-CommeAssistant (New-ArgumentsVerificationJed -Script ([System.IO.Path]::Combine($Install, 'verifier-j-ed.ps1')) -Dossier $Install) 'verifier-arretee'
Verifier ($r.Code -eq 1) "code $($r.Code) (attendu 1 : « Problème détecté », J-ed n'est pas démarré)"
Verifier (Test-SansException $r.Lignes) 'aucune exception de PowerShell, seulement des messages de J-ed'
$m = Get-MessageVerificationJed $r.Code
Verifier ($m.Titre -eq 'Problème détecté') "message de la fenêtre : « $($m.Titre) »"

# --- W6 Mise à jour ------------------------------------------------------------------------------------------
Etape 'W6 Mise à jour d''une installation arrêtée : arrêt propre, rien de modifié'
$avant = (Get-ChildItem -LiteralPath $Install -Recurse -File | Measure-Object).Count
$envAvant = [System.IO.File]::ReadAllText([System.IO.Path]::Combine($Install, '.env'))
# 2.0.3 (R23) : comme la fenêtre, le dossier de la nouvelle version est « nom-version » (Windows PowerShell 5.1).
$inst = Get-InstallationJed -Dossier $Install
$versionArchive = Get-VersionArchiveJed $Normale
$destination = Get-DestinationMiseAJourJed -Installation $inst -Version $versionArchive
Verifier ($versionArchive -eq $Version -and (Split-Path -Leaf $destination) -like "$($inst.Nom)-$Version*" -and -not (Test-Path -LiteralPath $destination)) "dossier proposé pour la nouvelle version : $destination"
$arguments = New-ArgumentsMiseAJourJed -Script ([System.IO.Path]::Combine($Install, 'mettre-a-jour.ps1')) -Archive $Normale -Actuel $Install -DossierSauvegardes $Sauv -Empreinte "$Normale.sha256" -Autres @('-Destination', $destination)
$r = Lancer-CommeAssistant $arguments 'mise-a-jour-arretee'
$m = Get-MessageMiseAJourJed $r.Code
Verifier ($r.Code -eq 1) "code $($r.Code) (attendu 1 : arrêt pendant les contrôles, rien n'a changé) ; fenêtre : « $($m.Titre) »"
Verifier (Test-SansException $r.Lignes) 'aucune exception de PowerShell'
if ($r.Journal -and (Test-Path -LiteralPath $r.Journal)) {
    Verifier ((Get-Content -LiteralPath $r.Journal -Raw -Encoding UTF8) -match 'FIN code=1') "journal de la mise à jour : FIN code=1 ($($r.Journal))"
    Copy-Item -LiteralPath $r.Journal -Destination $Journaux
} else { Verifier $false 'le chemin du journal de la mise à jour est donné' }
Verifier (((Get-ChildItem -LiteralPath $Install -Recurse -File | Measure-Object).Count -eq $avant) -and
    ([System.IO.File]::ReadAllText([System.IO.Path]::Combine($Install, '.env')) -eq $envAvant)) 'installation inchangée (fichiers, .env)'
$nouvelles = @(Get-ChildItem -LiteralPath $Dossier -Directory | Where-Object { $_.Name -like 'japon-explorateur-*' -or $_.FullName -eq $destination })
Verifier ($nouvelles.Count -eq 0) 'aucun dossier de nouvelle version laissé'

# --- W7 Sans Docker du tout ----------------------------------------------------------------------------------
Etape 'W7 Sans Docker du tout (Docker Desktop absent ou arrêté) : message clair, jamais une exception'
$cheminAvant = $env:PATH
$env:PATH = (($env:PATH -split ';') | Where-Object { $_ -and -not (Test-Path -LiteralPath ([System.IO.Path]::Combine($_, 'docker.exe'))) }) -join ';'
try {
    Verifier (-not (Get-Command docker -ErrorAction SilentlyContinue)) 'docker retiré du chemin des programmes'
    $d = Invoke-DockerJed -Arguments @('compose', 'ls')
    Verifier ($d.Code -ne 0 -and (Convert-ErreurDockerJed $d.Texte)) "l'assistant traduit l'absence de Docker ($($d.Code))"
    try { $liste = @(Find-InstallationsJed -Fichier ([System.IO.Path]::Combine($Dossier, 'liste.json'))); Verifier $true "liste des installations sans exception ($($liste.Count))" }
    catch { Verifier $false "liste des installations : $($_.Exception.Message)" }
    $r = Lancer-CommeAssistant (New-ArgumentsVerificationJed -Script ([System.IO.Path]::Combine($Install, 'verifier-j-ed.ps1')) -Dossier $Install) 'verifier-sans-docker'
    Verifier ($r.Code -ne 0 -and (Test-SansException $r.Lignes)) "« Vérifier » sans Docker : code $($r.Code), aucune exception"
    $r = Lancer-CommeAssistant $arguments 'mise-a-jour-sans-docker'
    Verifier ($r.Code -eq 1 -and (Test-SansException $r.Lignes)) "mise à jour sans Docker : code $($r.Code) (attendu 1), aucune exception"
} finally { $env:PATH = $cheminAvant }

# --- W8 Mode réseau local : pare-feu et types de réseau de Windows (2.0.4, lot 2b) ---------------------------
# Machine jetable de GitHub (en administrateur) : la VRAIE règle du pare-feu est créée, sur un port d'essai (18443)
# pour ne jamais ressembler à celle d'une vraie installation.
Etape 'W8 Mode réseau local : règle du pare-feu de Windows, types de réseau, certificat, « Vérifier »'
$PortEssai = 18443
try {
    $pf = Get-PareFeuReseauJed $PortEssai
    Verifier ($pf.Gere -and -not $pf.Presente) "pare-feu de Windows lu : règle « $($pf.Nom) » absente au départ"
    if (Test-AdministrateurJed) {
        $c = Set-PareFeuReseauJed $PortEssai
        Verifier ($c.Ok -and $c.Creee) "règle créée : $($c.Message)"
        $regle = @(Get-NetFirewallRule -DisplayName $pf.Nom -ErrorAction SilentlyContinue)
        $filtre = $null
        if ($regle.Count -eq 1) { $filtre = $regle[0] | Get-NetFirewallPortFilter }
        Verifier ($regle.Count -eq 1 -and "$($regle[0].Profile)" -eq 'Private' -and "$($regle[0].Direction)" -eq 'Inbound' -and
            "$($regle[0].Action)" -eq 'Allow' -and "$($filtre.Protocol)" -eq 'TCP' -and "$($filtre.LocalPort)" -eq "$PortEssai") `
            "règle conforme : entrée, TCP $PortEssai, réseaux privés seulement, nom avec son tiret « – » intact"
        $d = Set-PareFeuReseauJed $PortEssai
        Verifier ($d.Ok -and -not $d.Creee -and $d.Message -match 'existe déjà') 'deuxième fois : rien n''est recréé'
    } else {
        Write-Host '::notice::W8 : pas en administrateur, création de la règle non essayée (fenêtre de Windows impossible ici).'
    }
    $profils = Get-ProfilsReseauJed
    $profils.Keys | ForEach-Object { Write-Host "    réseau « $_ » : $($profils[$_])" }
    $adr = Get-AdressesOrdinateurJed
    $adr.Ips | ForEach-Object { Write-Host "    adresse $($_.Adresse) (carte « $($_.Carte) »)" }
    $avis = @(Get-AvisReseauJed -Cartes @($profils.Keys) -Port $PortEssai)
    Verifier $true "types de réseau, adresses et avertissements lus sans exception ($($profils.Count) réseau(x), $($avis.Count) avertissement(s))"
    # Certificat : un certificat racine de Windows, écrit en PEM comme celui de Caddy ; empreintes lues par .NET Framework.
    # 2.0.4 (Essais du 04/12) : pas « $racine », qui est le même nom que $Racine (dossier du dépôt) pour PowerShell.
    $certRacine = Get-ChildItem Cert:\LocalMachine\Root | Select-Object -First 1
    $cert = [System.IO.Path]::Combine($Dossier, 'J-ed-certificat-reseau-jed-essai-win.crt')
    [System.IO.File]::WriteAllText($cert, "-----BEGIN CERTIFICATE-----`n" + [Convert]::ToBase64String($certRacine.RawData, 'InsertLineBreaks') + "`n-----END CERTIFICATE-----`n")
    $e = Get-EmpreintesCertificatJed $cert
    Verifier ($null -ne $e -and $e.Sha1 -eq $certRacine.Thumbprint) "empreinte SHA-1 du certificat lue comme Windows l'affiche ($($e.Sha1))"
    $lisez = New-LisezMoiReseauJed -Certificat $cert -Adresses @("https://pc-essai.local:$PortEssai") -NomInstallation 'jed-essai-win' -Port $PortEssai
    $html = [System.IO.File]::ReadAllText($lisez)
    Verifier ($html.Contains($e.Sha256) -and $html.Contains('Autorités de certification racines de confiance')) "mode d'emploi écrit en UTF-8 : $lisez"
} catch { Verifier $false "W8 : $($_.Exception.Message)" }
# « Vérifier » d'une installation arrêtée, déclarée ouverte au réseau : relais arrêté, règle du pare-feu lue.
try {
    $ipEssai = "$(@(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notlike '127.*' } | Select-Object -First 1).IPAddress)"
    Add-Content -LiteralPath ([System.IO.Path]::Combine($Install, '.env')) -Encoding UTF8 -Value @(
        'JED_RESEAU=true', 'COMPOSE_PROFILES=reseau', "JED_RESEAU_PORT=$PortEssai",
        "JED_RESEAU_ADRESSES=https://pc-essai.local:$PortEssai, https://${ipEssai}:$PortEssai, https://localhost:$PortEssai",
        "JED_RESEAU_SNI=$ipEssai")
    $r = Lancer-CommeAssistant (New-ArgumentsVerificationJed -Script ([System.IO.Path]::Combine($Install, 'verifier-j-ed.ps1')) -Dossier $Install) 'verifier-reseau'
    Verifier (Test-SansException $r.Lignes) '« Vérifier », mode réseau : aucune exception de PowerShell'
    $texte = $r.Lignes -join "`n"
    # 2.0.4 (Essais du 04/12) : la ligne s'appelle « Docker Desktop » sous Windows ; sans ce mot, un Docker arrêté
    # sur la machine de GitHub faisait échouer ces contrôles au lieu de les sauter.
    if ($texte -match '== 2\. Docker' -and $texte -notmatch '\[Problème\] Docker( Desktop)? :') {
        Verifier ($texte -match 'Réseau local : ouvert dans \.env, mais le relais \(caddy\) est arrêté') '« Vérifier » : relais arrêté signalé'
        if (Test-AdministrateurJed) {
            Verifier ($texte -match "\[OK\] Pare-feu de Windows : règle « J-ed – réseau local \(port $PortEssai\) » présente") '« Vérifier » : règle du pare-feu reconnue'
        }
        Verifier ($texte -notmatch '\[À surveiller\] Adresse IP') '« Vérifier » : adresse IP inchangée'
    } else {
        Write-Host '::notice::W8 : Docker ne répond pas ici, les lignes du réseau local de « Vérifier » ne sont pas atteintes.'
    }
} catch { Verifier $false "W8, « Vérifier » : $($_.Exception.Message)" }

# --- W9 Origine d'une sauvegarde (2.0.4, lot 3) ------------------------------------------------------------
# Lecture du manifeste par Windows PowerShell 5.1, dans une archive faite par le tar de Windows (bsdtar).
Etape 'W9 Origine d''une sauvegarde lue par l''assistant (manifeste dans le .tar)'
try {
    $dossierTar = [System.IO.Path]::Combine($Dossier, 'sauvegarde-essai')
    New-Item -ItemType Directory -Force -Path $dossierTar | Out-Null
    [System.IO.File]::WriteAllBytes([System.IO.Path]::Combine($dossierTar, 'database.dump'), (New-Object byte[] 1048593))
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($dossierTar, 'manifest.json'),
        '{"application_version": "2.0.4", "systeme": "windows", "installation": "jed-essai-win", "created_at": "2026-12-03T05:10:00+00:00"}')
    $tarEssai = [System.IO.Path]::Combine($Dossier, 'sauvegarde-20261203-061000-full-2.0.4-windows.tar')
    & tar.exe -cf $tarEssai -C $dossierTar database.dump manifest.json
    Verifier ($LASTEXITCODE -eq 0) 'archive .tar faite par le tar de Windows'
    $o = Get-OrigineSauvegardeJed $tarEssai
    Verifier ($o.Lu -and $o.Version -eq '2.0.4' -and $o.Systeme -eq 'windows' -and $o.Installation -eq 'jed-essai-win') "origine lue : $($o.Texte)"
} catch { Verifier $false "W9 : $($_.Exception.Message)" }

# --- W10 Clés secrètes d'un dossier de migration (2.0.4, lot 3b) -------------------------------------------
# Windows PowerShell 5.1 (.NET Framework) : chiffrement par mot de passe (PBKDF2-SHA256, AES, HMAC), et lecture d'un
# fichier chiffré sous Linux (tests/fixtures/migration, clés fictives).
Etape 'W10 Clés secrètes d''un dossier de migration : chiffrées par mot de passe, relues sous Windows PowerShell 5.1'
try {
    $j = Protect-TexteMotDePasseJed "DJANGO_SECRET_KEY=fictive`nAI_KEYS_ENCRYPTION_KEY=fictive=`n" 'mot-de-passe-essai-windows'
    $u = Unprotect-TexteMotDePasseJed $j 'mot-de-passe-essai-windows'
    Verifier ($u.Ok -and $u.Texte.Contains('AI_KEYS_ENCRYPTION_KEY=fictive=')) 'chiffré puis relu avec le bon mot de passe'
    Verifier ((Unprotect-TexteMotDePasseJed $j 'mauvais').Message -eq 'Mot de passe incorrect.') 'mauvais mot de passe reconnu'
    $fixture = [System.IO.File]::ReadAllText([System.IO.Path]::Combine($Racine, 'tests', 'fixtures', 'migration', 'cles-secretes.jed'))
    $v = Unprotect-TexteMotDePasseJed $fixture 'mot-de-passe-fictif-des-tests'
    Verifier ($v.Ok -and $v.Texte.Contains('AI_KEYS_ENCRYPTION_KEY=hifh3TxoJnRl9jVI7BqIrVRJ7e1DNU-dF_kCws0JKLw=')) 'fichier chiffré sous Linux relu sous Windows'
} catch { Verifier $false "W10 : $($_.Exception.Message)" }

Etape 'W11 Ménage : un dossier envoyé à la Corbeille de Windows (récupérable), jamais effacé pour de bon'
try {
    $dossierMenage = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), 'jed-menage-essai-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void](New-Item -ItemType Directory -Path $dossierMenage)
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($dossierMenage, 'fichier-fictif.txt'), 'essai')
    Verifier ((Test-CorbeilleJed $dossierMenage) -eq '') "le disque du dossier temporaire a une Corbeille ($([System.IO.Path]::GetPathRoot($dossierMenage)))"
    $r = Send-CorbeilleJed $dossierMenage
    Verifier ($r.Ok -and -not (Test-Path -LiteralPath $dossierMenage)) "dossier envoyé à la Corbeille ($($r.Message))"
    $nomMenage = Split-Path -Leaf $dossierMenage
    $dansCorbeille = @((New-Object -ComObject Shell.Application).NameSpace(10).Items() | Where-Object { $_.Name -eq $nomMenage })
    Verifier ($dansCorbeille.Count -ge 1) 'il est bien dans la Corbeille (récupérable)'
    Verifier ((Send-CorbeilleJed ([System.IO.Path]::Combine($dossierMenage, 'absent'))).Ok -eq $false) 'dossier absent : refusé, sans erreur'
} catch { Verifier $false "W11 : $($_.Exception.Message)" }

# --- W12 Démarrage de Docker avec Windows (2.0.5, lot 3, D5) ---------------------------------------------------------
# Windows PowerShell 5.1 : lecture du réglage de Docker Desktop (ConvertFrom-Json de .NET Framework), fichier jamais
# modifié ; prérequis relevés sur la vraie machine sans exception (Docker Desktop absent des machines de GitHub).
Etape 'W12 Démarrage avec Windows : réglage de Docker Desktop lu (jamais modifié), prérequis sans exception'
try {
    $dossierReglages = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), 'jed-docker-essai-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void](New-Item -ItemType Directory -Path $dossierReglages)
    $reglage = [System.IO.Path]::Combine($dossierReglages, 'settings-store.json')
    [System.IO.File]::WriteAllText($reglage, '{"AutoStart": true, "Autre": {"x": 1}}')
    $avant = [System.IO.File]::ReadAllBytes($reglage)
    Verifier ((Get-DemarrageDockerDesktopJed $dossierReglages) -eq $true) 'settings-store.json : AutoStart vrai lu'
    Verifier ([Convert]::ToBase64String([System.IO.File]::ReadAllBytes($reglage)) -eq [Convert]::ToBase64String($avant)) 'réglage de Docker Desktop non modifié'
    Remove-Item -LiteralPath $reglage
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($dossierReglages, 'settings.json'), '{"autoStart": false}')
    Verifier ((Get-DemarrageDockerDesktopJed $dossierReglages) -eq $false) 'settings.json (anciennes versions) : autoStart faux lu'
    Verifier ($null -eq (Get-DemarrageDockerDesktopJed ([System.IO.Path]::Combine($dossierReglages, 'absent')))) 'réglage introuvable : inconnu'
    $faitsW12 = Get-FaitsSystemeJed -Dossier "$env:SystemDrive\"
    $controlesW12 = @(Test-PrerequisJed $faitsW12)
    Verifier ($controlesW12.Count -gt 0) "prérequis relevés ($(@($controlesW12 | ForEach-Object { "$($_.Cle)=$($_.Niveau)" }) -join ', '))"
} catch { Verifier $false "W12 : $($_.Exception.Message)" }

# --- W13 Désinstaller : raccourcis de Windows (2.0.5, lot 4) ---------------------------------------------------------
# Windows PowerShell 5.1 : les raccourcis « J-ed - <nom> » (.url) et « Assistant J-ed » (.lnk, cible lue par
# WScript.Shell) sont retrouvés dans des dossiers d'essai, jamais sur le vrai Bureau de la machine.
Etape 'W13 Désinstaller : raccourcis « J-ed - nom » et « Assistant J-ed » retrouvés (dossiers d''essai)'
try {
    $dossiersW13 = @([System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), 'jed-bureau-essai-' + [guid]::NewGuid().ToString('N').Substring(0, 8)))
    $instW13 = Get-InstallationJed -Dossier $Install
    $faitsW13 = New-RaccourcisJed $instW13 $Racine -Dossiers $dossiersW13
    Verifier (@($faitsW13).Count -ge 2) "raccourcis d'essai créés ($(@($faitsW13).Count))"
    $siensW13 = Get-RaccourcisInstallationJed $instW13 -Dossiers $dossiersW13
    Verifier (@($siensW13).Count -eq 1 -and "$($siensW13[0])".EndsWith('.url')) "raccourci « $(Get-NomRaccourciJed $instW13) » retrouvé"
    $assistantsW13 = Get-RaccourcisAssistantJed -Dossiers $dossiersW13
    Verifier (@($assistantsW13).Count -eq 1 -and (Get-CleCheminJed $assistantsW13[0].Cible) -eq (Get-CleCheminJed $Racine)) "« Assistant J-ed » : cible lue ($($assistantsW13[0].Cible))"
} catch { Verifier $false "W13 : $($_.Exception.Message)" }

Terminer
