<#
.SYNOPSIS
    Assistant J-ed en mode texte (Linux, 2.0.3) : le « jumeau » de la fenêtre de l'assistant Windows.

.DESCRIPTION
    Décision D2 du 26 novembre 2026 : sous Linux, l'assistant est un menu dans le terminal, avec les mêmes
    fonctions, les mêmes noms et le même ordre que la fenêtre de Windows. Il s'appuie sur le MÊME module
    (assistant/AssistantJed.psm1) : une seule logique, deux présentations. Il ne fait aucune opération lui-même :
    il lance les scripts de J-ed (installer-j-ed.ps1, verifier-j-ed.ps1…) et lit ce qu'ils rendent, comme le décrit
    docs/contrat-scripts.md.

    Se lance par j-ed.sh (à la racine du dossier de J-ed), qui vérifie PowerShell 7 et refuse root.
    Les réponses peuvent venir d'un autre programme (entrée standard) : c'est ainsi qu'il est testé.

    Lot 1 de la 2.0.3 : accueil, liste des installations, Nouvelle installation, Démarrer, Arrêter, Ouvrir J-ed,
    Vérifier, Ajouter une installation, Voir les prérequis, Créer une sauvegarde, Dossier des sauvegardes.
    Lot 2 : Mettre à jour une installation (mise à jour sûre, par le mettre-a-jour.ps1 de la nouvelle version).
    Lot 3 : Créer les raccourcis (menu Applications), Ça ne marche pas, et le reste des Opérations de maintenance
    (Restaurer une sauvegarde, Mot de passe oublié, Vérifier la migration, Réinitialiser l'essai). Lot 4 : Aide (page
    AVANT-DE-COMMENCER-LINUX.html).
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
$OutputEncoding = [System.Text.Encoding]::UTF8
$Racine = Split-Path -Parent $PSScriptRoot
Import-Module ([System.IO.Path]::Combine($PSScriptRoot, 'AssistantJed.psm1')) -Force
$script:Liste = Get-FichierListeJed
$script:Installations = @()

# --- Affichage et réponses ---------------------------------------------------------------------------------

$script:Couleurs = @{ ok = 'Green'; attention = 'Yellow'; erreur = 'Red' }
$script:Etiquettes = @{ ok = 'OK'; attention = 'Attention'; erreur = 'Problème' }

function Write-Titre([string]$Texte) {
    Write-Host ''
    Write-Host "== $Texte" -ForegroundColor Cyan
}

function Write-Niveau([string]$Niveau, [string]$Texte) {
    $c = $script:Couleurs[$Niveau]
    if (-not $c) { $c = 'White' }
    Write-Host $Texte -ForegroundColor $c
}

function Read-Ligne([string]$Question, [string]$ParDefaut = '') {
    <# Une réponse (la valeur proposée si l'on appuie seulement sur Entrée). Fin de l'entrée : on quitte. #>
    $invite = $Question
    if ($ParDefaut) { $invite += " [$ParDefaut]" }
    Write-Host -NoNewline "$invite : "
    $l = [Console]::In.ReadLine()
    if ($null -eq $l) {
        Write-Host ''
        Write-Host 'Fin de l''assistant.'
        exit 0
    }
    if ([Console]::IsInputRedirected) { Write-Host $l }   # trace lisible quand les réponses viennent d'un programme
    $l = $l.Trim()
    if (-not $l) { return $ParDefaut }
    return $l
}

function Read-OuiNon([string]$Question, [bool]$ParDefaut = $true) {
    $d = 'o/N'
    if ($ParDefaut) { $d = 'O/n' }
    while ($true) {
        $r = (Read-Ligne "$Question ($d)").ToLowerInvariant()
        if (-not $r) { return $ParDefaut }
        if ($r -in @('o', 'oui', 'y', 'yes')) { return $true }
        if ($r -in @('n', 'non', 'no')) { return $false }
        Write-Host 'Répondez o (oui) ou n (non).'
    }
}

$script:ChoixEnAttente = ''

function Wait-Entree {
    <# 2.0.3 (recette du 30/11, R2) : un numéro tapé ici, au lieu de la seule touche Entrée, est le choix suivant du
       menu qui s'affiche ensuite (il n'est plus perdu). #>
    $l = Read-Ligne 'Appuyez sur Entrée pour revenir au menu'
    if ($l -match '^\s*(\d{1,2})\s*$') { $script:ChoixEnAttente = $Matches[1] }
}

function Read-Choix {
    <# Choix d'un menu : celui tapé à « Appuyez sur Entrée… » s'il y en a un, sinon la question habituelle. #>
    if ($script:ChoixEnAttente) {
        $c = $script:ChoixEnAttente
        $script:ChoixEnAttente = ''
        Write-Host "Votre choix : $c (tapé à l'étape précédente)"
        return $c
    }
    return (Read-Ligne 'Votre choix')
}

function Write-Ligne([string]$Ligne) {
    # Lignes des scripts lancés : les étapes ressortent.
    if ($Ligne -match '^== ') { Write-Host $Ligne -ForegroundColor Cyan }
    elseif ($Ligne -match '^ARR.{1,3}T : ') { Write-Host $Ligne -ForegroundColor Red }
    else { Write-Host $Ligne }
}

function Show-Resultat([string]$Niveau, [string]$Titre, [string]$Texte) {
    Write-Host ''
    Write-Niveau $Niveau "$($script:Etiquettes[$Niveau]) — $Titre"
    if ($Texte) { foreach ($l in ($Texte -split "`n")) { Write-Host "  $l" } }
}

function Show-ErreurDocker([string]$Texte) {
    $e = Convert-ErreurDockerJed $Texte
    if ($e) {
        Write-Host "  $($e.Explication)" -ForegroundColor Yellow
        Write-Host "  $($e.Solution)"
    } elseif ($Texte) {
        foreach ($l in @($Texte -split "`n" | Select-Object -Last 8)) { Write-Host "  $l" }
    }
}

function Open-AdresseJed([string]$Cible) {
    <# Ouvre une adresse ou un dossier avec le programme habituel d'Ubuntu (xdg-open), et l'affiche toujours. #>
    Write-Host "  $Cible"
    if (Get-Command xdg-open -ErrorAction SilentlyContinue) {
        # 2.0.3 (recette du 01/12, R19) : les messages du navigateur (« Gtk-Message… ») ne s'affichent plus dans le
        # menu, où ils faisaient croire qu'il attendait quelque chose. Lancé sans attendre, sorties vers /dev/null.
        try {
            $p = New-Object System.Diagnostics.ProcessStartInfo 'sh'
            foreach ($a in @('-c', 'xdg-open "$1" >/dev/null 2>&1 &', 'sh', $Cible)) { $p.ArgumentList.Add($a) }
            $p.UseShellExecute = $false
            [System.Diagnostics.Process]::Start($p) | Out-Null
        } catch { }
    }
}

# --- Installations -----------------------------------------------------------------------------------------

function Update-Installations {
    # Find-InstallationsJed renvoie toujours un tableau (même vide ou d'un seul élément) : pas de @() autour.
    $script:Installations = Find-InstallationsJed -Fichier $script:Liste
}

function Show-Installations {
    Write-Host ''
    Write-Host 'Vos installations :' -ForegroundColor White
    if ($script:Installations.Count -eq 0) {
        Write-Host '  (aucune pour l''instant : choisissez « 2. Nouvelle installation »)'
        return
    }
    $n = 1
    foreach ($i in $script:Installations) {
        if ($i.Valide) {
            $sauv = Get-DerniereSauvegardeJed $i
            $texteSauv = 'aucune sauvegarde copiée'
            if ($sauv) { $texteSauv = "sauvegarde : $(Format-AncienneteJed $sauv.Jours)" }
            # 2.0.3 (recette du 30/11, R1) : la sauvegarde passe à la ligne suivante, pour tenir dans 80 colonnes.
            Write-Host ("  [{0}] {1,-24} {2,-10} port {3,-6} {4}" -f $n, $i.Nom, $i.Version, $i.Port, $i.Etat)
            Write-Host ("      {0}" -f $texteSauv)
            Write-Host ("      {0}" -f $i.Dossier) -ForegroundColor DarkGray
            if (@($i.Melange).Count) {
                # 2.0.5 (R20) : une seule ligne par installation ; l'avertissement dit d'où viennent les autres conteneurs.
                Write-Host ("      Attention : dossiers mélangés, des conteneurs viennent aussi de {0}." -f (@($i.Melange) -join ' ; ')) -ForegroundColor Yellow
                Write-Host '      Choisissez cette installation (par exemple 3. Démarrer) : l''assistant propose de la remettre en ordre.' -ForegroundColor Yellow
            }
        } else {
            Write-Host ("  [{0}] {1} : {2}" -f $n, $i.Dossier, $i.Probleme) -ForegroundColor DarkGray
        }
        $n++
    }
}

function Confirm-Melange($Installation) {
    <# 2.0.5 (R20, recette 2.0.4) : des conteneurs de cette installation viennent d'un autre dossier (« docker compose
       up -d » lancé depuis un ancien dossier). La remise en ordre est proposée (Oui par défaut). Renvoie $true pour
       continuer avec l'installation, $false si elle vient d'être remise en ordre (revenir au menu). #>
    if (-not @($Installation.Melange).Count) { return $true }
    Write-Host ''
    Write-Host "Des conteneurs de « $($Installation.Nom) » viennent d'un autre dossier que son dossier en service (dossiers mélangés) :" -ForegroundColor Yellow
    foreach ($d in @($Installation.Melange)) { Write-Host "  $d" -ForegroundColor Yellow }
    Write-Host "Dossier en service : $($Installation.Dossier)"
    Write-Host 'La remise en ordre recrée les conteneurs depuis le dossier en service (une à deux minutes) ; les données ne sont pas touchées.'
    if (-not (Read-OuiNon 'Remettre en ordre maintenant ?' $true)) { return $true }
    $r = Repair-MelangeJed $Installation -SurLigne { param($l) Write-Ligne $l }
    if ($r.Ok) { Show-Resultat 'ok' 'Remis en ordre' $r.Message } else { Show-Resultat 'erreur' 'Remise en ordre incomplète' $r.Message }
    Wait-Entree
    Update-Installations
    return $false
}

function Select-Installation([string]$Pour, [switch]$Facultatif, [string]$SensDeZero = 'retour') {
    <# Installation choisie (valide), ou $null. Une seule installation : elle est prise d'office.
       -Facultatif (« Ça ne marche pas », « Restaurer ») : aucune installation n'est pas une erreur.
       2.0.3 (recette du 01/12, R24) : -SensDeZero dit ce que veut dire 0 (« retour » par défaut) ; une question
       facultative ne propose aucune installation par défaut (Entrée ne choisit rien par mégarde). #>
    $valides = @($script:Installations | Where-Object { $_.Valide -and -not $_.Ancien })
    if ($valides.Count -eq 0) {
        if ($Facultatif) { return $null }
        Write-Host 'Aucune installation : choisissez d''abord « 2. Nouvelle installation » ou « 8. Ajouter une installation… ».' -ForegroundColor Yellow
        return $null
    }
    if ($valides.Count -eq 1) {
        Write-Host "Installation : $($valides[0].Nom) ($($valides[0].Dossier))"
        if (-not (Confirm-Melange $valides[0])) { return $null }
        return $valides[0]
    }
    # 2.0.3 (recette du 01/12, R16) : après un « non » à l'avertissement de l'ancien dossier, le numéro est redemandé
    # (au lieu de passer à la question suivante comme si aucune installation n'avait été choisie).
    # 2.0.3 (recette du 01/12, R17, demande de l'utilisateur) : les installations proposées sont rappelées juste
    # au-dessus de la question, avec le numéro de la liste d'accueil (les anciens dossiers ne sont pas proposés).
    # 2.0.3 (recette du 01/12, R21, idée de l'utilisateur) : l'assistant lancé depuis le dossier d'une installation
    # (son j-ed.sh) propose celle-ci : Entrée la choisit ; un autre numéro choisit une autre installation.
    $parDefaut = ''
    $cleIci = Get-CleCheminJed $Racine
    Write-Host ''
    for ($n = 0; $n -lt $script:Installations.Count; $n++) {
        $x = $script:Installations[$n]
        if (-not $x.Valide -or $x.Ancien) { continue }
        $marque = ''
        if ((Get-CleCheminJed $x.Dossier) -eq $cleIci) {
            $marque = '   ← celle de cet assistant'
            if (-not $Facultatif) { $parDefaut = "$($n + 1)" }
        }
        Write-Host ("  [{0}] {1,-24} {2,-10} port {3,-6} {4}{5}" -f ($n + 1), $x.Nom, $x.Version, $x.Port, $x.Etat, $marque)
        Write-Host "      $($x.Dossier)" -ForegroundColor DarkGray
    }
    while ($true) {
        $r = Read-Ligne "Numéro de l'installation $Pour (0 : $SensDeZero)" $parDefaut
        $num = 0
        # 2.0.3 (recette du 01/12, R22) : une réponse qui n'est pas un numéro de la liste (par exemple une archive
        # glissée trop tôt) est signalée et la question reposée ; seuls « 0 » et Entrée seule reviennent en arrière.
        if (-not $r -or $r.Trim() -eq '0') { return $null }
        if (-not [int]::TryParse($r.Trim(), [ref]$num) -or $num -lt 1 -or $num -gt $script:Installations.Count) {
            Write-Host "Réponse non comprise : tapez un numéro de la liste ci-dessus (0 : $SensDeZero)." -ForegroundColor Yellow
            continue
        }
        $i = $script:Installations[$num - 1]
        if (-not $i.Valide) { Write-Host "Ce dossier n'est pas une installation utilisable : $($i.Probleme)" -ForegroundColor Yellow; return $null }
        if ($i.Ancien) {
            # 2.0.3 (recette du 01/12, R14) : comme la fenêtre Windows (2.0.2-rc5, R10). L'ancien dossier, gardé après une
            # mise à jour, partage les données de la version en service : le démarrer ou le mettre à jour remplacerait
            # la version en service (et la mise à jour reprendrait son ancien fichier .env). Non par défaut.
            Write-Host "Ce dossier contient une ancienne version de « $($i.Nom) » ($($i.Version)), gardée après une mise à jour." -ForegroundColor Yellow
            Write-Host "La version en service est dans : $($i.Remplacant)" -ForegroundColor Yellow
            Write-Host 'Les deux dossiers utilisent les mêmes données : agir sur l''ancien dossier remplacerait la version en service.' -ForegroundColor Yellow
            Write-Host 'Choisissez plutôt l''autre numéro de la liste.' -ForegroundColor Yellow
            if (-not (Read-OuiNon 'Continuer quand même avec l''ancien dossier ?' $false)) {
                Write-Host "Choisissez un autre numéro (0 : $SensDeZero)."
                continue
            }
        }
        if (-not (Confirm-Melange $i)) { return $null }
        return $i
    }
}

# --- Prérequis ---------------------------------------------------------------------------------------------

function Get-Prerequis {
    return @(Test-PrerequisJed (Get-FaitsSystemeJed -Dossier ([Environment]::GetFolderPath('UserProfile'))))
}

function Show-ResumePrerequis($Controles) {
    $erreurs = @($Controles | Where-Object { $_.Niveau -eq 'erreur' }).Count
    $attentions = @($Controles | Where-Object { $_.Niveau -eq 'attention' }).Count
    if ($erreurs) { Write-Niveau 'erreur' "Prérequis : $erreurs point(s) à régler avant d'installer (choix 9)." }
    elseif ($attentions) { Write-Niveau 'attention' "Prérequis : prêt, $attentions point(s) à surveiller (choix 9)." }
    else { Write-Niveau 'ok' 'Prérequis : tout est prêt.' }
}

function Show-Prerequis {
    Write-Titre 'Prérequis'
    foreach ($c in (Get-Prerequis)) {
        Write-Niveau $c.Niveau ("  [{0}] {1} : {2}" -f $script:Etiquettes[$c.Niveau], $c.Libelle, $c.Detail)
        if ($c.Conseil -and $c.Niveau -ne 'ok') { Write-Host "      → $($c.Conseil)" }
        # Comme le bouton « Comment faire ? » de la fenêtre : la partie du guide qui explique ce point (lot 4).
        if ($c.Niveau -ne 'ok' -and $c.Aide) { Write-Host "      Comment faire ? file://$([System.IO.Path]::Combine($Racine, $c.Aide))" -ForegroundColor DarkGray }
    }
    Wait-Entree
}

# --- Opérations courantes ----------------------------------------------------------------------------------

function Invoke-Action([string]$Action, [string]$Libelle, [string]$Fin) {
    $i = Select-Installation "à $($Libelle.ToLowerInvariant())"
    if (-not $i) { return }
    Write-Titre "$Libelle « $($i.Nom) »"
    $r = Invoke-DockerJed $i.Dossier (Get-CommandeActionJed $Action) -SurLigne { param($l) Write-Ligne $l }
    if ($r.Code -eq 0) { Show-Resultat 'ok' "$Libelle : fait" $Fin }
    else { Show-Resultat 'erreur' "$Libelle : impossible" ''; Show-ErreurDocker $r.Texte }
    Wait-Entree
}

function Open-Installation {
    $i = Select-Installation 'à ouvrir'
    if (-not $i) { return }
    if ($i.Etat -ne 'en marche') {
        Write-Host "« $($i.Nom) » est arrêtée : choisissez d'abord « 3. Démarrer »." -ForegroundColor Yellow
        Wait-Entree
        return
    }
    Write-Host 'Ouverture dans le navigateur :'
    Open-AdresseJed (Get-AdresseJed $i)
    Wait-Entree
}

function Start-Verification {
    $i = Select-Installation 'à vérifier'
    if (-not $i) { return }
    $tests = Read-OuiNon 'Lancer aussi les tests automatiques (3 à 10 minutes) ?' $false
    $sources = Read-OuiNon 'Tester aussi chaque source en ligne (Internet) ?' $false
    Write-Titre "Vérifier « $($i.Nom) »"
    $script = Get-ScriptVerificationJed -Installation $i -DossierAssistant $Racine
    $arguments = New-ArgumentsVerificationJed -Script $script -Dossier $i.Dossier -AvecTests:$tests -AvecSources:$sources
    $x = Invoke-ScriptJed -Arguments $arguments -SurLigne { param($l) Write-Ligne $l }
    $m = Get-MessageVerificationJed $x.Code
    Show-Resultat $m.Niveau $m.Titre $m.Texte
    $rapport = Get-RapportVerificationJed $x.Lignes
    if ($rapport) { Write-Host "  Rapport : $rapport" }
    Wait-Entree
}

function Add-Installation {
    Write-Titre 'Ajouter une installation…'
    # 2.0.4-rc3 (R14) : Read-Chemin, pour un dossier glissé depuis Fichiers (apostrophes retirées).
    $d = Read-Chemin 'Dossier de l''installation (celui qui contient docker-compose.yml ; 0 : retour)'
    if (-not $d -or $d -eq '0') { return }
    if ($d.StartsWith('~')) { $d = [Environment]::GetFolderPath('UserProfile') + $d.Substring(1) }
    $i = Get-InstallationJed $d
    if (-not $i.Valide) {
        Show-Resultat 'attention' 'Dossier non ajouté' $i.Probleme
    } else {
        Add-InstallationListeJed -Fichier $script:Liste -Dossier $i.Dossier
        Show-Resultat 'ok' "Installation « $($i.Nom) » ajoutée" $i.Dossier
    }
    Wait-Entree
}

function Show-Aide {
    $page = [System.IO.Path]::Combine($Racine, 'AVANT-DE-COMMENCER-LINUX.html')
    if (Test-Path -LiteralPath $page) { Write-Host 'Ouverture de l''aide :'; Open-AdresseJed $page; Wait-Entree }
    else { Show-Resultat 'attention' 'Aide absente' "Le fichier AVANT-DE-COMMENCER-LINUX.html manque dans $Racine : téléchargez de nouveau l'archive de J-ed."; Wait-Entree }
}

# --- Opérations de maintenance -----------------------------------------------------------------------------

function Show-Maintenance {
    while ($true) {
        # 2.0.3 (recette du 01/12, R25) : la liste est relue à chaque affichage ; sinon une installation créée ici
        # (« Restaurer » dans une nouvelle installation) n'était proposée qu'après un retour à l'accueil.
        Update-Installations
        Write-Titre 'Opérations de maintenance'
        Write-Host '   1. Créer une sauvegarde        2. Dossier des sauvegardes'
        Write-Host '   3. Restaurer une sauvegarde    4. Mot de passe oublié'
        Write-Host '   5. Vérifier la migration       6. Réinitialiser l''essai'
        Write-Host '   7. Montrer J-ed sur le réseau local (ou Revenir au mode local)'
        Write-Host '   8. Exporter l''installation (vers un autre ordinateur)'
        Write-Host '   9. Importer une installation (dossier de migration)'
        Write-Host '  10. Place occupée (installations, sauvegardes, Docker)'
        Write-Host '  11. Faire du ménage (anciens dossiers, images inutilisées)'
        Write-Host '  12. IA locale : ajouter ou retirer'
        Write-Host '  13. Désinstaller…'
        Write-Host '   0. Retour'
        switch (Read-Choix) {
            '1' { New-Sauvegarde }
            '2' {
                $i = Select-Installation 'dont ouvrir le dossier des sauvegardes'
                if ($i) {
                    if ($i.DossierSauvegardes) { Write-Host 'Dossier des sauvegardes :'; Open-AdresseJed $i.DossierSauvegardes }
                    else { Write-Host 'Pas de dossier des sauvegardes réglé : les sauvegardes restent dans Docker.' -ForegroundColor Yellow }
                    Wait-Entree
                }
            }
            '3' { Restore-Sauvegarde }
            '4' { Reset-MotDePasse }
            '5' { Start-VerificationMigration }
            '6' { Reset-Essai }
            '7' { Show-ReseauLocal }
            '8' { Export-Installation }
            '9' { Import-Installation }
            '10' { Show-PlaceOccupee }
            '11' { Start-Menage }
            '12' { Set-IaLocale }
            '13' { Uninstall-Installation }
            '0' { return }
            default { Write-Host 'Choix inconnu.' }
        }
    }
}

# --- Désinstaller (2.0.5, lot 4) ----------------------------------------------------------------------------------

function Uninstall-Installation {
    <# Comme la fenêtre : récapitulatif, (a) en gardant les données ou (b) tout effacer, dernière sauvegarde au choix
       (dossier de migration ou copie), confirmations tapées, puis sauvegarde et désinstallation. #>
    $i = Select-Installation 'à désinstaller'
    if (-not $i) { return }
    if ($i.Etat -ne 'en marche') {
        Show-Resultat 'attention' 'Désinstaller' "« $($i.Nom) » est arrêtée : démarrez-la d'abord (3). La dernière sauvegarde se fait avec J-ed en marche."
        Wait-Entree
        return
    }
    Write-Titre "Désinstaller « $($i.Nom) »"
    Write-Host 'Préparation du récapitulatif (rien n''est modifié)…'
    $plan = Get-PlanDesinstallationJed $i @($script:Installations)
    if (-not $plan.Ok) { Show-Resultat 'erreur' 'Désinstaller' $plan.Raison; Wait-Entree; return }
    foreach ($l in (Format-PlanDesinstallationJed $plan)) {
        if ($l -match '^ATTENTION|^\(b\)') { Write-Host $l -ForegroundColor Yellow } else { Write-Host $l }
    }
    Write-Host ''
    Write-Host '   1. Désinstaller en gardant les données dans Docker (conseillé)'
    Write-Host '   2. Tout effacer : aussi les données de cette installation'
    Write-Host '   0. Retour'
    $quoi = Read-Ligne 'Votre choix (0 : retour)'
    if ($quoi -notin @('1', '2')) { Write-Host 'Rien n''a été fait.'; Wait-Entree; return }
    $tout = ($quoi -eq '2')
    Write-Host ''
    Write-Host 'Dernière sauvegarde (toujours faite d''abord) :'
    Write-Host '   1. Dossier de migration : la sauvegarde et les deux clés secrètes (conseillé, pour réinstaller J-ed ailleurs)'
    Write-Host '   2. Copie de la sauvegarde seulement (les clés d''API ne seront pas lisibles ailleurs)'
    Write-Host '   0. Retour'
    $type = Read-Ligne 'Votre choix (0 : retour)'
    if ($type -notin @('1', '2')) { Write-Host 'Rien n''a été fait.'; Wait-Entree; return }
    $defaut = Get-DossierBureauJed
    if ($i.DossierSauvegardes -and (Test-Path -LiteralPath $i.DossierSauvegardes -PathType Container)) { $defaut = $i.DossierSauvegardes }
    $dest = ''
    while ($true) {
        $dest = Read-Chemin 'Où la mettre (clé USB, disque externe, dossier des sauvegardes… ; 0 : retour)' $defaut
        if ($dest -eq '0') { Write-Host 'Rien n''a été fait.'; Wait-Entree; return }
        $raison = Test-DestinationSauvegardeFinaleJed $dest $plan
        if (-not $raison) { break }
        Write-Host $raison -ForegroundColor Yellow
    }
    $mdp = ''
    if ($type -eq '1') {
        Write-Host 'Mot de passe (conseillé) : il protège les deux clés secrètes du dossier. Entrée seule : pas de mot de passe.'
        while ($true) {
            $m1 = Read-Secret 'Mot de passe'
            if (-not $m1) {
                if (Read-OuiNon 'Continuer sans mot de passe (gardez alors le dossier en lieu sûr) ?' $false) { break }
                continue
            }
            $m2 = Read-Secret 'Le même, une seconde fois'
            if ($m1 -ceq $m2) { $mdp = $m1; break }
            Write-Host 'Les deux saisies sont différentes : recommencez.' -ForegroundColor Yellow
        }
        $m1 = $null; $m2 = $null
    }
    # Confirmations : nom tapé pour l'installation protégée ; SUPPRIMER pour tout effacer ; sinon oui/non (non par défaut).
    if ($plan.Protegee) {
        Write-Host "« $($i.Nom) » est l'installation protégée (vos données réelles)." -ForegroundColor Yellow
        if ((Read-Ligne "Tapez son nom ($($i.Nom)) pour confirmer") -cne $i.Nom) { $mdp = $null; Write-Host 'Rien n''a été fait.'; Wait-Entree; return }
    }
    if ($tout) {
        Write-Host "Les données de « $($i.Nom) » dans Docker seront effacées POUR DE BON ($(@($plan.Volumes).Count) volume(s), $(Format-TailleJed $plan.TailleVolumes))." -ForegroundColor Yellow
        if ((Read-Ligne 'Tapez SUPPRIMER pour confirmer (toute autre réponse annule)') -cne 'SUPPRIMER') { $mdp = $null; Write-Host 'Rien n''a été fait.'; Wait-Entree; return }
    } elseif (-not (Read-OuiNon "Désinstaller « $($i.Nom) » en gardant ses données, après une dernière sauvegarde ?" $false)) {
        $mdp = $null; Write-Host 'Rien n''a été fait.'; Wait-Entree; return
    }
    Write-Titre "Désinstallation de « $($i.Nom) »"
    $s = Save-SauvegardeFinaleJed $plan.Installation $dest -Migration:($type -eq '1') -MotDePasse $mdp `
        -SurLigne { param($l) Write-Ligne $l } -SurEtape { param($t) Write-Host "== $t" -ForegroundColor Cyan }
    $mdp = $null
    if (-not $s.Ok) { Show-Resultat 'erreur' 'Dernière sauvegarde impossible : rien n''a été désinstallé' $s.Message; Wait-Entree; return }
    Write-Niveau 'ok' $s.Message
    $x = Invoke-DesinstallationJed $plan $s.Chemin -ToutEffacer:$tout -DossierJournal (Split-Path -Parent $plan.Service) `
        -SurLigne { param($l) Write-Ligne $l } -SurEtape { param($t) Write-Host "== $t" -ForegroundColor Cyan }
    if ($x.Journal) { Write-Host "Journal : $($x.Journal)" }
    if ($x.Ok) { Show-Resultat 'ok' 'Désinstallation terminée' "Dernière sauvegarde : $($s.Chemin)" }
    else { Show-Resultat 'attention' 'Désinstallation terminée, avec des éléments gardés' (($x.Gardes) -join "`n") }
    Update-Installations
    Wait-Entree
}

# --- IA locale : ajouter ou retirer (2.0.5, lot 3) --------------------------------------------------------------

function Set-IaLocale {
    <# Comme la fenêtre : ajouter ou retirer l'IA locale de l'installation choisie, depuis son dossier en service. #>
    $i = Select-Installation 'à qui ajouter ou retirer l''IA locale'
    if (-not $i) { return }
    $s = Get-DossierServiceJed $i
    if (-not $s.Ok) { Show-Resultat 'erreur' 'IA locale' $s.Raison; Wait-Entree; return }
    $active = Test-IaLocaleJed $s.Dossier
    if (-not $active) {
        Write-Titre "Ajouter l'IA locale (Ollama) : « $($i.Nom) »"
        Write-Host 'Une copie du fichier .env est gardée ; « ollama » est ajouté à sa ligne COMPOSE_PROFILES, puis J-ed est'
        Write-Host "relancé depuis son dossier en service : $($s.Dossier)"
        Write-Host 'La première fois, Docker télécharge l''image d''Ollama (plus d''un Go : plusieurs minutes).'
        Write-Host 'Un modèle moyen occupe environ 4 Go de mémoire pendant un résumé.'
        if (-not (Read-OuiNon 'Ajouter l''IA locale ?' $false)) { Write-Host 'Rien n''a été fait.'; Wait-Entree; return }
    } else {
        Write-Titre "Retirer l'IA locale : « $($i.Nom) »"
        $taille = Get-TailleVolumeJed (Get-NomVolumeModelesJed $i.Nom)
        $modeles = 'Ses modèles sont gardés'
        if ($taille -ge 0) { $modeles += " ($(Format-TailleJed $taille))" }
        Write-Host 'Une copie du fichier .env est gardée ; « ollama » est retiré de sa ligne COMPOSE_PROFILES, l''IA locale est'
        Write-Host "arrêtée, puis J-ed est relancé depuis son dossier en service : $($s.Dossier)"
        Write-Host "$modeles : si vous la remettez, elle les retrouve. Pour libérer la place : « Faire du ménage » (11)."
        if (-not (Read-OuiNon 'Retirer l''IA locale ?' $false)) { Write-Host 'Rien n''a été fait.'; Wait-Entree; return }
    }
    $r = Set-IaLocaleJed $i (-not $active) -SurLigne { param($l) Write-Ligne $l } -SurEtape { param($t) Write-Host $t -ForegroundColor Cyan }
    if ($r.Ok) { Show-Resultat 'ok' 'IA locale' $r.Message }
    else { Show-Resultat 'erreur' 'IA locale : rien n''a changé' $r.Message; Show-ErreurDocker $r.Message }
    Wait-Entree
}

# --- Place occupée (2.0.5, lot 1) ---------------------------------------------------------------------------

function Show-PlaceOccupee {
    <# Comme la fenêtre : place occupée par toutes les installations de la liste. Lecture seule. #>
    Write-Titre 'Place occupée'
    Write-Host 'Calcul en cours (Docker peut mettre un moment à répondre)…'
    $place = Get-PlaceOccupeeJed $script:Installations
    Write-Host ''
    foreach ($ligne in (Format-PlaceOccupeeJed $place)) { Write-Host $ligne }
    Write-Host ''
    Write-Host 'Rien n''a été modifié.'
    Wait-Entree
}

# --- Faire du ménage (2.0.5, lot 2) -------------------------------------------------------------------------

function Start-Menage {
    <# Comme la fenêtre : recherche (Find-MenageJed), liste à cocher, confirmation, puis Invoke-MenageJed. #>
    Write-Titre 'Faire du ménage'
    Write-Host 'Recherche de ce qui peut être enlevé (Docker peut mettre un moment à répondre)…'
    $trouve = Find-MenageJed $script:Installations
    if (-not $trouve.Ok) { Write-Niveau 'erreur' $trouve.Message; Wait-Entree; return }
    foreach ($avisMenage in $trouve.Avis) { Write-Niveau 'attention' $avisMenage }
    $cands = @($trouve.Candidats)
    if (-not $cands.Count) {
        Write-Niveau 'ok' 'Rien à enlever : pas d''ancien dossier, d''image inutilisée ni de cache.'
        Wait-Entree
        return
    }
    while ($true) {
        Write-Host ''
        $total = [int64]0
        for ($n = 0; $n -lt $cands.Count; $n++) {
            $c = $cands[$n]
            $case = '[ ]'
            if ($c.Coche) { $case = '[x]'; if ($c.Taille -gt 0) { $total += $c.Taille } }
            Write-Host ('{0,3}. {1} {2} ({3})' -f ($n + 1), $case, $c.Libelle, (Format-TailleJed $c.Taille))
            if ($c.Avertissement) { Write-Niveau 'attention' "        $($c.Avertissement)" }
        }
        Write-Host "Place gagnée avec les lignes cochées : $(Format-TailleJed $total)"
        Write-Host 'Jamais enlevés : les sauvegardes, les données de J-ed dans Docker, le dossier en service. Les dossiers vont'
        Write-Host 'à la Corbeille. Les modèles d''IA locale, seulement si vous cochez leur ligne, sont effacés pour de bon.'
        $reponse = Read-Ligne 'Numéros à cocher ou décocher (ex. 2 4), Entrée pour continuer, 0 pour revenir'
        if ($reponse -eq '0') { return }
        if (-not $reponse) { break }
        foreach ($mot in ($reponse -split '[\s,;]+')) {
            if ($mot -match '^\d+$' -and [int]$mot -ge 1 -and [int]$mot -le $cands.Count) {
                $cands[[int]$mot - 1].Coche = -not $cands[[int]$mot - 1].Coche
            } elseif ($mot) {
                Write-Host "« $mot » : numéro inconnu."
            }
        }
    }
    if (-not @($cands | Where-Object { $_.Coche }).Count) { Write-Host 'Aucune ligne cochée : rien n''a été fait.'; Wait-Entree; return }
    if (@($cands | Where-Object { $_.Coche -and $_.Type -eq 'modeles' }).Count) {
        Write-Niveau 'attention' 'Attention : les modèles d''IA locale cochés seront effacés pour de bon (ils se téléchargent de nouveau si besoin).'
    }
    if (-not (Read-OuiNon 'Faire le ménage des lignes cochées maintenant ?' $false)) { Write-Host 'Rien n''a été fait.'; Wait-Entree; return }
    $fait = Invoke-MenageJed $cands (Get-DossierJournalMenageJed $script:Installations) -SurLigne { param($t) Write-Host $t }
    if ($fait.Journal) { Write-Host "Journal : $($fait.Journal)" }
    if ($fait.Ok) { Write-Niveau 'ok' 'Ménage terminé.' } else { Write-Niveau 'attention' 'Ménage terminé, mais certaines lignes n''ont pas été faites (voir ci-dessus).' }
    Wait-Entree
}

# --- Réseau local (2.0.4, lot 2b) ---------------------------------------------------------------------------

function Show-ReseauLocal {
    <# Comme la fenêtre : « Montrer J-ed sur le réseau local » ; si l'installation l'est déjà, « Revenir au mode
       local » ou « Mettre à jour les adresses ». #>
    $i = Select-Installation 'à montrer sur le réseau local (ou à remettre en mode local)'
    if (-not $i) { return }
    $etat = Get-EtatReseauJed $i
    if (-not $etat.Ouvert) { Open-ReseauLocal $i; return }
    Write-Titre "« $($i.Nom) » est ouverte au réseau local"
    foreach ($a in $etat.Adresses) { Write-Host "  $a" }
    $ancienne = Get-AdresseIpChangeeJed $i
    if ($ancienne) { Write-Host "  L'adresse $ancienne n'est plus celle de cet ordinateur : mettez à jour les adresses (2)." -ForegroundColor Yellow }
    Write-Host ''
    Write-Host '   1. Revenir au mode local (les autres ordinateurs ne pourront plus ouvrir J-ed ; rien n''est effacé)'
    Write-Host '   2. Mettre à jour les adresses (après un changement d''adresse IP de cet ordinateur)'
    Write-Host '   0. Retour'
    switch (Read-Choix) {
        '1' {
            Write-Titre "Revenir au mode local : « $($i.Nom) »"
            Write-Host 'Le certificat reste valable si vous montrez J-ed de nouveau plus tard.'
            # 2.0.5 (R28) : même résumé et même journal que l'ouverture.
            $c = Stop-ModeReseauJed $i -SurLigne { param($l) Write-Ligne $l }
            if ($c.Ok) { Show-Resultat 'ok' 'Mode local' $c.Message }
            else { Show-Resultat 'erreur' 'Retour au mode local incomplet' $c.Message }
            Wait-Entree
        }
        '2' { Open-ReseauLocal $i -MiseAJour }
    }
}

function Open-ReseauLocal($Installation, [switch]$MiseAJour) {
    $titre = 'Montrer J-ed sur le réseau local'
    if ($MiseAJour) { $titre = 'Mettre à jour les adresses' }
    Write-Titre "$titre : « $($Installation.Nom) »"
    Write-Host "Les autres ordinateurs de votre réseau (maison, bureau) pourront ouvrir « $($Installation.Nom) »"
    Write-Host 'dans leur navigateur, en HTTPS, par le port 8443. Rien n''est ouvert vers Internet.'
    Write-Host 'Chaque personne se connecte avec son propre compte J-ed.'
    $o = Get-AdressesOrdinateurJed
    $ips = @($o.Ips)
    if (-not $o.Nom -and $ips.Count -eq 0) {
        Show-Resultat 'attention' 'Aucune adresse' 'Aucune adresse de réseau local trouvée pour cet ordinateur : est-il relié à la box (Wi-Fi ou câble) ?'
        Wait-Entree
        return
    }
    $ip = $null
    Write-Host ''
    if ($ips.Count -eq 1) {
        $ip = $ips[0]
        Write-Host "  Adresse IP de cet ordinateur : $($ip.Adresse) (carte « $($ip.Carte) »)"
    } elseif ($ips.Count -gt 1) {
        Write-Host 'Adresse IP de cet ordinateur à donner aux autres :'
        for ($n = 0; $n -lt $ips.Count; $n++) { Write-Host ("  [{0}] {1}   (carte « {2} »)" -f ($n + 1), $ips[$n].Adresse, $ips[$n].Carte) }
        while (-not $ip) {
            $r = Read-Ligne 'Numéro de l''adresse (0 : retour)' '1'
            if ($r -eq '0') { return }
            $num = 0
            if ([int]::TryParse($r, [ref]$num) -and $num -ge 1 -and $num -le $ips.Count) { $ip = $ips[$num - 1] }
            else { Write-Host 'Réponse non comprise : tapez un numéro de la liste.' -ForegroundColor Yellow }
        }
    } else {
        Write-Host '  Aucune adresse IP : J-ed sera joint par le nom de l''ordinateur.' -ForegroundColor Yellow
    }
    if ($o.Nom) { Write-Host "  Par le nom de l'ordinateur : https://$($o.Nom).local:8443 et https://$($o.Nom):8443" }
    $cartes = @()
    if ($ip) { $cartes = @("$($ip.Carte)") }
    foreach ($a in @(Get-AvisReseauJed -Cartes $cartes -PareFeu ([pscustomobject]@{ Gere = $false; Presente = $false; Nom = '' }))) {
        Write-Host "  Attention : $a" -ForegroundColor Yellow
    }
    $autres = @(Find-ReseauOuvertJed $script:Installations $Installation)
    Write-Host ''
    if ($autres.Count -gt 0) {
        Write-Host "« $($autres[0].Nom) » est déjà montrée sur le réseau. Un seul port réseau : une seule installation à la fois." -ForegroundColor Yellow
        if (-not (Read-OuiNon "Remettre d'abord « $($autres[0].Nom) » en mode local, puis continuer ?" $false)) {
            Write-Host 'Annulé : rien n''a changé.'
            Wait-Entree
            return
        }
    } elseif (-not (Read-OuiNon "$titre ?" $true)) {
        Write-Host 'Annulé : rien n''a changé.'
        Wait-Entree
        return
    }
    $x = Start-ModeReseauJed -Installation $Installation -Nom $o.Nom -Ip $ip -Fermer $autres `
        -SurLigne { param($l) Write-Ligne $l } -SurEtape { param($t) Write-Host "== $t" -ForegroundColor Cyan }
    if ($x.Ok) { Show-Resultat $x.Niveau 'J-ed est ouvert au réseau local' $x.Message }
    else {
        Show-Resultat 'erreur' 'J-ed n''est pas ouvert au réseau local' $x.Message
        Show-ErreurDocker $x.Message
    }
    Wait-Entree
}

# --- Exporter / importer l'installation (2.0.4, lot 3b) ----------------------------------------------------

function Export-Installation {
    <# Comme la fenêtre : dossier de migration pour un autre ordinateur ; rien n'est modifié ici. #>
    $i = Select-Installation 'à exporter vers un autre ordinateur'
    if (-not $i) { return }
    if ($i.Etat -ne 'en marche') {
        Write-Host "« $($i.Nom) » est arrêtée : choisissez d'abord « 3. Démarrer »." -ForegroundColor Yellow
        Wait-Entree
        return
    }
    Write-Titre "Exporter « $($i.Nom) » pour un autre ordinateur"
    Write-Host 'Un dossier de migration est créé : sauvegarde vérifiée, les deux clés secrètes, paquets en option, mode'
    Write-Host 'd''emploi. Rien n''est modifié ni effacé dans cette installation.'
    $dest = Read-Chemin 'Dossier où le créer (clé USB, disque externe… ; 0 : retour)' (Get-DossierBureauJed)   # 2.0.4-rc3 (R14)
    if ($dest -eq '0') { return }   # 2.0.5 (R22)
    if (-not $dest -or -not (Test-Path -LiteralPath $dest -PathType Container)) {
        Write-Host "Dossier introuvable : $dest" -ForegroundColor Yellow
        Wait-Entree
        return
    }
    $argos = $false
    $ollama = $false
    if (Test-ProfilActifJed $i 'argos') { $argos = Read-OuiNon 'Copier les paquets de traduction Argos (sinon, à retélécharger) ?' $true }
    if (Test-ProfilActifJed $i 'ollama') { $ollama = Read-OuiNon 'Copier les modèles d''IA locale (plusieurs Go ; sinon, à retélécharger) ?' $false }
    $prevenir = Read-OuiNon 'Prévenir d''abord les comptes qui ont des clés d''API ?' $true
    Write-Host ''
    Write-Host 'Mot de passe (conseillé) : il protège les deux clés secrètes du dossier. Il sera demandé à l''import ;'
    Write-Host 'sans lui, l''import est impossible. Entrée seule : pas de mot de passe.'
    $mdp = ''
    while ($true) {
        $m1 = Read-Secret 'Mot de passe'
        if (-not $m1) {
            if (Read-OuiNon 'Continuer sans mot de passe (gardez alors le dossier en lieu sûr) ?' $false) { break }
            continue
        }
        $m2 = Read-Secret 'Le même, une seconde fois'
        if ($m1 -ceq $m2) { $mdp = $m1; break }
        Write-Host 'Les deux saisies sont différentes : recommencez.' -ForegroundColor Yellow
    }
    $m1 = $null; $m2 = $null
    Write-Titre "Export de « $($i.Nom) » (quelques minutes)"
    $x = Export-InstallationJed -Installation $i -Destination $dest -MotDePasse $mdp -AvecArgos:$argos -AvecOllama:$ollama `
        -Prevenir:$prevenir -SurLigne { param($l) Write-Ligne $l } -SurEtape { param($t) Write-Host "== $t" -ForegroundColor Cyan }
    $mdp = $null
    if ($x.Ok) {
        $niveau = 'ok'
        if (@($x.Avis).Count -gt 0) { $niveau = 'attention' }
        Show-Resultat $niveau 'Dossier de migration prêt' $x.Message
    } else { Show-Resultat 'erreur' 'Export impossible' $x.Message }
    if ($x.Journal) { Write-Host "Détail complet (journal) : $($x.Journal)" }   # 2.0.4-rc3 (R10)
    Wait-Entree
}

function Import-Installation {
    <# Comme la fenêtre : dossier de migration contrôlé, nouvelle installation, clés reprises, restauration,
       paquets, vérification de la migration. Aucune installation existante n'est touchée. #>
    Write-Titre 'Importer une installation (dossier de migration)'
    # 2.0.4-rc3 (R14, recette du 07/12) : un dossier glissé depuis Fichiers arrive entre apostrophes ; lu par
    # Read-Ligne, il était refusé pour une mauvaise raison (« migration.json absent »).
    $dossier = Read-Chemin 'Dossier de migration (J-ed-migration-… ; 0 : retour)'
    if (-not $dossier -or $dossier -eq '0') { return }   # 2.0.5 (R22)
    Write-Host 'Contrôle des fichiers (empreintes)…'
    $l = Read-DossierMigrationJed $dossier
    if (-not $l.Ok) { Show-Resultat 'erreur' 'Dossier refusé' $l.Probleme; Wait-Entree; return }
    Write-Host "  $($l.Texte)" -ForegroundColor Cyan
    $cles = $null
    for ($essai = 1; $essai -le 3; $essai++) {
        $mdp = ''
        if ($l.MotDePasse) { $mdp = Read-Secret 'Mot de passe du dossier' }
        $cles = Read-ClesMigrationJed $l $mdp
        $mdp = $null
        if ($cles.Ok -or -not $l.MotDePasse) { break }
        Write-Host $cles.Message -ForegroundColor Yellow
    }
    if (-not $cles.Ok) { Show-Resultat 'erreur' 'Clés secrètes illisibles' $cles.Message; Wait-Entree; return }
    Write-Host ''
    Write-Host 'Une nouvelle installation va être créée (rien d''existant n''est touché), puis tout y sera repris.'
    $script:InstallationCreee = $null
    New-Installation -NomPropose $l.Installation -PourRestauration -VersionSauvegarde $l.Version
    $cible = $script:InstallationCreee
    if (-not $cible) { $cles = $null; return }
    Write-Titre "Import dans « $($cible.Nom) » (quelques minutes)"
    $script = Get-ScriptInstallationJed $cible 'verifier-migration.ps1' $Racine
    $x = Import-InstallationJed -Installation $cible -Lecture $l -Cles $cles -ScriptMigration $script `
        -SurLigne { param($t) Write-Ligne $t } -SurEtape { param($t) Write-Host "== $t" -ForegroundColor Cyan }
    $cles = $null
    if ($x.Ok) { Show-Resultat $x.Niveau 'Installation importée' $x.Message }
    else { Show-Resultat 'erreur' 'Import incomplet' $x.Message }
    if ($x.Journal) { Write-Host "Détail complet (journal) : $($x.Journal)" }   # 2.0.4-rc3 (R10)
    Wait-Entree
}

function New-Sauvegarde {
    $i = Select-Installation 'à sauvegarder'
    if (-not $i) { return }
    Write-Titre "Créer une sauvegarde de « $($i.Nom) »"
    $r = Invoke-SauvegardeJed -Installation $i -SurLigne { param($l) Write-Ligne $l }
    if ($r.Ok) { Show-Resultat 'ok' 'Sauvegarde faite' $r.Message }
    else { Show-Resultat 'erreur' 'Sauvegarde impossible' $r.Message }
    Wait-Entree
}

function Read-Confirmation([string]$Texte, [string]$Mot) {
    <# Confirmation forte, comme la fenêtre : il faut taper le mot demandé (RESTAURER, REINITIALISER), en majuscules. #>
    Write-Host ''
    foreach ($l in ($Texte -split "`n")) { Write-Host $l -ForegroundColor Yellow }
    $r = Read-Ligne "Pour confirmer, tapez $Mot (autre réponse : annuler)"
    if ($r -ceq $Mot) { return $true }
    Write-Host 'Annulé : rien n''a changé.' -ForegroundColor Yellow
    return $false
}

function Read-Secret([string]$Question) {
    <# Saisie cachée (mot de passe). Réponses venant d'un programme (tests) : lues telles quelles, jamais réaffichées. #>
    if ([Console]::IsInputRedirected) {
        Write-Host -NoNewline "$Question : "
        $l = [Console]::In.ReadLine()
        Write-Host ''
        if ($null -eq $l) { Write-Host 'Fin de l''assistant.'; exit 0 }
        return $l
    }
    $s = Read-Host -Prompt $Question -AsSecureString
    return (ConvertFrom-SecureString -SecureString $s -AsPlainText)
}

function Restore-Sauvegarde {
    <# Comme la fenêtre : sauvegarde à restaurer, puis « dans une nouvelle installation » (conseillé) ou « dans
       l'installation choisie » (sa base est remplacée, sauvegarde de sécurité avant ; il faut taper RESTAURER). #>
    Write-Titre 'Restaurer une sauvegarde'
    # 2.0.3 (recette du 01/12, R24, remarque de l'utilisateur) : dire d'abord ce que demande cette question.
    Write-Host 'D''abord, où est la sauvegarde ? Choisissez l''installation dont elle vient (son dossier des sauvegardes'
    Write-Host 'sera proposé), ou 0 si le fichier vient d''ailleurs (autre ordinateur, clé USB…).'
    $choisie = Select-Installation 'dont vient la sauvegarde' -Facultatif -SensDeZero 'le fichier vient d''ailleurs'
    $proposee = ''
    if ($choisie -and $choisie.DossierSauvegardes -and (Test-Path -LiteralPath $choisie.DossierSauvegardes)) {
        $derniere = Get-ChildItem -LiteralPath $choisie.DossierSauvegardes -Filter '*.tar' -File -ErrorAction SilentlyContinue |
            Sort-Object -Property LastWriteTime -Descending | Select-Object -First 1
        if ($derniere) { $proposee = $derniere.FullName }
    }
    $fichier = Read-Chemin 'Fichier de sauvegarde (.tar ; 0 : retour)' $proposee
    if (-not $fichier -or $fichier -eq '0') { return }
    if (-not (Test-Path -LiteralPath $fichier -PathType Leaf) -or $fichier -notmatch '\.tar$') {
        Show-Resultat 'attention' 'Fichier introuvable' "Un fichier de sauvegarde .tar est attendu : $fichier"
        Wait-Entree
        return
    }
    Write-Host ''
    # 2.0.4 (lot 3) : origine lue dans la sauvegarde (version de J-ed, système, installation, date).
    Write-Host "  $((Get-OrigineSauvegardeJed $fichier).Texte)" -ForegroundColor Cyan
    Write-Host ''
    Write-Host 'Où restaurer cette sauvegarde ?'
    Write-Host '   1. Dans une nouvelle installation (conseillé : rien d''existant n''est touché)'
    if ($choisie) { Write-Host "   2. Dans « $($choisie.Nom) » : sa base actuelle sera REMPLACÉE (une sauvegarde de sécurité est faite avant)" }
    Write-Host '   0. Retour'
    Write-Host ("  Bon à savoir : si la sauvegarde vient d'une autre installation de cet ordinateur, l'assistant propose de reprendre " +
        "sa clé de chiffrement : les clés d'API restent alors utilisables. Sinon, chaque utilisateur concerné est prévenu " +
        "dans J-ed qu'il doit ressaisir les siennes. Une sauvegarde d'une version plus ancienne est mise à niveau au redémarrage.") -ForegroundColor DarkGray
    $choix = Read-Ligne 'Votre choix' '1'
    if ($choix -eq '1') {
        $base = 'jed'
        if ($choisie -and $choisie.Nom) { $base = "$($choisie.Nom)-copie" }
        $script:InstallationCreee = $null
        New-Installation -NomPropose $base -PourRestauration -VersionSauvegarde (Get-OrigineSauvegardeJed $fichier).Version
        $cible = $script:InstallationCreee
        if (-not $cible) { return }
    } elseif ($choix -eq '2' -and $choisie) {
        $cible = $choisie
        if ($cible.Etat -ne 'en marche') {
            Write-Host "« $($cible.Nom) » est arrêtée : choisissez d'abord « 3. Démarrer »." -ForegroundColor Yellow
            Wait-Entree
            return
        }
        $texte = "La base actuelle de « $($cible.Nom) » va être remplacée par celle de la sauvegarde. J-ed fait d'abord une sauvegarde de sécurité de l'état actuel."
        if ($cible.Protegee) { $texte = "ATTENTION : $(Get-TexteProtegeeJed $cible)`n" + $texte + "`nConseil : restaurez plutôt dans une nouvelle installation." }
        if (-not (Read-Confirmation $texte 'RESTAURER')) { Wait-Entree; return }
    } else {
        return
    }
    Write-Titre "Restaurer dans « $($cible.Nom) » (une à quelques minutes)"
    # 2.0.4 (lot 1) : reprise de la clé de chiffrement de l'installation d'origine, proposée (Oui par défaut).
    $surReprise = {
        param($origine)
        Write-Host ''
        Write-Host "Des clés d'API de cette sauvegarde ne sont pas lisibles dans « $($cible.Nom) ». « $($origine.Nom) » sait les lire (même clé de chiffrement)." -ForegroundColor Yellow
        Write-Host '  Oui (conseillé) : les clés d''API restent utilisables, personne n''a rien à ressaisir (copie du .env gardée).'
        Write-Host '  Non : chaque utilisateur concerné sera prévenu de ressaisir ses clés.'
        return (Read-OuiNon "Reprendre la clé de chiffrement de « $($origine.Nom) » ?" $true)
    }
    $x = Invoke-RestaurationJed $cible $fichier -SurLigne { param($l) Write-Ligne $l } -SurReprise $surReprise
    if ($x.Ok) { Show-Resultat 'ok' 'Sauvegarde restaurée' $x.Message }
    else { Show-Resultat 'erreur' 'Restauration impossible' $x.Message }
    Wait-Entree
}

function Reset-MotDePasse {
    <# Comme la fenêtre : compte choisi dans la liste, nouveau mot de passe saisi deux fois (caché), transmis à J-ed
       par l'entrée standard ; il n'est écrit nulle part. #>
    $i = Select-Installation 'dont un compte a perdu son mot de passe'
    if (-not $i) { return }
    if ($i.Etat -ne 'en marche') {
        Write-Host "« $($i.Nom) » est arrêtée : choisissez d'abord « 3. Démarrer »." -ForegroundColor Yellow
        Wait-Entree
        return
    }
    Write-Titre "Mot de passe oublié — « $($i.Nom) »"
    $c = Get-ComptesJed $i
    if (-not $c.Ok) { Show-Resultat 'erreur' 'Comptes illisibles' $c.Raison; Wait-Entree; return }
    if ($c.Comptes.Count -eq 0) {
        Show-Resultat 'attention' 'Aucun compte' "Créez le compte administrateur : $(Get-AdressePremierDemarrageJed $i)"
        Wait-Entree
        return
    }
    $n = 1
    foreach ($compte in $c.Comptes) {
        $libelle = "$($compte.identifiant)"
        if ($compte.nom) { $libelle += " — $($compte.nom)" }
        Write-Host ("   {0}. {1} ({2})" -f $n, $libelle, $compte.role)
        $n++
    }
    $num = 0
    $r = Read-Ligne 'Numéro du compte (0 : retour)' '1'
    if (-not [int]::TryParse($r, [ref]$num) -or $num -lt 1 -or $num -gt $c.Comptes.Count) { return }
    $identifiant = $c.Comptes[$num - 1].identifiant
    Write-Host 'Nouveau mot de passe : 10 caractères au moins, pas trop simple. Il ne s''affiche pas pendant la saisie et n''est écrit nulle part.'
    $mot = ''
    for ($essai = 1; $essai -le 3; $essai++) {
        $mot = Read-Secret 'Nouveau mot de passe'
        $probleme = Get-ProblemeMotDePasseJed $mot
        if (-not $probleme) { break }
        Write-Host $probleme -ForegroundColor Yellow
        $mot = $null
    }
    if (-not $mot) { Show-Resultat 'attention' 'Mot de passe trop court' 'Rien n''a changé.'; Wait-Entree; return }
    $mot2 = Read-Secret 'Le même, une seconde fois'
    if ($mot -cne $mot2) {
        $mot = $null; $mot2 = $null
        Show-Resultat 'attention' 'Les deux saisies sont différentes' 'Rien n''a changé.'
        Wait-Entree
        return
    }
    $x = Set-MotDePasseJed $i $identifiant $mot
    $mot = $null; $mot2 = $null
    if ($x.Ok) { Show-Resultat 'ok' "Mot de passe changé pour « $identifiant »" 'Si le compte était bloqué par trop d''essais, attendez 15 minutes.' }
    else { Show-Resultat 'erreur' 'Rien n''a changé' $x.Message }
    Wait-Entree
}

function Start-VerificationMigration {
    $i = Select-Installation 'à vérifier après une migration'
    if (-not $i) { return }
    Write-Titre "Vérifier la migration de « $($i.Nom) » (rien n'est modifié)"
    $script = Get-ScriptInstallationJed $i 'verifier-migration.ps1' $Racine
    $arguments = New-ArgumentsMigrationJed $script $i.Dossier
    $x = Invoke-ScriptJed -Arguments $arguments -Dossier $i.Dossier -SurLigne { param($l) Write-Ligne $l }
    $m = Get-MessageVerificationJed $x.Code
    Show-Resultat $m.Niveau $m.Titre $m.Texte
    Wait-Entree
}

function Reset-Essai {
    <# Comme la fenêtre : seulement une installation d'essai ; sauvegarde avant (conseillée, si l'essai est en
       marche) ; réinitialisation simple ou complète ; il faut taper REINITIALISER. #>
    $i = Select-Installation 'd''essai à réinitialiser'
    if (-not $i) { return }
    if (-not $i.Essai) {
        Show-Resultat 'attention' 'Réservé aux essais' "« $($i.Nom) » n'est pas une installation d'essai (son nom ne contient pas « essai ») : la réinitialisation est réservée aux essais."
        Wait-Entree
        return
    }
    $script = [System.IO.Path]::Combine($i.Dossier, 'reinitialiser-essai.ps1')
    if (-not (Test-Path -LiteralPath $script)) { Show-Resultat 'erreur' 'Script absent' "reinitialiser-essai.ps1 est absent du dossier de « $($i.Nom) »."; Wait-Entree; return }
    Write-Titre "Réinitialiser l'essai « $($i.Nom) »"
    Write-Host 'La réinitialisation EFFACE les données de cet essai (base, notices, journaux) puis le redémarre vide.'
    Write-Host 'Le script refuse toute installation qui n''est pas un essai.'
    $sauver = $false
    if ($i.Etat -eq 'en marche') { $sauver = Read-OuiNon 'Faire d''abord une sauvegarde de l''essai (conseillé, pour pouvoir revenir en arrière) ?' $true }
    else { Write-Host 'L''essai est arrêté : pas de sauvegarde possible avant l''effacement.' -ForegroundColor Yellow }
    Write-Host ("Réinitialisation complète : efface aussi les paquets de langues Argos de cet essai et, si aucune autre installation " +
        "ne s'en sert, les images de J-ed. L'essai reste alors arrêté : « Démarrer » le reconstruit.") -ForegroundColor DarkGray
    $complet = Read-OuiNon 'Réinitialisation complète ?' $false
    if (-not (Read-Confirmation "Les données de l'essai « $($i.Nom) » vont être effacées." 'REINITIALISER')) { Wait-Entree; return }
    if ($sauver) {
        Write-Titre 'Sauvegarde avant effacement'
        $s = Invoke-SauvegardeJed -Installation $i -SurLigne { param($l) Write-Ligne $l }
        if (-not $s.Ok) { Show-Resultat 'erreur' 'Sauvegarde impossible : rien n''a été effacé' $s.Message; Wait-Entree; return }
        Write-Host $s.Message
    }
    Write-Titre 'Réinitialisation'
    $arguments = New-ArgumentsReinitialisationJed $script -Complet:$complet
    $x = Invoke-ScriptJed -Arguments $arguments -Dossier $i.Dossier -Entree "REINITIALISER`n" -SurLigne { param($l) Write-Ligne $l }
    $m = Get-MessageReinitialisationJed -Code $x.Code -Lignes $x.Lignes -Complet:$complet -Dossier $i.Dossier
    $texte = $m.Texte.Replace('choisissez-le dans la liste et cliquez sur « Démarrer »', 'choisissez « 3. Démarrer »')
    Show-Resultat $m.Niveau $m.Titre $texte
    Wait-Entree
}

# --- Raccourcis, « Ça ne marche pas » (lot 3) ---------------------------------------------------------------

function New-Raccourcis($Installation) {
    <# Comme la fenêtre : les raccourcis visent l'installation elle-même (son j-ed.sh), pas le dossier téléchargé. #>
    $i = $Installation
    if (-not $i) { $i = Select-Installation 'pour laquelle créer les raccourcis' }
    if (-not $i) { return }
    Write-Titre "Créer les raccourcis de « $($i.Nom) »"
    try {
        $fichiers = New-RaccourcisLinuxJed -Installation $i -DossierAssistant $i.Dossier
        # 2.0.3 (recette du 30/11, R5) : aussi sur le Bureau.
        $texte = "Dans le menu Applications d'Ubuntu (touche Super, puis tapez « J-ed ») :`n" +
            "« $(Get-NomRaccourciJed $i) » ouvre J-ed dans le navigateur ; « Assistant J-ed » ouvre ce menu."
        if (Get-DossierBureauLinuxJed) {
            $texte += "`nLes deux sont aussi sur le Bureau. Si une icône du Bureau ne s'ouvre pas d'un double-clic :" +
                "`nclic droit sur l'icône, puis « Autoriser l'exécution »."
        }
        Show-Resultat 'ok' 'Raccourcis créés' $texte
        foreach ($f in $fichiers) { Write-Host "  $f" -ForegroundColor DarkGray }
    } catch {
        Show-Resultat 'erreur' 'Raccourcis impossibles' $_.Exception.Message
    }
    Wait-Entree
}

function New-CompteRendu {
    <# « Ça ne marche pas » : compte rendu sans aucun secret (le module le contrôle), sur le Bureau. #>
    $i = Select-Installation 'qui pose problème' -Facultatif -SensDeZero 'aucune en particulier'
    Write-Titre 'Ça ne marche pas : compte rendu'
    Write-Host 'Préparation du compte rendu (une minute environ)…'
    try {
        $zip = New-CompteRenduJed -Installation $i -Destination (Get-DossierBureauJed) -VersionAssistant (Get-VersionAssistant)
        Show-Resultat 'ok' 'Compte rendu prêt' ("Fichier : $zip`n" +
            'Il ne contient ni mot de passe, ni clé, ni adresse électronique. Envoyez-le à la personne qui vous aide.')
    } catch {
        Show-Resultat 'erreur' 'Compte rendu impossible' $_.Exception.Message
    }
    Wait-Entree
}

function Get-VersionAssistant {
    $f = [System.IO.Path]::Combine($Racine, 'VERSION')
    if (Test-Path -LiteralPath $f) { return "$((Get-Content -LiteralPath $f -Raw).Trim()) (Linux)" }
    return '? (Linux)'
}

# --- Nouvelle installation ---------------------------------------------------------------------------------

function Read-Chemin([string]$Question, [string]$ParDefaut = '') {
    $c = Read-Ligne $Question $ParDefaut
    # 2.0.3 (recette du 30/11, R12) : un fichier glissé depuis l'application Fichiers dans le Terminal y écrit son
    # chemin entre apostrophes (et un espace à la fin) : on les retire. Ainsi, rien à taper (ni accent à saisir).
    if ($c) {
        $c = $c.Trim()
        if ($c.Length -ge 2 -and (($c[0] -eq "'" -and $c[-1] -eq "'") -or ($c[0] -eq '"' -and $c[-1] -eq '"'))) {
            $c = $c.Substring(1, $c.Length - 2)
        }
        if ($c.StartsWith('file://')) { $c = [Uri]::UnescapeDataString($c.Substring(7)) }
    }
    if ($c -and $c.StartsWith('~')) { $c = [Environment]::GetFolderPath('UserProfile') + $c.Substring(1) }
    return $c
}

function Use-Proxy {
    <# Proxy du réseau : proposé d'après le terminal ou les réglages d'Ubuntu. Il sert au téléchargement depuis
       GitHub, à la commande docker (construction) et à J-ed (.env, par installer-j-ed.ps1 -Proxy). #>
    $detecte = Get-ProxySystemeJed
    $proxy = ''
    if ($detecte) {
        Write-Host "Proxy trouvé dans les réglages : $detecte"
        if (Read-OuiNon 'Mon réseau passe par ce proxy : l''utiliser ?' $true) { $proxy = $detecte }
    } elseif (Read-OuiNon 'Votre réseau passe-t-il par un proxy ?' $false) {
        $proxy = Read-Ligne 'Adresse du proxy (forme http://nom-ou-adresse:port)'
    }
    if ($proxy) {
        $t = Test-AdresseProxyJed $proxy
        if (-not $t.Ok) { Show-Resultat 'erreur' 'Proxy refusé' $t.Raison; return $null }
        foreach ($nom in @('HTTP_PROXY', 'HTTPS_PROXY')) {
            if (-not [Environment]::GetEnvironmentVariable($nom)) { [Environment]::SetEnvironmentVariable($nom, $proxy) }
        }
        if (-not $env:NO_PROXY) { $env:NO_PROXY = 'localhost,127.0.0.1' }
    }
    return $proxy
}

function Select-Archive {
    <# Archive vérifiée (empreinte conforme, fichier VERSION) : objet Archive, Empreinte, Version ; ou $null.
       -VersionActuelle (mise à jour) : la dernière version publiée n'est pas proposée si elle n'est pas plus récente. #>
    param([string]$VersionActuelle = '', [string]$VersionSauvegarde = '')
    # 2.0.4-rc3 (R12, recette du 07/12) : pour restaurer ou importer une sauvegarde, il faut une archive de sa version
    # ou plus récente ; celle de cet assistant, si elle est à côté, est proposée par défaut (la dernière version
    # publiée peut être plus ancienne : elle aurait fait une installation incapable de recevoir la sauvegarde).
    $propre = $null
    if ($VersionSauvegarde) { $propre = Find-ArchiveAssistantJed $Racine }
    while ($true) {
        Write-Host ''
        if ($VersionSauvegarde) {
            Write-Host "La sauvegarde vient de J-ed $VersionSauvegarde : il faut une archive de cette version, ou plus récente." -ForegroundColor Cyan
        }
        Write-Host 'Archive de J-ed :'
        Write-Host '   1. Télécharger la dernière version (GitHub)'
        Write-Host '   2. Indiquer une archive déjà téléchargée (.zip)'
        Write-Host '   0. Retour'
        # 2.0.5 (R22, recette 2.0.4) : plus de choix proposé par défaut (« [2] » trompait) ; « 0 : retour » partout.
        if ($propre) { Write-Host "  (avec 2, l'archive de cet assistant sera proposée : $($propre.Archive))" -ForegroundColor DarkGray }
        $choix = Read-Ligne 'Votre choix (0 : retour)'
        $archive = ''; $empreinte = ''
        if ($choix -eq '0') { return $null }
        if ($choix -eq '1') {
            Write-Host 'Recherche de la dernière version sur GitHub…'
            $info = Get-DerniereVersionGitHubJed
            if (-not $info.Ok) { Show-Resultat 'erreur' 'GitHub ne répond pas' $info.Raison; continue }
            if ($VersionActuelle -and (Compare-VersionJed $info.Version $VersionActuelle) -le 0) {
                Show-Resultat 'ok' "Dernière version publiée : $($info.Version)" 'Votre installation est déjà à jour.'
                continue
            }
            $trop = Test-ArchivePourSauvegardeJed $info.Version $VersionSauvegarde
            if ($trop) { Show-Resultat 'erreur' "Dernière version publiée : $($info.Version)" "$trop Choisissez 2."; continue }
            $dossier = Get-DossierTelechargementsJed
            $taille = Format-NombreJed ($info.Archive.Taille / 1MB)
            if (-not (Read-OuiNon "Télécharger J-ed $($info.Version) ($taille Mo) dans $dossier ?" $true)) { continue }
            Write-Host 'Téléchargement…'
            $t = Save-DerniereVersionJed $info $dossier
            if (-not $t.Archive -or -not (Test-Path -LiteralPath $t.Archive)) { Show-Resultat 'erreur' 'Téléchargement impossible' $t.Raison; continue }
            $archive = $t.Archive; $empreinte = $t.Empreinte
        } elseif ($choix -eq '2') {
            $suggestion = ''
            if ($propre) { $suggestion = $propre.Archive }
            $archive = Read-Chemin 'Chemin de l''archive (.zip ; 0 : retour)' $suggestion
            if ($archive -eq '0') { continue }
            if (-not $archive -or -not (Test-Path -LiteralPath $archive -PathType Leaf)) { Write-Host 'Archive introuvable.' -ForegroundColor Yellow; continue }
            $archive = (Resolve-Path -LiteralPath $archive).Path
            $empreinte = Find-FichierEmpreinteJed $archive
            if (-not $empreinte) {
                $empreinte = Read-Chemin 'Fichier d''empreinte (.sha256) de cette archive (0 : retour)'
                if ($empreinte -eq '0') { continue }
            }
        } else { Write-Host 'Choix inconnu.'; continue }
        $e = Test-EmpreinteJed -Archive $archive -Empreinte $empreinte
        if (-not $e.Ok) { Show-Resultat 'erreur' 'Archive refusée' $e.Raison; continue }
        $v = $null
        try { $v = Get-VersionArchiveJed $archive } catch { }
        if (-not $v) { Show-Resultat 'erreur' 'Archive refusée' "Ce n'est pas une archive de J-ed (fichier VERSION absent)."; continue }
        $trop = Test-ArchivePourSauvegardeJed $v $VersionSauvegarde
        if ($trop) { Show-Resultat 'erreur' 'Archive trop ancienne pour cette sauvegarde' $trop; continue }
        Write-Niveau 'ok' "Archive de la version $v : empreinte conforme."
        return [pscustomobject]@{ Archive = $archive; Empreinte = $empreinte; Version = $v }
    }
}

function New-Installation {
    <# -PourRestauration (lot 3) : installation neuve pour y restaurer une sauvegarde ; pas de fin guidée (les comptes
       viendront de la sauvegarde). L'installation créée est rangée dans $script:InstallationCreee. #>
    param([string]$NomPropose = 'jed', [switch]$PourRestauration, [string]$VersionSauvegarde = '')
    $script:InstallationCreee = $null
    if ($PourRestauration) { Write-Titre 'Nouvelle installation pour y restaurer la sauvegarde' }
    else { Write-Titre 'Nouvelle installation' }
    $erreurs = @(Get-Prerequis | Where-Object { $_.Niveau -eq 'erreur' })
    if ($erreurs.Count) {
        Write-Niveau 'erreur' 'Des prérequis ne sont pas remplis :'
        foreach ($c in $erreurs) { Write-Host "  - $($c.Libelle) : $($c.Detail)"; if ($c.Conseil) { Write-Host "    → $($c.Conseil)" } }
        Wait-Entree
        return
    }
    $proxy = Use-Proxy
    if ($null -eq $proxy) { Wait-Entree; return }
    $a = Select-Archive -VersionSauvegarde $VersionSauvegarde
    if (-not $a) { return }
    $volumes = Get-VolumesDockerJed
    $nom = ''
    while ($true) {
        $nom = Read-Ligne 'Nom de l''installation (lettres minuscules, chiffres, tirets ; 0 : retour)' (Get-NomProposeJed $NomPropose $script:Installations $volumes)
        if ($nom -eq '0') { return }   # 2.0.5 (R22)
        $n = Test-NomProjetJed $nom $script:Installations $volumes
        if ($n.Ok) { break }
        Write-Host $n.Raison -ForegroundColor Yellow
    }
    $port = 0
    while ($true) {
        $r = Read-Ligne 'Port (0 : retour)' "$(Get-PortLibreJed $script:Installations)"
        if ($r -eq '0') { return }   # 2.0.5 (R22)
        if ([int]::TryParse($r, [ref]$port) -and (Test-PortJed $port $script:Installations).Ok) { break }
        if ($port) { Write-Host (Test-PortJed $port $script:Installations).Raison -ForegroundColor Yellow } else { Write-Host 'Un nombre, par exemple 8001.' }
    }
    $destination = ''
    while ($true) {
        $destination = Read-Chemin 'Emplacement (un dossier neuf ; 0 : retour)' (Get-EmplacementParDefautJed $script:Installations $nom $a.Version)
        if ($destination -eq '0') { return }   # 2.0.5 (R22)
        if ($destination -and -not (Test-Path -LiteralPath $destination)) { break }
        Write-Host "Le dossier $destination existe déjà : choisissez-en un autre." -ForegroundColor Yellow
    }
    $parent = Split-Path -Parent $destination
    $sauvegardes = Read-Chemin 'Dossier des sauvegardes de cette installation (0 : retour)' ([System.IO.Path]::Combine($parent, "sauvegardes-$nom"))
    if ($sauvegardes -eq '0') { return }   # 2.0.5 (R22)
    $argos = Read-OuiNon 'Traduction hors ligne Argos (conseillée ; environ 2 Go de plus) ?' $true
    if (Read-OuiNon 'Vérifier d''abord que Docker joint Internet (téléchargement de l''image de base) ?' $true) {
        Write-Titre 'Docker joint-il Internet ?'
        $d = Invoke-DockerJed '' (Get-CommandeAccesRegistreJed) -SurLigne { param($l) Write-Ligne $l }
        if ($d.Code -eq 0) { Show-Resultat 'ok' 'Docker joint Internet' 'L''installation pourra télécharger ce dont elle a besoin.' }
        else {
            Show-Resultat 'erreur' 'Docker ne joint pas Internet' (Get-ConseilProxyDockerJed $proxy)
            if (-not (Read-OuiNon 'Installer quand même ?' $false)) { return }
        }
    }
    Write-Titre 'Récapitulatif'
    Write-Host "  Archive : $($a.Archive) (version $($a.Version))"
    Write-Host "  Nom : $nom ; port : $port"
    Write-Host "  Emplacement : $destination"
    Write-Host "  Sauvegardes : $sauvegardes"
    $texteArgos = 'non'
    if ($argos) { $texteArgos = 'oui' }
    $texteProxy = 'aucun'
    if ($proxy) { $texteProxy = $proxy }
    Write-Host "  Argos : $texteArgos ; proxy : $texteProxy"
    if (-not (Read-OuiNon 'Installer ?' $true)) { return }

    # Le script de l'archive s'il existe (2.0.2 et suivantes), sinon celui de l'assistant (comme la fenêtre).
    $temp = Get-DossierTemporaireJed "installation-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    $scriptInst = Export-ScriptArchiveJed -Archive $a.Archive -Nom 'installer-j-ed.ps1' -Dossier $temp
    if (-not $scriptInst) { $scriptInst = [System.IO.Path]::Combine($Racine, 'installer-j-ed.ps1') }
    $arguments = New-ArgumentsInstallationJed -Script $scriptInst -Archive $a.Archive -Empreinte $a.Empreinte `
        -Destination $destination -Nom $nom -Port $port -DossierSauvegardes $sauvegardes -Proxy $proxy -SansArgos:(-not $argos)
    Write-Titre "Installer « $nom » (la construction prend 15 à 30 minutes la première fois)"
    $restauration = [bool]$PourRestauration
    $x = Invoke-ScriptJed -Arguments $arguments -SurLigne { param($l) Write-Ligne (Convert-LigneInstallationJed $l -PourRestauration:$restauration) }
    $m = Get-MessageInstallationJed $x.Code -PourRestauration:$restauration -Lignes $x.Lignes
    Show-Resultat $m.Niveau $m.Titre $m.Texte
    if ($x.Code -ne 0) {
        if ($x.Code -in @(1, 3, 5)) { Show-ErreurDocker (@($x.Lignes) -join "`n") }
        $conseil = Get-ConseilDossierInstallationJed $x.Code $x.Lignes
        if ($conseil) { Write-Host ''; foreach ($l in ($conseil -split "`n")) { Write-Host "  $l" } }
        if ($x.Journal) { Write-Host "  Journal : $($x.Journal)" }
        Wait-Entree
        return
    }
    Add-InstallationListeJed -Fichier $script:Liste -Dossier $destination
    $nouvelle = Get-InstallationJed $destination
    $nouvelle.Etat = 'en marche'
    $script:InstallationCreee = $nouvelle
    if (-not $PourRestauration) { Show-FinInstallation $nouvelle }
}

function Show-FinInstallation($Installation) {
    <# Fin guidée, comme la fenêtre Windows : compte administrateur, puis jeu d'essai. #>
    while ($true) {
        # 2.0.3 (recette du 01/12, R18) : deux étapes, puis les raccourcis si on le souhaite (trois choix).
        Write-Titre "« $($Installation.Nom) » est installée : encore deux étapes (et les raccourcis, si vous le souhaitez)"
        Write-Host '   1. Créer le compte administrateur (ouvre le navigateur)'
        Write-Host '   2. Charger le jeu d''essai (notices fictives)'
        Write-Host '   3. Créer les raccourcis (menu Applications, Bureau)'
        Write-Host '   0. Terminé'
        switch (Read-Choix) {
            '1' { Write-Host 'Créez le compte dans le navigateur (un seul clic sur le bouton) :'; Open-AdresseJed (Get-AdressePremierDemarrageJed $Installation) }
            '2' {
                Write-Host 'Chargement des notices fictives…'
                $d = Invoke-DockerJed $Installation.Dossier @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'jeu_essai', '--charger') -SurLigne { param($l) Write-Ligne $l }
                if ($d.Code -eq 0) { Show-Resultat 'ok' 'Jeu d''essai chargé' 'Ouvrez J-ed : l''aide « Essayer J-ed » guide la découverte.' }
                else { Show-Resultat 'attention' 'Jeu d''essai non chargé' 'Créez d''abord le compte administrateur (choix 1), puis recommencez.' }
            }
            '3' { New-Raccourcis $Installation }
            '0' { return }
            default { Write-Host 'Choix inconnu.' }
        }
    }
}

# --- Mettre à jour une installation (lot 2) ----------------------------------------------------------------

function Update-InstallationJed {
    <# Comme la fenêtre Windows : installation en marche, archive et empreinte, dossier des sauvegardes, proxy,
       « Docker joint-il Internet ? », installation protégée, puis le mettre-a-jour.ps1 de la NOUVELLE version ;
       la confirmation OUI est demandée ici quand la nouvelle version est prête (jamais -Oui). #>
    $i = Select-Installation 'à mettre à jour'
    if (-not $i) { return }
    Write-Titre "Mettre à jour « $($i.Nom) » (version $($i.Version))"
    Write-Host "  Installation : $($i.Dossier)"
    if ($i.Etat -ne 'en marche') {
        if (-not (Read-OuiNon "« $($i.Nom) » est arrêtée. Elle doit être en marche pour que sa sauvegarde soit faite avant la mise à jour. La démarrer maintenant ?" $true)) { return }
        $d = Invoke-DockerJed $i.Dossier (Get-CommandeActionJed 'Demarrer') -SurLigne { param($l) Write-Ligne $l }
        if ($d.Code -ne 0) { Show-Resultat 'erreur' 'Démarrage impossible' ''; Show-ErreurDocker $d.Texte; Wait-Entree; return }
    }
    $proxy = Use-Proxy
    if ($null -eq $proxy) { Wait-Entree; return }
    $a = Select-Archive -VersionActuelle $i.Version
    if (-not $a) { return }
    $defaut = $i.DossierSauvegardes
    if (-not $defaut) { $defaut = [System.IO.Path]::Combine((Split-Path -Parent $i.Dossier), 'sauvegardes') }
    $sauvegardes = Read-Chemin 'Dossier des sauvegardes (une sauvegarde vérifiée y est copiée avant la mise à jour ; 0 : retour)' $defaut
    if ($sauvegardes -eq '0') { return }   # 2.0.5 (R22)
    if (Read-OuiNon 'Vérifier d''abord que Docker joint Internet (téléchargement de l''image de base) ?' $true) {
        Write-Titre 'Docker joint-il Internet ?'
        $d = Invoke-DockerJed $i.Dossier (Get-CommandeAccesRegistreJed) -SurLigne { param($l) Write-Ligne $l }
        if ($d.Code -eq 0) { Show-Resultat 'ok' 'Docker joint Internet' 'La construction de la nouvelle version pourra télécharger ce dont elle a besoin.' }
        else {
            Show-Resultat 'erreur' 'Docker ne joint pas Internet' (Get-ConseilProxyDockerJed $proxy)
            if (-not (Read-OuiNon 'Lancer la mise à jour quand même ?' $false)) { return }
        }
    }
    # Comme la fenêtre (2.0.2-rc5, R4) : l'avertissement « installation protégée » vient AVANT toute écriture du .env.
    if ($i.Protegee) {
        Write-Host (Get-TexteProtegeeJed $i) -ForegroundColor Yellow
        if (-not (Read-OuiNon 'Conseil : essayez d''abord la mise à jour sur une copie. Continuer quand même ?' $false)) { return }
    }
    $fichierEnv = [System.IO.Path]::Combine($i.Dossier, '.env')
    if ($proxy -and -not (Test-ProxyEnvJed -Fichier $fichierEnv -Proxy $proxy)) {
        if (-not (Read-OuiNon "Le proxy $proxy va être écrit dans le fichier .env de « $($i.Nom) » (une copie de l'ancien fichier est gardée à côté). La nouvelle version le reprendra. Continuer ?" $true)) { return }
        Set-ProxyEnvJed -Fichier $fichierEnv -Proxy $proxy
    }
    $temp = Get-DossierTemporaireJed "mise-a-jour-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    $scriptMaj = Export-ScriptArchiveJed -Archive $a.Archive -Dossier $temp
    if (-not $scriptMaj) {
        Show-Resultat 'erreur' 'Archive refusée' "mettre-a-jour.ps1 est absent de l'archive : ce n'est pas une archive de J-ed 2.0 ou plus récente."
        Wait-Entree
        return
    }
    # 2.0.3 (recette du 01/12, R13) : nouveau dossier « nom-version » (comme à l'installation), jamais déjà pris.
    $destination = Get-DestinationMiseAJourJed -Installation $i -Version $a.Version
    $arguments = New-ArgumentsMiseAJourJed -Script $scriptMaj -Archive $a.Archive -Actuel $i.Dossier -DossierSauvegardes $sauvegardes -Empreinte $a.Empreinte -Autres @('-Destination', $destination)
    Write-Host "  La nouvelle version sera dans : $destination"
    Write-Titre "Mettre à jour « $($i.Nom) » vers la version $($a.Version) (la construction prend plusieurs minutes)"
    $question = {
        param($q)
        Write-Host ''
        Write-Host 'La nouvelle version est prête.' -ForegroundColor Green
        Write-Host 'L''ancienne version va maintenant être arrêtée, puis la nouvelle démarrée. Aucune donnée n''est effacée ;'
        Write-Host 'si la nouvelle version ne démarre pas, l''assistant revient tout seul à l''ancienne.'
        Read-OuiNon 'Continuer ?' $false
    }
    $x = Invoke-ScriptJed -Arguments $arguments -SurLigne { param($l) Write-Ligne $l } -SurQuestion $question
    $m = Get-MessageMiseAJourJed $x.Code
    Show-Resultat $m.Niveau $m.Titre $m.Texte
    if ($x.Code -in @(1, 3, 5)) { Show-ErreurDocker (@($x.Lignes) -join "`n") }
    $conseil = Get-ConseilDossierMiseAJourJed $x.Code $x.Lignes
    if ($conseil) { Write-Host ''; foreach ($l in ($conseil -split "`n")) { Write-Host "  $l" } }
    $nouveau = Get-DossierNouvelleVersionJed $x.Lignes
    if ($x.Code -eq 0 -and $nouveau) {
        Add-InstallationListeJed -Fichier $script:Liste -Dossier $nouveau
        Write-Host "  Nouvelle version dans : $nouveau"
        Write-Host '  L''ancien dossier est gardé (il apparaît comme « ancien dossier » dans la liste).'
        # Comme la fenêtre : les raccourcis visent maintenant la nouvelle version (seulement s'ils existaient).
        $nouvelle = Get-InstallationJed $nouveau
        if ($nouvelle.Valide -and (Test-RaccourcisLinuxJed $nouvelle) -and
            (Read-OuiNon 'Mettre à jour les raccourcis « J-ed » (menu Applications, Bureau) ?' $true)) {
            $faits = New-RaccourcisLinuxJed -Installation $nouvelle -DossierAssistant $nouvelle.Dossier -BureauSiPresent
            Write-Host '  Raccourcis mis à jour :'
            foreach ($f in $faits) { Write-Host "    $f" }
        }
    }
    if ($x.Journal) { Write-Host "  Journal : $($x.Journal)" }
    Wait-Entree
}

# --- Accueil -----------------------------------------------------------------------------------------------

if (-not (Test-LinuxJed)) {
    Write-Host 'Ce menu sert sous Linux. Sous Windows, ouvrez J-ed.cmd (assistant en fenêtre).' -ForegroundColor Yellow
    exit 1
}
if ((Get-UidJed) -eq 0) {
    Write-Host 'Ne lancez pas l''assistant en administrateur (sudo ou root) : relancez j-ed.sh depuis votre compte, sans sudo.' -ForegroundColor Red
    exit 1
}

# 2.0.5 (lot 3, D5) : juste après l'allumage, Docker peut mettre plusieurs minutes à répondre ; le menu l'attend
# (au plus 5 minutes) au lieu de conclure à une panne.
$null = Wait-DockerJed -Secondes 300 -SurEtape { param($t) Write-Host $t -ForegroundColor Cyan }

while ($true) {
    Update-Installations
    Write-Host ''
    Write-Host 'J-ed — Assistant (Linux)' -ForegroundColor White
    Write-Host 'Installer, mettre à jour, vérifier et sauvegarder J-ed.'
    Show-Installations
    # 2.0.4 (lot 2b) : rappel quand une installation est montrée sur le réseau local (comme le bandeau de la fenêtre).
    foreach ($x in @($script:Installations | Where-Object { $_.Valide -and -not $_.Ancien -and (Get-EtatReseauJed $_).Ouvert })) {
        Write-Host ''
        Write-Host ("  Réseau local : « {0} » est ouverte aux autres ordinateurs ({1})." -f $x.Nom, @((Get-EtatReseauJed $x).Adresses)[0]) -ForegroundColor Yellow
        $ancienne = Get-AdresseIpChangeeJed $x
        if ($ancienne) { Write-Host "  L'adresse $ancienne a changé : 10, puis 7, pour mettre à jour les adresses." -ForegroundColor Yellow }
        else { Write-Host '  Pour revenir au mode local : 10 (Opérations de maintenance), puis 7.' -ForegroundColor Yellow }
    }
    Write-Host ''
    Show-ResumePrerequis (Get-Prerequis)
    Write-Host ''
    Write-Host '   1. Mettre à jour une installation'
    Write-Host '   2. Nouvelle installation'
    Write-Host '   3. Démarrer            4. Arrêter            5. Ouvrir J-ed'
    Write-Host '   6. Vérifier            7. Créer les raccourcis'
    Write-Host '   8. Ajouter une installation…'
    Write-Host '   9. Voir les prérequis'
    Write-Host '  10. Opérations de maintenance'
    Write-Host '  11. Ça ne marche pas'
    Write-Host '  12. Aide : avant de commencer'
    Write-Host '   0. Fermer'
    switch (Read-Choix) {
        '1' { Update-InstallationJed }
        '2' { New-Installation }
        '3' { Invoke-Action 'Demarrer' 'Démarrer' 'J-ed démarre : il répond en général au bout d''une minute.' }
        '4' { Invoke-Action 'Arreter' 'Arrêter' 'J-ed est arrêté. Ses données sont intactes.' }
        '5' { Open-Installation }
        '6' { Start-Verification }
        '7' { New-Raccourcis }
        '8' { Add-Installation }
        '9' { Show-Prerequis }
        '10' { Show-Maintenance }
        '11' { New-CompteRendu }
        '12' { Show-Aide }
        '0' { Write-Host 'Au revoir.'; exit 0 }
        default { Write-Host 'Choix inconnu : tapez un numéro du menu.' }
    }
}
