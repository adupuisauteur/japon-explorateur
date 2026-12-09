<#
.SYNOPSIS
    Fenêtre de l'assistant J-ed (2.0.2), ouverte par un double-clic sur J-ed.cmd.

.DESCRIPTION
    L'assistant évite d'ouvrir PowerShell : il retrouve les installations, vérifie les prérequis, lance les
    scripts de J-ed (mise à jour, vérification) et les commandes Docker courantes, et montre leur déroulement en
    français. Toute la logique est dans AssistantJed.psm1 (testé automatiquement) ; ce fichier ne fait que
    l'affichage. Windows PowerShell 5.1 et Windows Forms, intégrés à Windows : rien à installer.

    Règles : la confirmation « OUI » vient toujours de l'utilisateur ; jamais « down -v » ; une seule opération à
    la fois, et la fenêtre d'une opération ne se ferme pas avant sa fin.
#>
$ErrorActionPreference = 'Stop'
$Ici = $PSScriptRoot
$Racine = Split-Path -Parent $Ici

try {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
} catch {
    Write-Host "L'assistant J-ed fonctionne sous Windows (Windows Forms introuvable)."
    exit 1
}
[System.Windows.Forms.Application]::EnableVisualStyles()

try {
    # Fichiers téléchargés : Windows les marque « venus d'Internet ». L'assistant débloque les siens seulement.
    foreach ($f in @(Get-ChildItem -LiteralPath $Ici -File) + @(Get-ChildItem -LiteralPath $Racine -Filter '*.ps1' -File)) {
        try { Unblock-File -LiteralPath $f.FullName } catch { }
    }
    Import-Module ([System.IO.Path]::Combine($Ici, 'AssistantJed.psm1')) -Force
} catch {
    # 2.0.2 (aperçu du 23/11) : sans console, une erreur au démarrage doit s'afficher.
    [void][System.Windows.Forms.MessageBox]::Show("L'assistant J-ed ne peut pas démarrer :`n`n$($_.Exception.Message)", 'Assistant J-ed', 'OK', 'Error')
    exit 1
}

# 2.0.2-rc6 (N11) : icône de J-ed (fenêtres et barre des tâches) au lieu de celle de PowerShell. L'identifiant
# d'application propre évite que Windows range l'assistant avec les autres fenêtres PowerShell (et leur icône).
$script:IconeJed = $null
$script:DerniersChoixInstallation = $null
try {
    $fichierIcone = [System.IO.Path]::Combine($Ici, 'j-ed.ico')
    if (Test-Path -LiteralPath $fichierIcone) { $script:IconeJed = New-Object System.Drawing.Icon($fichierIcone) }
    Add-Type -Namespace JedAssistant -Name Shell -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);' -ErrorAction Stop
    [void][JedAssistant.Shell]::SetCurrentProcessExplicitAppUserModelID('J-ed.Assistant')
} catch { }

$script:Version = '?'
$fichierVersion = [System.IO.Path]::Combine($Racine, 'VERSION')
if (Test-Path -LiteralPath $fichierVersion) { $script:Version = ([System.IO.File]::ReadAllText($fichierVersion)).Trim() }
$script:PageAide = [System.IO.Path]::Combine($Racine, 'AVANT-DE-COMMENCER.html')
$script:Liste = Get-FichierListeJed
$script:Installations = @()
$script:Police = New-Object System.Drawing.Font('Segoe UI', 10)
$script:PoliceTitre = New-Object System.Drawing.Font('Segoe UI', 14, [System.Drawing.FontStyle]::Bold)
$script:PoliceGras = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$script:Couleurs = @{
    ok = [System.Drawing.Color]::FromArgb(30, 120, 40)
    attention = [System.Drawing.Color]::FromArgb(190, 110, 0)
    erreur = [System.Drawing.Color]::FromArgb(180, 30, 30)
}
$script:Fonds = @{
    ok = [System.Drawing.Color]::FromArgb(225, 245, 225)
    attention = [System.Drawing.Color]::FromArgb(253, 240, 215)
    erreur = [System.Drawing.Color]::FromArgb(250, 225, 225)
}

# --- Petits outils d'affichage -------------------------------------------------------------------------

function Show-InfoJed([string]$Texte, [string]$Titre = 'Assistant J-ed') {
    [void][System.Windows.Forms.MessageBox]::Show($Texte, $Titre, 'OK', 'Information')
}

function Show-ErreurJed([string]$Texte, [string]$Titre = 'Assistant J-ed') {
    [void][System.Windows.Forms.MessageBox]::Show($Texte, $Titre, 'OK', 'Error')
}

function Confirm-ChoixJed([string]$Texte, [string]$Titre = 'Assistant J-ed') {
    return ([System.Windows.Forms.MessageBox]::Show($Texte, $Titre, 'YesNo', 'Warning') -eq 'Yes')
}

function New-BoutonJed([string]$Texte, [int]$X, [int]$Y, [int]$Largeur = 170, [int]$Hauteur = 34) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Texte
    $b.Location = New-Object System.Drawing.Point($X, $Y)
    $b.Size = New-Object System.Drawing.Size($Largeur, $Hauteur)
    $b.Font = $script:Police
    return $b
}

function New-EtiquetteJed([string]$Texte, [int]$X, [int]$Y, [int]$Largeur = 600, [int]$Hauteur = 24) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Texte
    $l.Location = New-Object System.Drawing.Point($X, $Y)
    $l.Size = New-Object System.Drawing.Size($Largeur, $Hauteur)
    $l.Font = $script:Police
    return $l
}

function Set-TailleJed($Fenetre, [int]$Largeur, [int]$Hauteur) {
    # Petit écran (portable 15 pouces, mise à l'échelle 125 ou 150 %) : la fenêtre ne dépasse jamais la partie
    # utile de l'écran ; si elle est réduite, des barres de défilement donnent accès à tout son contenu.
    $zone = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $l = [Math]::Min($Largeur, $zone.Width - 10)
    $h = [Math]::Min($Hauteur, $zone.Height - 10)
    if ($l -lt $Largeur -or $h -lt $Hauteur) { $Fenetre.AutoScroll = $true }
    $Fenetre.Size = New-Object System.Drawing.Size($l, $h)
}

function New-FenetreJed([string]$Titre, [int]$Largeur, [int]$Hauteur) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $Titre
    if ($script:IconeJed) { $f.Icon = $script:IconeJed }   # 2.0.2-rc6 (N11)
    Set-TailleJed $f $Largeur $Hauteur
    $f.StartPosition = 'CenterParent'
    $f.Font = $script:Police
    $f.FormBorderStyle = 'FixedDialog'
    $f.MaximizeBox = $false
    $f.MinimizeBox = $false
    return $f
}

function Open-AideJed([string]$Ancre) {
    if (-not (Test-Path -LiteralPath $script:PageAide)) {
        Show-ErreurJed "Fichier d'aide introuvable : $script:PageAide"
        return
    }
    $url = 'file:///' + ($script:PageAide -replace '\\', '/')
    if ($Ancre) { $url += '#' + $Ancre }
    try { Start-Process $url } catch { Start-Process -FilePath $script:PageAide }
}

function Open-DossierJed([string]$Chemin) {
    if ($Chemin -and (Test-Path -LiteralPath $Chemin -PathType Leaf)) {
        Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$Chemin`""
    } elseif ($Chemin -and (Test-Path -LiteralPath $Chemin)) {
        Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$Chemin`""
    } else {
        Show-ErreurJed "Introuvable : $Chemin"
    }
}

function New-ResultatJed([string]$Niveau, [string]$Titre, [string]$Texte, [string]$Journal, [string]$Fichier) {
    return [pscustomobject]@{ Niveau = $Niveau; Titre = $Titre; Texte = $Texte; Journal = $Journal; Fichier = $Fichier }
}

function Add-ExplicationJed($Resultat, [string[]]$Lignes) {
    # Ajoute l'explication en français d'une erreur Docker reconnue dans ce qui a été affiché.
    $e = Convert-ErreurDockerJed (@($Lignes) -join "`n")
    if ($e) { $Resultat.Texte += "`n`nCause probable : $($e.Explication)`nQue faire : $($e.Solution)" }
    if ($e -and $e.Cle -eq 'internet') { $Resultat.Texte += "`n`n" + (Get-ConseilProxyDockerJed (Get-ProxySystemeJed)) }
    return $Resultat
}

# --- Fenêtre d'une opération -----------------------------------------------------------------------------

function Start-OperationJed {
    <# Montre le déroulement d'une opération. $Travail reçoit trois blocs : $SurLigne (une ligne affichée),
       $SurAttente (garder la fenêtre active) et $SurEtape (titre de l'étape) ; il renvoie un résultat
       (New-ResultatJed). La fenêtre ne se ferme qu'à la fin. #>
    param([string]$Titre, [scriptblock]$Travail)
    $f = New-FenetreJed $Titre 860 600
    $etape = New-EtiquetteJed 'Préparation…' 16 12 810 26
    $etape.Font = $script:PoliceGras
    $barre = New-Object System.Windows.Forms.ProgressBar
    $barre.Location = New-Object System.Drawing.Point(16, 42)
    $barre.Size = New-Object System.Drawing.Size(810, 16)
    $barre.Style = 'Marquee'
    $texte = New-Object System.Windows.Forms.TextBox
    $texte.Multiline = $true
    $texte.ReadOnly = $true
    $texte.ScrollBars = 'Vertical'
    $texte.Font = New-Object System.Drawing.Font('Consolas', 9)
    $texte.Location = New-Object System.Drawing.Point(16, 66)
    $texte.Size = New-Object System.Drawing.Size(810, 280)
    # 2.0.2-rc5 : bandeau plus haut, pour les conseils après un échec (dossier à supprimer, proxy…).
    $bandeau = New-EtiquetteJed '' 16 354 810 150
    $bandeau.Padding = New-Object System.Windows.Forms.Padding(8)
    $bJournal = New-BoutonJed 'Ouvrir le journal' 16 512 170
    $bFichier = New-BoutonJed 'Afficher le fichier' 196 512 170
    $bCopier = New-BoutonJed 'Copier le compte rendu' 376 512 200
    $bFermer = New-BoutonJed 'Fermer' 656 512 170
    foreach ($b in @($bJournal, $bFichier, $bCopier, $bFermer)) { $b.Enabled = $false }
    $f.Controls.AddRange(@($etape, $barre, $texte, $bandeau, $bJournal, $bFichier, $bCopier, $bFermer))
    $etat = @{ Fini = $false; Resultat = $null }

    $f.Add_FormClosing({
        param($s, $e)
        if (-not $etat.Fini) {
            $e.Cancel = $true
            Show-InfoJed "Une opération est en cours : attendez qu'elle se termine. Fermer maintenant pourrait laisser J-ed à moitié mis à jour."
        }
    })
    $bFermer.Add_Click({ $f.Close() })
    $bJournal.Add_Click({ Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$($etat.Resultat.Journal)`"" })
    $bFichier.Add_Click({ Open-DossierJed $etat.Resultat.Fichier })
    $bCopier.Add_Click({
        $r = $etat.Resultat
        $compte = "$Titre`r`n$($r.Titre)`r`n$($r.Texte)`r`n`r`n$($texte.Text)"
        [System.Windows.Forms.Clipboard]::SetText((Protect-TexteJed $compte))
        Show-InfoJed 'Compte rendu copié (sans mot de passe ni adresse électronique) : collez-le dans un message.'
    })
    # 2.0.2-rc6 (N5) : le titre dit depuis combien de minutes l'étape en cours dure (la construction peut rester
    # longtemps sans nouvelle ligne).
    $chrono = @{ Titre = 'Préparation…'; Debut = [DateTime]::Now; Minutes = 0 }
    $f.Add_Shown({
        $surLigne = { param($l) $texte.AppendText("$l`r`n"); [System.Windows.Forms.Application]::DoEvents() }
        $surAttente = {
            $m = [int][Math]::Floor(([DateTime]::Now - $chrono.Debut).TotalMinutes)
            if ($m -ne $chrono.Minutes) { $chrono.Minutes = $m; $etape.Text = Format-TitreEtapeJed $chrono.Titre $m }
            [System.Windows.Forms.Application]::DoEvents()
        }
        $surEtape = {
            param($t)
            $chrono.Titre = $t; $chrono.Debut = [DateTime]::Now; $chrono.Minutes = 0
            $etape.Text = $t; [System.Windows.Forms.Application]::DoEvents()
        }
        [System.Windows.Forms.Application]::DoEvents()
        try {
            $r = & $Travail $surLigne $surAttente $surEtape
        } catch {
            $r = New-ResultatJed 'erreur' 'Erreur inattendue' "$($_.Exception.Message)`n`nUtilisez « Ça ne marche pas » pour préparer un compte rendu." $null $null
        }
        if (-not $r) { $r = New-ResultatJed 'erreur' 'Erreur inattendue' 'Aucun résultat.' $null $null }
        $etat.Resultat = $r
        $etat.Fini = $true
        $barre.Style = 'Continuous'
        $barre.Value = 100
        $etape.Text = $r.Titre
        $bandeau.Text = "$($r.Titre)`n$($r.Texte)"
        $bandeau.ForeColor = $script:Couleurs[$r.Niveau]
        $bandeau.BackColor = $script:Fonds[$r.Niveau]
        $bJournal.Enabled = [bool]($r.Journal -and (Test-Path -LiteralPath $r.Journal))
        $bFichier.Enabled = [bool]$r.Fichier
        $bCopier.Enabled = $true
        $bFermer.Enabled = $true
        $bFermer.Focus()
    })
    [void]$f.ShowDialog()
    return $etat.Resultat
}

# --- Prérequis -------------------------------------------------------------------------------------------

function Get-BilanPrerequisJed {
    $controles = Test-PrerequisJed (Get-FaitsSystemeJed -Dossier "$env:SystemDrive\")
    $erreurs = @($controles | Where-Object { $_.Niveau -eq 'erreur' }).Count
    return [pscustomobject]@{ Controles = $controles; Erreurs = $erreurs }
}

function Show-PrerequisJed {
    $f = New-FenetreJed 'Avant de commencer : ce qu''il faut sur cet ordinateur' 760 560
    $panneau = New-Object System.Windows.Forms.Panel
    $panneau.Location = New-Object System.Drawing.Point(16, 16)
    $panneau.Size = New-Object System.Drawing.Size(710, 380)
    $panneau.AutoScroll = $true
    $bVerifier = New-BoutonJed 'Vérifier à nouveau' 16 412 180
    $bDocker = New-BoutonJed 'Télécharger Docker Desktop' 206 412 230
    $bGuide = New-BoutonJed 'Lire « Avant de commencer »' 446 412 230
    $bFermer = New-BoutonJed 'Fermer' 556 452 170
    $f.Controls.AddRange(@($panneau, $bVerifier, $bDocker, $bGuide, $bFermer))
    $remplir = {
        $panneau.Controls.Clear()
        $f.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
        $bilan = Get-BilanPrerequisJed
        $f.Cursor = [System.Windows.Forms.Cursors]::Default
        $y = 0
        foreach ($c in $bilan.Controles) {
            $marque = @{ ok = 'OK'; attention = 'À voir'; erreur = 'À régler' }[$c.Niveau]
            $m = New-EtiquetteJed $marque 0 ($y + 4) 80 24
            $m.Font = $script:PoliceGras
            $m.ForeColor = $script:Couleurs[$c.Niveau]
            $t = New-EtiquetteJed "$($c.Libelle) : $($c.Detail)" 84 ($y + 4) 450 44
            $panneau.Controls.AddRange(@($m, $t))
            if ($c.Niveau -ne 'ok') {
                $b = New-BoutonJed 'Comment faire ?' 545 $y 150 30
                $b.Tag = ($c.Aide -replace '^.*#', '')
                $b.Add_Click({ param($s, $e) Open-AideJed $s.Tag })
                $panneau.Controls.Add($b)
            }
            $y += 52
        }
    }
    $bVerifier.Add_Click({ & $remplir })
    $bDocker.Add_Click({ Start-Process 'https://www.docker.com/products/docker-desktop/' })
    $bGuide.Add_Click({ Open-AideJed '' })
    $bFermer.Add_Click({ $f.Close() })
    $f.Add_Shown({ & $remplir })
    [void]$f.ShowDialog()
    [void](Update-BilanJed)
    # 2.0.2-rc5 (R22) : Docker a pu démarrer entre-temps : la liste est relue (états à jour).
    Update-ListeJed
}

function Update-BilanJed {
    $bilan = Get-BilanPrerequisJed
    if ($bilan.Erreurs -eq 0) {
        $script:EtiquettePrerequis.Text = 'Prérequis : tout est prêt.'
        $script:EtiquettePrerequis.ForeColor = $script:Couleurs['ok']
    } else {
        $script:EtiquettePrerequis.Text = "Prérequis : $($bilan.Erreurs) point(s) à régler avant d'installer ou de mettre à jour."
        $script:EtiquettePrerequis.ForeColor = $script:Couleurs['erreur']
    }
    return $bilan
}

# --- Liste des installations ---------------------------------------------------------------------------

function Update-ListeJed {
    # 2.0.2-rc5 (R14) : l'installation choisie reste choisie après la mise à jour de la liste (sinon, depuis la
    # fenêtre « Opérations de maintenance », on ne pouvait plus en choisir une).
    $choisie = ''
    if ($script:ListeVue.SelectedItems.Count -gt 0) { $choisie = Get-CleCheminJed $script:ListeVue.SelectedItems[0].Tag.Dossier }
    $script:Fenetre.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        # 2.0.2-rc3 : Find-InstallationsJed renvoie déjà un tableau (« return ,@(…) ») ; l'entourer de @( ) en faisait
        # un tableau dans un tableau, et la liste plantait dès deux installations (recette de la rc2, T3).
        $script:Installations = Find-InstallationsJed -Fichier $script:Liste
        if ($null -eq $script:Installations) { $script:Installations = @() }
    } finally {
        $script:Fenetre.Cursor = [System.Windows.Forms.Cursors]::Default
    }
    $lv = $script:ListeVue
    $lv.BeginUpdate()
    $lv.Items.Clear()
    foreach ($i in $script:Installations) {
        $nom = $i.Nom
        if (-not $nom) { $nom = '(inconnue)' }
        $item = New-Object System.Windows.Forms.ListViewItem($nom)
        if ($i.Valide) {
            $s = Get-DerniereSauvegardeJed $i
            $sauvegarde = '—'
            if ($s) { $sauvegarde = $s.Texte } elseif ($i.DossierSauvegardes) { $sauvegarde = 'aucune' }
            [void]$item.SubItems.Add($i.Version)
            [void]$item.SubItems.Add("$($i.Port)")
            $etatAffiche = $i.Etat
            if (@($i.Melange).Count) { $etatAffiche = "$($i.Etat) — dossiers mélangés" }   # 2.0.5 (R20)
            [void]$item.SubItems.Add($etatAffiche)
            [void]$item.SubItems.Add($sauvegarde)
            if ($i.Etat -eq 'en marche') { $item.ForeColor = $script:Couleurs['ok'] }
            if ($s -and $s.Jours -gt 7) { $item.BackColor = $script:Fonds['attention'] }
            if (@($i.Melange).Count) { $item.BackColor = $script:Fonds['attention'] }
        } else {
            [void]$item.SubItems.Add('?')
            [void]$item.SubItems.Add('')
            [void]$item.SubItems.Add($i.Probleme)
            [void]$item.SubItems.Add('')
            $item.ForeColor = [System.Drawing.Color]::Gray
        }
        if ($i.Ancien) { $item.ForeColor = [System.Drawing.Color]::Gray }
        [void]$item.SubItems.Add($i.Dossier)
        $item.Tag = $i
        [void]$lv.Items.Add($item)
        if ($choisie -and (Get-CleCheminJed $i.Dossier) -eq $choisie) { $item.Selected = $true }
    }
    $lv.EndUpdate()
    if ($lv.Items.Count -eq 1) { $lv.Items[0].Selected = $true }
    Update-BandeauReseauJed
}

function Get-ChoixJed {
    if ($script:ListeVue.SelectedItems.Count -eq 0) {
        Show-InfoJed "Choisissez d'abord une installation dans la liste."
        return $null
    }
    $i = $script:ListeVue.SelectedItems[0].Tag
    if (-not $i.Valide) {
        Show-ErreurJed "Cette installation n'est pas utilisable : $($i.Probleme)"
        return $null
    }
    if ($i.Ancien) {
        # 2.0.2-rc5 (R10) : l'ancien dossier, gardé après une mise à jour, partage les données de la version en
        # service (même nom) : le démarrer ou le mettre à jour remplacerait la version en service.
        $texte = "Ce dossier contient une ancienne version de « $($i.Nom) » ($($i.Version)), gardée après une mise à jour.`n`n" +
            "La version en service est dans :`n$($i.Remplacant)`n`n" +
            "Les deux dossiers utilisent les mêmes données : démarrer ou mettre à jour l'ancien dossier remplacerait la version en service. " +
            "Choisissez plutôt l'autre ligne de la liste.`n`nContinuer quand même avec l'ancien dossier ?"
        if (-not (Confirm-ChoixJed $texte 'Ancien dossier')) { return $null }
    }
    if (@($i.Melange).Count) {
        # 2.0.5 (R20, recette 2.0.4) : des conteneurs de cette installation viennent d'un autre dossier (un
        # « docker compose up -d » lancé depuis un ancien dossier). La remise en ordre est proposée d'abord.
        $texte = "Des conteneurs de « $($i.Nom) » viennent d'un autre dossier que son dossier en service (dossiers mélangés) :`n" +
            (@($i.Melange) -join "`n") + "`n`nDossier en service : $($i.Dossier)`n`n" +
            "Remettre en ordre maintenant ? Les conteneurs sont recréés depuis le dossier en service (une à deux minutes) ; " +
            "les données ne sont pas touchées.`n`nOui : remettre en ordre (conseillé). Non : continuer sans remettre en ordre."
        if (Confirm-ChoixJed $texte 'Dossiers mélangés') {
            $aRemettre = $i
            [void](Start-OperationJed "Remettre en ordre : « $($i.Nom) »" {
                param($surLigne, $surAttente, $surEtape)
                & $surEtape 'Remise en ordre (conteneurs recréés depuis le dossier en service)…'
                $r = Repair-MelangeJed $aRemettre -SurAttente $surAttente -SurLigne $surLigne
                if ($r.Ok) { return New-ResultatJed 'ok' 'Remis en ordre' $r.Message $r.Journal $null }
                return Add-ExplicationJed (New-ResultatJed 'erreur' 'Remise en ordre incomplète' $r.Message $r.Journal $null) @($r.Message)
            })
            Update-ListeJed
            return $null
        }
    }
    return $i
}

# --- Opérations courantes ----------------------------------------------------------------------------

function Start-ActionDockerJed($Installation, [string]$Action, [string]$Libelle, [string]$Reussite) {
    $arguments = Get-CommandeActionJed $Action
    $r = Start-OperationJed "$Libelle « $($Installation.Nom) »" {
        param($surLigne, $surAttente, $surEtape)
        & $surEtape "$Libelle…"
        $d = Invoke-DockerJed $Installation.Dossier $arguments -SurAttente $surAttente -SurLigne $surLigne
        if ($d.Code -eq 0) { return New-ResultatJed 'ok' 'Terminé' $Reussite $null $null }
        $res = New-ResultatJed 'erreur' 'Échec' "La commande a échoué (code $($d.Code))." $null $null
        return Add-ExplicationJed $res @($d.Texte)
    }
    Update-ListeJed
    return $r
}

function Start-VerificationJed {
    $i = Get-ChoixJed
    if (-not $i) { return }
    $f = New-FenetreJed "Vérifier « $($i.Nom) »" 560 260
    $l = New-EtiquetteJed "La vérification ne modifie rien. Elle écrit un rapport à côté du dossier de l'installation." 16 16 510 44
    $cTests = New-Object System.Windows.Forms.CheckBox
    $cTests.Text = 'Avec les tests automatiques (15 à 25 minutes en tout)'
    $cTests.Location = New-Object System.Drawing.Point(16, 70)
    $cTests.Size = New-Object System.Drawing.Size(500, 26)
    $cSources = New-Object System.Windows.Forms.CheckBox
    $cSources.Text = 'Avec les sources en ligne (demande Internet)'
    $cSources.Location = New-Object System.Drawing.Point(16, 100)
    $cSources.Size = New-Object System.Drawing.Size(500, 26)
    $bOk = New-BoutonJed 'Vérifier' 196 160 160
    $bOk.DialogResult = 'OK'
    $bNon = New-BoutonJed 'Annuler' 366 160 160
    $bNon.DialogResult = 'Cancel'
    $f.AcceptButton = $bOk
    $f.CancelButton = $bNon
    $f.Controls.AddRange(@($l, $cTests, $cSources, $bOk, $bNon))
    if ($f.ShowDialog() -ne 'OK') { return }
    $script = Get-ScriptVerificationJed $i $Racine
    $arguments = New-ArgumentsVerificationJed -Script $script -Dossier $i.Dossier -AvecTests:$cTests.Checked -AvecSources:$cSources.Checked
    [void](Start-OperationJed "Vérifier « $($i.Nom) »" {
        param($surLigne, $surAttente, $surEtape)
        & $surEtape 'Vérification en cours…'
        $r = Invoke-ScriptJed -Arguments $arguments -SurLigne $surLigne -SurAttente $surAttente -Dossier $i.Dossier
        $m = Get-MessageVerificationJed $r.Code
        $res = New-ResultatJed $m.Niveau $m.Titre $m.Texte $null (Get-RapportVerificationJed $r.Lignes)
        if ($r.Code -ne 0) { $res = Add-ExplicationJed $res $r.Lignes }
        return $res
    })
}

# --- Mise à jour ---------------------------------------------------------------------------------------

function Show-MiseAJourJed {
    $i = Get-ChoixJed
    if (-not $i) { return }
    if ($i.Etat -ne 'en marche') {
        if (-not (Confirm-ChoixJed "« $($i.Nom) » est arrêtée. Elle doit être en marche pour que sa sauvegarde soit faite avant la mise à jour.`n`nLa démarrer maintenant ?")) { return }
        $r = Start-ActionDockerJed $i 'Demarrer' 'Démarrer' 'J-ed démarre.'
        if ($r.Niveau -ne 'ok') { return }
    }
    $f = New-FenetreJed "Mettre à jour « $($i.Nom) » (version $($i.Version))" 760 590
    $f.Controls.Add((New-EtiquetteJed "Installation : $($i.Dossier)" 16 14 720 24))
    $f.Controls.Add((New-EtiquetteJed 'Archive de la nouvelle version (.zip) :' 16 50 720 22))
    $tArchive = New-Object System.Windows.Forms.TextBox
    $tArchive.Location = New-Object System.Drawing.Point(16, 74); $tArchive.Size = New-Object System.Drawing.Size(560, 26)
    $bArchive = New-BoutonJed 'Choisir…' 586 72 140 30
    $bGitHub = New-BoutonJed 'Télécharger la dernière version (GitHub)' 16 106 330 32
    $infoGitHub = New-EtiquetteJed '' 356 110 370 44
    $f.Controls.Add((New-EtiquetteJed 'Empreinte de l''archive (.sha256), téléchargée avec elle :' 16 158 720 22))
    $tEmpreinte = New-Object System.Windows.Forms.TextBox
    $tEmpreinte.Location = New-Object System.Drawing.Point(16, 182); $tEmpreinte.Size = New-Object System.Drawing.Size(560, 26)
    $bEmpreinte = New-BoutonJed 'Choisir…' 586 180 140 30
    $f.Controls.Add((New-EtiquetteJed 'Dossier des sauvegardes (une sauvegarde vérifiée y est copiée avant la mise à jour) :' 16 218 720 22))
    $tSauv = New-Object System.Windows.Forms.TextBox
    $tSauv.Location = New-Object System.Drawing.Point(16, 242); $tSauv.Size = New-Object System.Drawing.Size(560, 26)
    $tSauv.Text = $i.DossierSauvegardes
    if (-not $tSauv.Text) { $tSauv.Text = [System.IO.Path]::Combine((Split-Path -Parent $i.Dossier), 'sauvegardes') }
    $bSauv = New-BoutonJed 'Choisir…' 586 240 140 30
    $cProxy = New-Object System.Windows.Forms.CheckBox
    $cProxy.Text = 'Mon réseau passe par un proxy : utiliser celui de Windows'
    $cProxy.Location = New-Object System.Drawing.Point(16, 282); $cProxy.Size = New-Object System.Drawing.Size(500, 26)
    $tProxy = New-Object System.Windows.Forms.TextBox
    $tProxy.Location = New-Object System.Drawing.Point(36, 312); $tProxy.Size = New-Object System.Drawing.Size(320, 26)
    $bInternet = New-BoutonJed 'Docker joint-il Internet ?' 366 310 220 30
    $proxyDetecte = Get-ProxySystemeJed
    if ($proxyDetecte) { $cProxy.Checked = $true; $tProxy.Text = $proxyDetecte }
    $tProxy.Enabled = $cProxy.Checked
    $cProxy.Add_CheckedChanged({ $tProxy.Enabled = $cProxy.Checked })
    $controle = New-EtiquetteJed 'Choisissez l''archive, ou téléchargez la dernière version.' 16 352 710 48
    $bLancer = New-BoutonJed 'Lancer la mise à jour' 376 500 200
    $bLancer.Enabled = $false
    $bLancer.DialogResult = 'OK'
    $bAnnuler = New-BoutonJed 'Annuler' 586 500 140
    $bAnnuler.DialogResult = 'Cancel'
    $f.CancelButton = $bAnnuler
    $f.Controls.AddRange(@($tArchive, $bArchive, $bGitHub, $infoGitHub, $tEmpreinte, $bEmpreinte, $tSauv, $bSauv,
        $cProxy, $tProxy, $bInternet, $controle, $bLancer, $bAnnuler))
    $verifier = {
        $bLancer.Enabled = $false
        if (-not $tArchive.Text) { return }
        $f.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
        $e = Test-EmpreinteJed -Archive $tArchive.Text -Empreinte $tEmpreinte.Text
        $v = $null
        if ($e.Ok) { try { $v = Get-VersionArchiveJed $tArchive.Text } catch { } }
        $f.Cursor = [System.Windows.Forms.Cursors]::Default
        if (-not $e.Ok) {
            $controle.Text = $e.Raison; $controle.ForeColor = $script:Couleurs['erreur']
        } elseif (-not $v) {
            $controle.Text = "Ce n'est pas une archive de J-ed (fichier VERSION absent)."; $controle.ForeColor = $script:Couleurs['erreur']
        } else {
            $controle.Text = "Archive de la version $v : empreinte conforme. Prêt à lancer."
            $controle.ForeColor = $script:Couleurs['ok']
            $bLancer.Enabled = $true
        }
    }
    $bArchive.Add_Click({
        $d = New-Object System.Windows.Forms.OpenFileDialog
        $d.Filter = 'Archive de J-ed (*.zip)|*.zip'
        $d.Title = 'Archive de la nouvelle version'
        if ($d.ShowDialog() -eq 'OK') {
            $tArchive.Text = $d.FileName
            $infoGitHub.Text = ''   # 2.0.2-rc5 (R15) : le message du téléchargement ne vaut plus pour cette archive
            $trouvee = Find-FichierEmpreinteJed $d.FileName
            if ($trouvee) { $tEmpreinte.Text = $trouvee } else { $tEmpreinte.Text = '' }
            & $verifier
        }
    })
    $bEmpreinte.Add_Click({
        $d = New-Object System.Windows.Forms.OpenFileDialog
        $d.Filter = 'Empreinte (*.sha256)|*.sha256|Tous les fichiers (*.*)|*.*'
        $d.Title = 'Empreinte de l''archive'
        if ($d.ShowDialog() -eq 'OK') { $tEmpreinte.Text = $d.FileName; & $verifier }
    })
    $bSauv.Add_Click({
        $d = New-Object System.Windows.Forms.FolderBrowserDialog
        $d.Description = 'Dossier des sauvegardes'
        if ($d.ShowDialog() -eq 'OK') { $tSauv.Text = $d.SelectedPath }
    })
    $bGitHub.Add_Click({
        $f.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
        $info = Get-DerniereVersionGitHubJed
        $f.Cursor = [System.Windows.Forms.Cursors]::Default
        if (-not $info.Ok) { $infoGitHub.Text = $info.Raison; $infoGitHub.ForeColor = $script:Couleurs['erreur']; return }
        $date = $info.Date
        try { $date = ([datetime]$info.Date).ToString('d MMMM yyyy', [System.Globalization.CultureInfo]::GetCultureInfo('fr-FR')) } catch { }
        if ((Compare-VersionJed $info.Version $i.Version) -le 0) {
            $infoGitHub.Text = "Dernière version publiée : $($info.Version) ($date). Votre installation est déjà à jour."
            $infoGitHub.ForeColor = $script:Couleurs['ok']
            return
        }
        $taille = Format-NombreJed ($info.Archive.Taille / 1MB)
        $dossier = Get-DossierTelechargementsJed
        if (-not (Confirm-ChoixJed "Télécharger J-ed $($info.Version), publiée le $date ($taille Mo), dans $dossier ?")) { return }
        $f.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
        $infoGitHub.Text = 'Téléchargement…'
        [System.Windows.Forms.Application]::DoEvents()
        $t = Save-DerniereVersionJed $info $dossier
        $f.Cursor = [System.Windows.Forms.Cursors]::Default
        if (-not $t.Archive -or -not (Test-Path -LiteralPath $t.Archive)) { $infoGitHub.Text = $t.Raison; $infoGitHub.ForeColor = $script:Couleurs['erreur']; return }
        $infoGitHub.Text = "Version $($info.Version) téléchargée."
        $infoGitHub.ForeColor = $script:Couleurs['ok']
        $tArchive.Text = $t.Archive
        $tEmpreinte.Text = $t.Empreinte
        & $verifier
    })
    $bInternet.Add_Click({
        [void](Start-OperationJed 'Docker joint-il Internet ?' {
            param($surLigne, $surAttente, $surEtape)
            & $surEtape 'Téléchargement de l''image de base de J-ed (python:3.12-slim-bookworm)…'
            $d = Invoke-DockerJed $i.Dossier (Get-CommandeAccesRegistreJed) -SurAttente $surAttente -SurLigne $surLigne
            if ($d.Code -eq 0) { return New-ResultatJed 'ok' 'Docker joint Internet' 'La construction de la nouvelle version pourra télécharger ce dont elle a besoin.' $null $null }
            $res = New-ResultatJed 'erreur' 'Docker ne joint pas Internet' (Get-ConseilProxyDockerJed $tProxy.Text) $null $null
            return $res
        })
    })
    if ($f.ShowDialog() -ne 'OK') { return }
    if ($cProxy.Checked) {
        $tp = Test-AdresseProxyJed $tProxy.Text
        if (-not $tp.Ok) { Show-ErreurJed "Proxy : $($tp.Raison)"; return }
    }
    # 2.0.2-rc5 (R4) : l'avertissement « installation protégée » vient AVANT toute écriture dans le fichier .env.
    if ($i.Protegee -and -not (Confirm-ChoixJed "$(Get-TexteProtegeeJed $i)`n`nConseil : essayez d'abord la mise à jour sur une copie. Continuer quand même ?")) { return }
    $fichierEnv = [System.IO.Path]::Combine($i.Dossier, '.env')
    # 2.0.2 (N13) : rien à demander ni à écrire quand le .env contient déjà ce proxy.
    if ($cProxy.Checked -and -not (Test-ProxyEnvJed -Fichier $fichierEnv -Proxy $tProxy.Text)) {
        if (-not (Confirm-ChoixJed "Le proxy $($tProxy.Text) va être écrit dans le fichier .env de « $($i.Nom) » (une copie de l'ancien fichier est gardée à côté). La nouvelle version le reprendra.`n`nContinuer ?")) { return }
        Set-ProxyEnvJed -Fichier $fichierEnv -Proxy $tProxy.Text
    }

    $archive = $tArchive.Text
    $empreinte = $tEmpreinte.Text
    $sauvegardes = $tSauv.Text
    $temp = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), 'J-ed', "mise-a-jour-$(Get-Date -Format 'yyyyMMdd-HHmmss')")
    $scriptMaj = Export-ScriptArchiveJed -Archive $archive -Dossier $temp
    if (-not $scriptMaj) {
        Show-ErreurJed "mettre-a-jour.ps1 est absent de l'archive : ce n'est pas une archive de J-ed 2.0 ou plus récente."
        return
    }
    # 2.0.3 (recette du 01/12, R23, accord de l'utilisateur : « le même fonctionnement, à chaque fois que c'est
    # possible ») : comme le menu Linux (R13), la nouvelle version va dans « nom-version » à côté du dossier actuel,
    # avec -2, -3… si ce nom est pris, et non plus au nom de l'archive (deux installations du même dossier mises à jour
    # avec la même archive se gênaient). Version illisible : rien de changé (le script garde sa règle).
    $autres = @()
    $versionArchive = ''
    try { $versionArchive = Get-VersionArchiveJed $archive } catch { $versionArchive = '' }
    if ($versionArchive) { $autres = @('-Destination', (Get-DestinationMiseAJourJed -Installation $i -Version $versionArchive)) }
    $arguments = New-ArgumentsMiseAJourJed -Script $scriptMaj -Archive $archive -Actuel $i.Dossier -DossierSauvegardes $sauvegardes -Empreinte $empreinte -Autres $autres
    $suiteMaj = @{ Dossier = '' }   # 2.0.2 (N14) : dossier de la nouvelle version, pour les raccourcis
    $r = Start-OperationJed "Mettre à jour « $($i.Nom) »" {
        param($surLigne, $surAttente, $surEtape)
        $ligneEtEtape = { param($l) & $surLigne $l; if ($l -match '^== (.+)$') { & $surEtape $Matches[1] } }
        $question = {
            param($q)
            Confirm-ChoixJed ("La nouvelle version est prête.`n`nL'ancienne version va maintenant être arrêtée, puis la nouvelle démarrée. " +
                "Aucune donnée n'est effacée ; si la nouvelle version ne démarre pas, l'assistant revient tout seul à l'ancienne.`n`nContinuer ?") 'Confirmation'
        }
        $x = Invoke-ScriptJed -Arguments $arguments -SurLigne $ligneEtEtape -SurAttente $surAttente -SurQuestion $question -SurEtape $surEtape
        $m = Get-MessageMiseAJourJed $x.Code
        $res = New-ResultatJed $m.Niveau $m.Titre $m.Texte $x.Journal $null
        if ($x.Code -in @(1, 3, 5)) { $res = Add-ExplicationJed $res $x.Lignes }
        $conseil = Get-ConseilDossierMiseAJourJed $x.Code $x.Lignes
        if ($conseil) { $res.Texte += "`n`n$conseil" }
        $suiteMaj.Dossier = Get-DossierNouvelleVersionJed $x.Lignes
        return $res
    }
    Update-ListeJed
    if ($r -and $r.Niveau -eq 'ok' -and (Confirm-ChoixJed 'Mise à jour réussie. Mettre à jour les raccourcis « J-ed » du Bureau et du menu Démarrer ?')) {
        # 2.0.2 (N14) : la nouvelle installation est retrouvée par son dossier (et non par un numéro de version
        # différent : une réinstallation garde le même numéro) ; la liste des raccourcis écrits est affichée.
        $nouvelle = $null
        if ($suiteMaj.Dossier -and (Test-Path -LiteralPath $suiteMaj.Dossier)) { $nouvelle = Get-InstallationJed $suiteMaj.Dossier }
        if (-not $nouvelle -or -not $nouvelle.Valide) {
            $nouvelle = $script:Installations | Where-Object { $_.Nom -eq $i.Nom -and -not $_.Ancien -and $_.Dossier -ne $i.Dossier } | Select-Object -First 1
        }
        if ($nouvelle) {
            $faits = New-RaccourcisJed $nouvelle $nouvelle.Dossier
            Show-InfoJed ("Raccourcis mis à jour :`n" + ($faits -join "`n") + "`n`nSi une icône n'apparaît pas tout de suite sur le Bureau : cliquez sur le Bureau et appuyez sur F5.")
        } else {
            Show-ErreurJed 'Nouvelle installation introuvable : raccourcis non modifiés. Utilisez « Créer les raccourcis » dans la fenêtre principale.'
        }
    }
}

# --- Nouvelle installation -------------------------------------------------------------------------------

function New-ZoneTexteJed([int]$X, [int]$Y, [int]$Largeur = 560) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Location = New-Object System.Drawing.Point($X, $Y)
    $t.Size = New-Object System.Drawing.Size($Largeur, 26)
    return $t
}

function Get-NomLibreJed([string]$Base) {
    $volumes = Get-VolumesDockerJed
    if ((Test-NomProjetJed $Base $script:Installations $volumes).Ok) { return $Base }
    for ($n = 2; $n -lt 100; $n++) {
        if ((Test-NomProjetJed "$Base-$n" $script:Installations $volumes).Ok) { return "$Base-$n" }
    }
    return ''
}

function Show-FinInstallationJed($Installation) {
    # Fin guidée (fonction pour un pur débutant) : compte administrateur, raccourcis, jeu d'essai.
    $f = New-FenetreJed "« $($Installation.Nom) » est installée" 640 440
    $f.Controls.Add((New-EtiquetteJed ("J-ed répond à l'adresse $(Get-AdresseJed $Installation)`n`n" +
        "1. Créez le compte administrateur (une seule fois).`n2. Si vous voulez, créez les raccourcis et chargez le jeu d'essai " +
        "pour découvrir J-ed avec des notices fictives (après l'étape 1).") 16 14 600 110))
    $bCompte = New-BoutonJed '1. Créer le compte administrateur' 16 132 600 36
    $bRaccourcis = New-BoutonJed 'Créer les raccourcis (Bureau, menu Démarrer)' 16 176 600 36
    $bEssai = New-BoutonJed 'Charger le jeu d''essai (notices fictives)' 16 220 600 36
    # 2.0.2-rc6 (N10) : les clés ont été créées par l'assistant ; en garder une copie.
    $cles = New-EtiquetteJed ("Aucune clé à inventer : l'assistant a créé les clés secrètes de cette installation dans son fichier .env :`n" +
        "$([System.IO.Path]::Combine($Installation.Dossier, '.env'))`nGardez-en une copie en lieu sûr (clé USB rangée, gestionnaire de " +
        "mots de passe) : elle servira pour passer J-ed sur un autre ordinateur. Ne l'envoyez à personne.") 16 266 600 96
    $cles.ForeColor = [System.Drawing.Color]::DimGray
    $bFermer = New-BoutonJed 'Fermer' 446 360 170
    $bCompte.Add_Click({ Start-Process (Get-AdressePremierDemarrageJed $Installation) })
    $bRaccourcis.Add_Click({
        $faits = New-RaccourcisJed $Installation $Installation.Dossier
        Show-InfoJed ("Raccourcis créés :`n" + ($faits -join "`n") + "`n`nSi une icône n'apparaît pas tout de suite sur le Bureau : cliquez sur le Bureau et appuyez sur F5.")
    })
    $bEssai.Add_Click({
        [void](Start-OperationJed 'Charger le jeu d''essai' {
            param($surLigne, $surAttente, $surEtape)
            & $surEtape 'Chargement des notices fictives…'
            $d = Invoke-DockerJed $Installation.Dossier @('compose', 'exec', '-T', 'web', 'python', 'manage.py', 'jeu_essai', '--charger') -SurAttente $surAttente -SurLigne $surLigne
            if ($d.Code -eq 0) { return New-ResultatJed 'ok' 'Jeu d''essai chargé' 'Ouvrez J-ed : l''aide « Essayer J-ed » guide la découverte.' $null $null }
            return New-ResultatJed 'attention' 'Jeu d''essai non chargé' 'Créez d''abord le compte administrateur (étape 1), puis recommencez.' $null $null
        })
    })
    $bFermer.Add_Click({ $f.Close() })
    $f.Controls.AddRange(@($bCompte, $bRaccourcis, $bEssai, $cles, $bFermer))
    [void]$f.ShowDialog()
}

function Show-NouvelleInstallationJed {
    <# Nouvelle installation, aussi à côté d'installations existantes (deuxième instance, autre port). Renvoie la
       nouvelle installation, ou $null. -PourRestauration : pas de fin guidée (la sauvegarde apporte les comptes). #>
    param([string]$NomPropose = 'jed', [switch]$PourRestauration, [string]$VersionSauvegarde = '')
    # 2.0.4-rc3 (R12) : $VersionSauvegarde = version qui a fait la sauvegarde à restaurer (ou à importer) : une archive
    # plus ancienne est refusée avant l'installation ; celle de cet assistant est proposée d'emblée.
    $titre = 'Nouvelle installation'
    if ($PourRestauration) { $titre = 'Nouvelle installation pour y restaurer la sauvegarde' }
    $f = New-FenetreJed $titre 760 700
    $volumes = Get-VolumesDockerJed
    $f.Controls.Add((New-EtiquetteJed 'Archive de J-ed (.zip) :' 16 12 720 22))
    $tArchive = New-ZoneTexteJed 16 36
    $bArchive = New-BoutonJed 'Choisir…' 586 34 140 30
    $bGitHub = New-BoutonJed 'Télécharger la dernière version (GitHub)' 16 68 330 32
    $infoGitHub = New-EtiquetteJed '' 356 72 370 44
    $f.Controls.Add((New-EtiquetteJed 'Empreinte de l''archive (.sha256) :' 16 118 720 22))
    $tEmpreinte = New-ZoneTexteJed 16 142
    $bEmpreinte = New-BoutonJed 'Choisir…' 586 140 140 30
    $f.Controls.Add((New-EtiquetteJed 'Nom de l''installation (lettres minuscules, chiffres, tirets) :' 16 180 470 22))
    $tNom = New-ZoneTexteJed 16 204 300
    $tNom.Text = Get-NomLibreJed $NomPropose
    $f.Controls.Add((New-EtiquetteJed 'Port :' 340 180 100 22))
    $tPort = New-ZoneTexteJed 340 204 100
    $tPort.Text = "$(Get-PortLibreJed $script:Installations)"
    $infoNom = New-EtiquetteJed '' 456 196 280 44
    $f.Controls.Add((New-EtiquetteJed 'Emplacement (un dossier neuf) :' 16 244 720 22))
    $tDossier = New-ZoneTexteJed 16 268
    $bDossier = New-BoutonJed 'Choisir…' 586 266 140 30   # 2.0.2-rc5 (R23) : libellé coupé auparavant
    $f.Controls.Add((New-EtiquetteJed 'Dossier des sauvegardes de cette installation :' 16 306 720 22))
    $tSauv = New-ZoneTexteJed 16 330
    $bSauv = New-BoutonJed 'Choisir…' 586 328 140 30
    $cArgos = New-Object System.Windows.Forms.CheckBox
    $cArgos.Text = 'Traduction hors ligne Argos (conseillée ; environ 2 Go de plus)'
    $cArgos.Location = New-Object System.Drawing.Point(16, 368); $cArgos.Size = New-Object System.Drawing.Size(700, 26)
    $cArgos.Checked = $true
    $cProxy = New-Object System.Windows.Forms.CheckBox
    $cProxy.Text = 'Mon réseau passe par un proxy : utiliser celui de Windows'
    $cProxy.Location = New-Object System.Drawing.Point(16, 398); $cProxy.Size = New-Object System.Drawing.Size(500, 26)
    $tProxy = New-ZoneTexteJed 36 428 320
    # 2.0.2-rc6 (N4) : vérifier Docker avant d'installer (sinon, derrière un proxy, échec à la construction).
    $bInternet = New-BoutonJed 'Docker joint-il Internet ?' 366 426 220 30
    $proxyDetecte = Get-ProxySystemeJed
    if ($proxyDetecte) { $cProxy.Checked = $true; $tProxy.Text = $proxyDetecte }
    $tProxy.Enabled = $cProxy.Checked
    $cProxy.Add_CheckedChanged({ $tProxy.Enabled = $cProxy.Checked })
    $controle = New-EtiquetteJed 'Choisissez l''archive, ou téléchargez la dernière version.' 16 468 710 66
    $bInstaller = New-BoutonJed 'Installer' 376 600 200
    $bInstaller.Enabled = $false
    $bInstaller.DialogResult = 'OK'
    $bAnnuler = New-BoutonJed 'Annuler' 586 600 140
    $bAnnuler.DialogResult = 'Cancel'
    $f.CancelButton = $bAnnuler
    $f.Controls.AddRange(@($tArchive, $bArchive, $bGitHub, $infoGitHub, $tEmpreinte, $bEmpreinte, $tNom, $tPort, $infoNom,
        $tDossier, $bDossier, $tSauv, $bSauv, $cArgos, $cProxy, $tProxy, $bInternet, $controle, $bInstaller, $bAnnuler))
    $etat = @{ Version = ''; ArchiveOk = $false; DossierChoisi = $false; Parent = ''; Repris = $false }
    # 2.0.2-rc6 (N9) : après une installation qui n'a pas abouti, la fenêtre reprend les choix de la tentative
    # précédente (l'utilisateur croyait refaire « les mêmes choix » ; Argos, décoché, était revenu coché).
    $avant = $script:DerniersChoixInstallation
    if ($avant -and [bool]$avant.PourRestauration -eq [bool]$PourRestauration) {
        $tArchive.Text = $avant.Archive; $tEmpreinte.Text = $avant.Empreinte
        $tNom.Text = $avant.Nom; $tPort.Text = $avant.Port; $tSauv.Text = $avant.Sauvegardes
        $cArgos.Checked = $avant.Argos; $cProxy.Checked = $avant.Proxy; $tProxy.Text = $avant.ProxyTexte
        $tProxy.Enabled = $cProxy.Checked
        if ($avant.DossierChoisi) { $etat.DossierChoisi = $true; $etat.Parent = $avant.Parent }
        $etat.Repris = $true
    }

    $proposer = {
        # Emplacement et dossier des sauvegardes proposés d'après le nom et la version (sauf choix de l'utilisateur).
        if (-not $etat.DossierChoisi) { $tDossier.Text = Get-EmplacementParDefautJed $script:Installations $tNom.Text $etat.Version }
        elseif ($etat.Parent) { $tDossier.Text = [System.IO.Path]::Combine($etat.Parent, "$($tNom.Text)-$($etat.Version)") }
        $parent = Split-Path -Parent $tDossier.Text
        $tSauv.Text = [System.IO.Path]::Combine($parent, "sauvegardes-$($tNom.Text)")
    }
    $valider = {
        $bInstaller.Enabled = $false
        $n = Test-NomProjetJed $tNom.Text $script:Installations $volumes
        $port = 0
        [void][int]::TryParse($tPort.Text, [ref]$port)
        $p = Test-PortJed $port $script:Installations
        if (-not $n.Ok) { $infoNom.Text = $n.Raison; $infoNom.ForeColor = $script:Couleurs['erreur'] }
        elseif (-not $p.Ok) { $infoNom.Text = $p.Raison; $infoNom.ForeColor = $script:Couleurs['erreur'] }
        else { $infoNom.Text = 'Nom et port libres.'; $infoNom.ForeColor = $script:Couleurs['ok'] }
        $dossierOk = $tDossier.Text -and -not (Test-Path -LiteralPath $tDossier.Text)
        if (-not $dossierOk -and $tDossier.Text) { $controle.Text = "Le dossier $($tDossier.Text) existe déjà : choisissez un autre nom ou un autre emplacement."; $controle.ForeColor = $script:Couleurs['erreur'] }
        $bInstaller.Enabled = ($etat.ArchiveOk -and $n.Ok -and $p.Ok -and $dossierOk)
    }
    $verifierArchive = {
        $etat.ArchiveOk = $false
        if ($tArchive.Text) {
            $f.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
            $e = Test-EmpreinteJed -Archive $tArchive.Text -Empreinte $tEmpreinte.Text
            $v = $null
            if ($e.Ok) { try { $v = Get-VersionArchiveJed $tArchive.Text } catch { } }
            $f.Cursor = [System.Windows.Forms.Cursors]::Default
            if (-not $e.Ok) { $controle.Text = $e.Raison; $controle.ForeColor = $script:Couleurs['erreur'] }
            elseif (-not $v) { $controle.Text = "Ce n'est pas une archive de J-ed (fichier VERSION absent)."; $controle.ForeColor = $script:Couleurs['erreur'] }
            elseif ($trop = Test-ArchivePourSauvegardeJed $v $VersionSauvegarde) { $controle.Text = $trop; $controle.ForeColor = $script:Couleurs['erreur'] }
            else {
                $etat.Version = $v
                $etat.ArchiveOk = $true
                $controle.Text = "Archive de la version $v : empreinte conforme."
                $controle.ForeColor = $script:Couleurs['ok']
                & $proposer
            }
        }
        & $valider
    }
    $tNom.Add_TextChanged({ & $proposer; & $valider })
    $tPort.Add_TextChanged({ & $valider })
    $bArchive.Add_Click({
        $d = New-Object System.Windows.Forms.OpenFileDialog
        $d.Filter = 'Archive de J-ed (*.zip)|*.zip'
        if ($d.ShowDialog() -eq 'OK') {
            $tArchive.Text = $d.FileName
            $infoGitHub.Text = ''   # 2.0.2-rc5 (R15) : le message du téléchargement ne vaut plus pour cette archive
            $trouvee = Find-FichierEmpreinteJed $d.FileName
            if ($trouvee) { $tEmpreinte.Text = $trouvee } else { $tEmpreinte.Text = '' }
            & $verifierArchive
        }
    })
    $bEmpreinte.Add_Click({
        $d = New-Object System.Windows.Forms.OpenFileDialog
        $d.Filter = 'Empreinte (*.sha256)|*.sha256|Tous les fichiers (*.*)|*.*'
        if ($d.ShowDialog() -eq 'OK') { $tEmpreinte.Text = $d.FileName; & $verifierArchive }
    })
    $bGitHub.Add_Click({
        $f.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
        $info = Get-DerniereVersionGitHubJed
        $f.Cursor = [System.Windows.Forms.Cursors]::Default
        if (-not $info.Ok) { $infoGitHub.Text = $info.Raison; $infoGitHub.ForeColor = $script:Couleurs['erreur']; return }
        $trop = Test-ArchivePourSauvegardeJed $info.Version $VersionSauvegarde
        if ($trop) { $infoGitHub.Text = "Dernière version publiée : $($info.Version). $trop"; $infoGitHub.ForeColor = $script:Couleurs['erreur']; return }
        $taille = Format-NombreJed ($info.Archive.Taille / 1MB)
        $dossier = Get-DossierTelechargementsJed
        if (-not (Confirm-ChoixJed "Télécharger J-ed $($info.Version) ($taille Mo) dans $dossier ?")) { return }
        $f.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
        $infoGitHub.Text = 'Téléchargement…'
        [System.Windows.Forms.Application]::DoEvents()
        $t = Save-DerniereVersionJed $info $dossier
        $f.Cursor = [System.Windows.Forms.Cursors]::Default
        if (-not $t.Archive -or -not (Test-Path -LiteralPath $t.Archive)) { $infoGitHub.Text = $t.Raison; $infoGitHub.ForeColor = $script:Couleurs['erreur']; return }
        $infoGitHub.Text = "Version $($info.Version) téléchargée."
        $infoGitHub.ForeColor = $script:Couleurs['ok']
        $tArchive.Text = $t.Archive
        $tEmpreinte.Text = $t.Empreinte
        & $verifierArchive
    })
    $bDossier.Add_Click({
        $d = New-Object System.Windows.Forms.FolderBrowserDialog
        $d.Description = 'Dossier dans lequel créer l''installation (un sous-dossier « nom-version » y sera créé)'
        if ($d.ShowDialog() -eq 'OK') { $etat.DossierChoisi = $true; $etat.Parent = $d.SelectedPath; & $proposer; & $valider }
    })
    $bSauv.Add_Click({
        $d = New-Object System.Windows.Forms.FolderBrowserDialog
        $d.Description = 'Dossier des sauvegardes de cette installation'
        if ($d.ShowDialog() -eq 'OK') { $tSauv.Text = $d.SelectedPath }
    })
    $bInternet.Add_Click({
        [void](Start-OperationJed 'Docker joint-il Internet ?' {
            param($surLigne, $surAttente, $surEtape)
            & $surEtape 'Téléchargement de l''image de base de J-ed (python:3.12-slim-bookworm)…'
            $d = Invoke-DockerJed '' (Get-CommandeAccesRegistreJed) -SurAttente $surAttente -SurLigne $surLigne
            if ($d.Code -eq 0) { return New-ResultatJed 'ok' 'Docker joint Internet' 'L''installation pourra télécharger ce dont elle a besoin.' $null $null }
            return New-ResultatJed 'erreur' 'Docker ne joint pas Internet' (Get-ConseilProxyDockerJed $tProxy.Text) $null $null
        })
    })
    $f.Add_Shown({
        if (-not $etat.Repris -and -not $tArchive.Text -and $VersionSauvegarde) {
            $propre = Find-ArchiveAssistantJed (Split-Path -Parent $Ici)
            if ($propre) { $tArchive.Text = $propre.Archive; $tEmpreinte.Text = $propre.Empreinte; & $verifierArchive; return }
        }
        if ($etat.Repris -and $tArchive.Text) { & $verifierArchive; $tSauv.Text = $avant.Sauvegardes } else { & $proposer; & $valider }
        if ($etat.Repris -and $etat.ArchiveOk) { $controle.Text += ' Choix de la tentative précédente repris.' }
    })
    if ($f.ShowDialog() -ne 'OK') { return $null }

    $proxy = ''
    if ($cProxy.Checked) {
        $tp = Test-AdresseProxyJed $tProxy.Text
        if (-not $tp.Ok) { Show-ErreurJed "Proxy : $($tp.Raison)"; return $null }
        $proxy = $tProxy.Text
    }
    # Le script de l'archive s'il existe (2.0.2 et suivantes), sinon celui de l'assistant.
    $temp = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), 'J-ed', "installation-$(Get-Date -Format 'yyyyMMdd-HHmmss')")
    $scriptInst = Export-ScriptArchiveJed -Archive $tArchive.Text -Nom 'installer-j-ed.ps1' -Dossier $temp
    if (-not $scriptInst) { $scriptInst = [System.IO.Path]::Combine($Racine, 'installer-j-ed.ps1') }
    $port = [int]$tPort.Text
    $arguments = New-ArgumentsInstallationJed -Script $scriptInst -Archive $tArchive.Text -Empreinte $tEmpreinte.Text `
        -Destination $tDossier.Text -Nom $tNom.Text -Port $port -DossierSauvegardes $tSauv.Text -Proxy $proxy -SansArgos:(-not $cArgos.Checked)
    $destination = $tDossier.Text
    $restauration = [bool]$PourRestauration
    $r = Start-OperationJed "Installer « $($tNom.Text) »" {
        param($surLigne, $surAttente, $surEtape)
        $ligneEtEtape = { param($l) & $surLigne (Convert-LigneInstallationJed $l -PourRestauration:$restauration); if ($l -match '^== (.+)$') { & $surEtape $Matches[1] } }
        $x = Invoke-ScriptJed -Arguments $arguments -SurLigne $ligneEtEtape -SurAttente $surAttente
        $m = Get-MessageInstallationJed $x.Code -PourRestauration:$restauration -Lignes $x.Lignes
        $res = New-ResultatJed $m.Niveau $m.Titre $m.Texte $x.Journal $null
        if ($x.Code -in @(1, 3, 5)) { $res = Add-ExplicationJed $res $x.Lignes }
        $conseil = Get-ConseilDossierInstallationJed $x.Code $x.Lignes   # 2.0.2 (N15)
        if ($conseil) { $res.Texte += "`n`n$conseil" }
        return $res
    }
    if (-not $r -or $r.Niveau -ne 'ok') {
        $script:DerniersChoixInstallation = @{ PourRestauration = [bool]$PourRestauration; Archive = $tArchive.Text
            Empreinte = $tEmpreinte.Text; Nom = $tNom.Text; Port = $tPort.Text; Sauvegardes = $tSauv.Text
            Argos = $cArgos.Checked; Proxy = $cProxy.Checked; ProxyTexte = $tProxy.Text
            DossierChoisi = $etat.DossierChoisi; Parent = $etat.Parent }
        return $null
    }
    $script:DerniersChoixInstallation = $null
    Add-InstallationListeJed -Fichier $script:Liste -Dossier $destination
    Update-ListeJed
    $nouvelle = Get-InstallationJed $destination
    $nouvelle.Etat = 'en marche'
    if (-not $PourRestauration) { Show-FinInstallationJed $nouvelle }
    return $nouvelle
}

# --- Opérations de maintenance --------------------------------------------------------------------------

function Read-ConfirmationJed([string]$Texte, [string]$Mot, [string]$Titre = 'Confirmation') {
    # Confirmation forte : il faut taper le mot demandé (RESTAURER, REINITIALISER).
    $f = New-FenetreJed $Titre 620 330
    $f.Controls.Add((New-EtiquetteJed $Texte 16 14 580 150))
    $f.Controls.Add((New-EtiquetteJed "Pour confirmer, tapez $Mot :" 16 172 580 24))
    $t = New-ZoneTexteJed 16 198 300
    $bOk = New-BoutonJed 'Confirmer' 266 240 160
    $bOk.Enabled = $false
    $bOk.DialogResult = 'OK'
    $bNon = New-BoutonJed 'Annuler' 436 240 160
    $bNon.DialogResult = 'Cancel'
    $f.CancelButton = $bNon
    $t.Add_TextChanged({ $bOk.Enabled = ($t.Text -ceq $Mot) })
    $f.Controls.AddRange(@($t, $bOk, $bNon))
    return ($f.ShowDialog() -eq 'OK' -and $t.Text -ceq $Mot)
}

function Show-RestaurationJed {
    $choisie = $null
    if ($script:ListeVue.SelectedItems.Count -gt 0) { $choisie = $script:ListeVue.SelectedItems[0].Tag }
    $d = New-Object System.Windows.Forms.OpenFileDialog
    $d.Filter = 'Sauvegarde de J-ed (*.tar)|*.tar'
    $d.Title = 'Sauvegarde à restaurer'
    if ($choisie -and $choisie.DossierSauvegardes -and (Test-Path -LiteralPath $choisie.DossierSauvegardes)) { $d.InitialDirectory = $choisie.DossierSauvegardes }
    if ($d.ShowDialog() -ne 'OK') { return }
    $fichier = $d.FileName

    $f = New-FenetreJed 'Restaurer une sauvegarde' 680 430
    $f.Controls.Add((New-EtiquetteJed "Sauvegarde : $fichier" 16 14 640 44))
    # 2.0.4 (lot 3) : origine lue dans la sauvegarde (version de J-ed, système, installation, date).
    $f.Controls.Add((New-EtiquetteJed (Get-OrigineSauvegardeJed $fichier).Texte 16 240 640 44))
    $rNouvelle = New-Object System.Windows.Forms.RadioButton
    $rNouvelle.Text = 'Dans une nouvelle installation (conseillé : rien d''existant n''est touché)'
    $rNouvelle.Location = New-Object System.Drawing.Point(16, 66); $rNouvelle.Size = New-Object System.Drawing.Size(640, 26)
    $rNouvelle.Checked = $true
    $rExistante = New-Object System.Windows.Forms.RadioButton
    # 2.0.2-rc6 (N12) : libellé sur deux lignes (il était coupé).
    $rExistante.Location = New-Object System.Drawing.Point(16, 94); $rExistante.Size = New-Object System.Drawing.Size(640, 44)
    $rExistante.TextAlign = 'TopLeft'; $rExistante.CheckAlign = 'TopLeft'
    if ($choisie -and $choisie.Valide) {
        $rExistante.Text = "Dans « $($choisie.Nom) » : sa base actuelle sera REMPLACÉE`n(une sauvegarde de sécurité est faite avant)"
    } else {
        $rExistante.Text = 'Dans une installation existante (choisissez-la d''abord dans la liste)'
        $rExistante.Enabled = $false
    }
    $note = New-EtiquetteJed ("Bon à savoir : si la sauvegarde vient d'une autre installation de cet ordinateur, l'assistant propose de reprendre " +
        "sa clé de chiffrement : les clés d'API restent alors utilisables. Sinon, chaque utilisateur concerné est prévenu " +
        "dans J-ed qu'il doit ressaisir les siennes. Une sauvegarde d'une version plus ancienne est mise à niveau au redémarrage.") 16 146 640 90
    $bOk = New-BoutonJed 'Continuer' 316 330 160
    $bOk.DialogResult = 'OK'
    $bNon = New-BoutonJed 'Annuler' 496 330 160
    $bNon.DialogResult = 'Cancel'
    $f.CancelButton = $bNon
    $f.Controls.AddRange(@($rNouvelle, $rExistante, $note, $bOk, $bNon))
    if ($f.ShowDialog() -ne 'OK') { return }

    if ($rNouvelle.Checked) {
        $base = 'jed'
        if ($choisie -and $choisie.Nom) { $base = "$($choisie.Nom)-copie" }
        $cible = Show-NouvelleInstallationJed -NomPropose $base -PourRestauration -VersionSauvegarde (Get-OrigineSauvegardeJed $fichier).Version
        if (-not $cible) { return }
    } else {
        $cible = $choisie
        if ($cible.Etat -ne 'en marche') { Show-InfoJed "« $($cible.Nom) » est arrêtée : démarrez-la d'abord."; return }
        $texte = "La base actuelle de « $($cible.Nom) » va être remplacée par celle de la sauvegarde. J-ed fait d'abord une sauvegarde de sécurité de l'état actuel."
        if ($cible.Protegee) { $texte = "ATTENTION : $(Get-TexteProtegeeJed $cible)`n`n" + $texte + "`n`nConseil : restaurez plutôt dans une nouvelle installation." }
        if (-not (Read-ConfirmationJed $texte 'RESTAURER' 'Restaurer une sauvegarde')) { return }
    }
    [void](Start-OperationJed "Restaurer dans « $($cible.Nom) »" {
        param($surLigne, $surAttente, $surEtape)
        & $surEtape 'Restauration en cours (une à quelques minutes)…'
        # 2.0.4 (lot 1) : reprise de la clé de chiffrement de l'installation d'origine, proposée (Oui conseillé).
        $surReprise = {
            param($origine)
            return Confirm-ChoixJed ("Des clés d'API de cette sauvegarde ne sont pas lisibles dans « $($cible.Nom) ».`n`n" +
                "« $($origine.Nom) » sait les lire (même clé de chiffrement). Reprendre sa clé de chiffrement ?`n`n" +
                "Oui (conseillé) : les clés d'API restent utilisables, personne n'a rien à ressaisir. Une copie du fichier .env " +
                "est gardée.`nNon : chaque utilisateur concerné sera prévenu de ressaisir ses clés.") 'Clés d''API'
        }
        $x = Invoke-RestaurationJed $cible $fichier -SurAttente $surAttente -SurLigne $surLigne -SurReprise $surReprise
        if ($x.Ok) { return New-ResultatJed 'ok' 'Sauvegarde restaurée' $x.Message $null $null }
        return Add-ExplicationJed (New-ResultatJed 'erreur' 'Restauration impossible' $x.Message $null $null) @($x.Message)
    })
    Update-ListeJed
}

function Show-MotDePasseJed {
    $i = Get-ChoixJed
    if (-not $i) { return }
    if ($i.Etat -ne 'en marche') { Show-InfoJed "« $($i.Nom) » est arrêtée : démarrez-la d'abord."; return }
    $script:Fenetre.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    $c = Get-ComptesJed $i -SurAttente { [System.Windows.Forms.Application]::DoEvents() }
    $script:Fenetre.Cursor = [System.Windows.Forms.Cursors]::Default
    if (-not $c.Ok) { Show-ErreurJed $c.Raison; return }
    if ($c.Comptes.Count -eq 0) { Show-InfoJed "Aucun compte : ouvrez $(Get-AdressePremierDemarrageJed $i) pour créer le compte administrateur."; return }
    $f = New-FenetreJed "Mot de passe oublié — « $($i.Nom) »" 600 380
    $f.Controls.Add((New-EtiquetteJed 'Compte :' 16 16 560 22))
    $liste = New-Object System.Windows.Forms.ComboBox
    $liste.DropDownStyle = 'DropDownList'
    $liste.Location = New-Object System.Drawing.Point(16, 40); $liste.Size = New-Object System.Drawing.Size(560, 26)
    foreach ($compte in $c.Comptes) {
        $libelle = "$($compte.identifiant)"
        if ($compte.nom) { $libelle += " — $($compte.nom)" }
        $libelle += " ($($compte.role))"
        [void]$liste.Items.Add($libelle)
    }
    $liste.SelectedIndex = 0
    $f.Controls.Add((New-EtiquetteJed 'Nouveau mot de passe (10 caractères au moins, pas trop simple) :' 16 80 560 22))
    $t1 = New-ZoneTexteJed 16 104 360
    $t1.UseSystemPasswordChar = $true
    $f.Controls.Add((New-EtiquetteJed 'Le même, une seconde fois :' 16 140 560 22))
    $t2 = New-ZoneTexteJed 16 164 360
    $t2.UseSystemPasswordChar = $true
    $info = New-EtiquetteJed 'Le mot de passe n''est écrit nulle part : ni dans un fichier, ni dans un journal.' 16 204 560 44
    $bOk = New-BoutonJed 'Changer le mot de passe' 196 280 220
    $bOk.DialogResult = 'OK'
    $bNon = New-BoutonJed 'Annuler' 426 280 150
    $bNon.DialogResult = 'Cancel'
    $f.CancelButton = $bNon
    $f.Controls.AddRange(@($liste, $t1, $t2, $info, $bOk, $bNon))
    if ($f.ShowDialog() -ne 'OK') { return }
    if ($t1.Text -cne $t2.Text) { Show-ErreurJed 'Les deux saisies sont différentes : rien n''a changé.'; return }
    $probleme = Get-ProblemeMotDePasseJed $t1.Text   # 2.0.3 (R8) : dit tout de suite, sans appeler J-ed
    if ($probleme) { $t1.Text = ''; $t2.Text = ''; Show-ErreurJed "$probleme`n`nRien n'a changé."; return }
    $compte = $c.Comptes[$liste.SelectedIndex].identifiant
    $mot = $t1.Text
    $t1.Text = ''; $t2.Text = ''
    $script:Fenetre.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    $x = Set-MotDePasseJed $i $compte $mot -SurAttente { [System.Windows.Forms.Application]::DoEvents() }
    $mot = $null
    $script:Fenetre.Cursor = [System.Windows.Forms.Cursors]::Default
    if ($x.Ok) { Show-InfoJed "Mot de passe changé pour « $compte ». Si le compte était bloqué par trop d'essais, attendez 15 minutes." }
    else { Show-ErreurJed "Rien n'a changé.`n`n$($x.Message)" }
}

function Start-VerificationMigrationJed {
    $i = Get-ChoixJed
    if (-not $i) { return }
    $script = Get-ScriptInstallationJed $i 'verifier-migration.ps1' $Racine
    $arguments = New-ArgumentsMigrationJed $script $i.Dossier
    [void](Start-OperationJed "Vérifier la migration de « $($i.Nom) »" {
        param($surLigne, $surAttente, $surEtape)
        & $surEtape 'Vérification de la migration…'
        $x = Invoke-ScriptJed -Arguments $arguments -SurLigne $surLigne -SurAttente $surAttente -Dossier $i.Dossier
        $m = Get-MessageVerificationJed $x.Code
        return New-ResultatJed $m.Niveau $m.Titre $m.Texte $null $null
    })
}

function Start-ReinitialisationJed {
    $i = Get-ChoixJed
    if (-not $i) { return }
    if (-not $i.Essai) { Show-InfoJed "« $($i.Nom) » n'est pas une installation d'essai (son nom ne contient pas « essai ») : la réinitialisation est réservée aux essais."; return }
    $script = [System.IO.Path]::Combine($i.Dossier, 'reinitialiser-essai.ps1')
    if (-not (Test-Path -LiteralPath $script)) { Show-ErreurJed "reinitialiser-essai.ps1 est absent du dossier de « $($i.Nom) »."; return }
    $f = New-FenetreJed "Réinitialiser l'essai « $($i.Nom) »" 640 420
    $f.Controls.Add((New-EtiquetteJed ("La réinitialisation EFFACE les données de cet essai (base, notices, journaux) puis le redémarre vide. " +
        "Le script refuse toute installation qui n'est pas un essai.") 16 14 600 66))
    # 2.0.2-rc5 (R20) : deux options indépendantes, présentées comme telles.
    $options = New-EtiquetteJed 'Options (vous pouvez cocher les deux) :' 16 86 600 24
    $options.Font = $script:PoliceGras
    $cSauver = New-Object System.Windows.Forms.CheckBox
    $cSauver.Text = 'Faire d''abord une sauvegarde de l''essai (conseillé)'
    $cSauver.Location = New-Object System.Drawing.Point(16, 114); $cSauver.Size = New-Object System.Drawing.Size(600, 26)
    $cSauver.Checked = ($i.Etat -eq 'en marche')
    $cSauver.Enabled = ($i.Etat -eq 'en marche')
    $noteSauver = New-EtiquetteJed 'Pour pouvoir revenir en arrière. Possible seulement si l''essai est en marche.' 36 140 580 22
    $noteSauver.ForeColor = [System.Drawing.Color]::DimGray
    $cComplet = New-Object System.Windows.Forms.CheckBox
    $cComplet.Text = 'Réinitialisation complète'
    $cComplet.Location = New-Object System.Drawing.Point(16, 172); $cComplet.Size = New-Object System.Drawing.Size(600, 26)
    $noteComplet = New-EtiquetteJed ('Efface aussi les paquets de langues Argos de cet essai et, si aucune autre installation ne s''en sert, ' +
        'les images de J-ed. L''essai reste alors arrêté : « Démarrer » le reconstruit.') 36 198 580 48
    $noteComplet.ForeColor = [System.Drawing.Color]::DimGray
    $bOk = New-BoutonJed 'Continuer' 296 310 160
    $bOk.DialogResult = 'OK'
    $bNon = New-BoutonJed 'Annuler' 466 310 150
    $bNon.DialogResult = 'Cancel'
    $f.CancelButton = $bNon
    $f.Controls.AddRange(@($options, $cSauver, $noteSauver, $cComplet, $noteComplet, $bOk, $bNon))
    if ($f.ShowDialog() -ne 'OK') { return }
    if (-not (Read-ConfirmationJed "Les données de l'essai « $($i.Nom) » vont être effacées." 'REINITIALISER' 'Réinitialiser l''essai')) { return }
    $sauver = $cSauver.Checked
    $complet = $cComplet.Checked
    $arguments = New-ArgumentsReinitialisationJed $script -Complet:$complet
    [void](Start-OperationJed "Réinitialiser l'essai « $($i.Nom) »" {
        param($surLigne, $surAttente, $surEtape)
        if ($sauver) {
            & $surEtape 'Sauvegarde avant effacement…'
            $s = Invoke-SauvegardeJed $i -SurAttente $surAttente -SurLigne $surLigne
            if (-not $s.Ok) { return New-ResultatJed 'erreur' 'Sauvegarde impossible : rien n''a été effacé' $s.Message $null $null }
            & $surLigne $s.Message
        }
        & $surEtape 'Réinitialisation…'
        $ligneEtEtape = { param($l) & $surLigne $l; if ($l -match '^== (.+)$') { & $surEtape $Matches[1] } }
        $x = Invoke-ScriptJed -Arguments $arguments -Dossier $i.Dossier -Entree "REINITIALISER`n" -SurLigne $ligneEtEtape -SurAttente $surAttente
        $m = Get-MessageReinitialisationJed -Code $x.Code -Lignes $x.Lignes -Complet:$complet -Dossier $i.Dossier
        $res = New-ResultatJed $m.Niveau $m.Titre $m.Texte $null $null
        if ($x.Code -ne 0) { $res = Add-ExplicationJed $res $x.Lignes }
        return $res
    })
    Update-ListeJed
}

# --- Maintenance -------------------------------------------------------------------------------------

function Start-SauvegardeJed {
    $i = Get-ChoixJed
    if (-not $i) { return }
    if ($i.Etat -ne 'en marche') { Show-InfoJed "« $($i.Nom) » est arrêtée : démarrez-la d'abord."; return }
    [void](Start-OperationJed "Sauvegarder « $($i.Nom) »" {
        param($surLigne, $surAttente, $surEtape)
        & $surEtape 'Sauvegarde en cours (une à quelques minutes)…'
        & $surLigne 'Sauvegarde en cours, patientez : J-ed affiche son résultat à la fin.'
        $s = Invoke-SauvegardeJed $i -SurAttente $surAttente -SurLigne $surLigne
        if ($s.Ok) { return New-ResultatJed 'ok' 'Sauvegarde faite' $s.Message $null $s.Copie }
        return Add-ExplicationJed (New-ResultatJed 'erreur' 'Sauvegarde impossible' $s.Message $null $null) @($s.Message)
    })
    Update-ListeJed
}

function Show-MaintenanceJed {
    $f = New-FenetreJed 'Opérations de maintenance' 620 562
    $f.Controls.Add((New-EtiquetteJed 'Pour l''installation choisie dans la liste :' 16 14 570 24))
    $bSauver = New-BoutonJed 'Créer une sauvegarde' 16 46 270 36
    $bDossier = New-BoutonJed 'Dossier des sauvegardes' 296 46 290 36
    $bRestaurer = New-BoutonJed 'Restaurer une sauvegarde' 16 92 270 36
    $bMotDePasse = New-BoutonJed 'Mot de passe oublié' 296 92 290 36
    $bMigration = New-BoutonJed 'Vérifier la migration' 16 138 270 36
    $bEssai = New-BoutonJed 'Réinitialiser l''essai' 296 138 290 36
    # 2.0.4 (lot 2b) : 7e bouton, dont le libellé suit l'installation choisie (ouverte au réseau ou non).
    $bReseau = New-BoutonJed (Get-TexteBoutonReseauJed) 16 184 570 36
    $bReseau.Add_Click({ Show-ReseauLocalJed; $bReseau.Text = Get-TexteBoutonReseauJed })
    # 2.0.4 (lot 3b) : passer J-ed sur un autre ordinateur.
    $bExporter = New-BoutonJed 'Exporter l''installation' 16 230 270 36
    $bImporter = New-BoutonJed 'Importer une installation' 296 230 290 36
    $bExporter.Add_Click({ Show-ExportJed })
    $bImporter.Add_Click({ Show-ImportJed })
    # 2.0.5 (lot 1) : place occupée par toutes les installations de la liste (lecture seule).
    $bPlace = New-BoutonJed 'Place occupée (installations, sauvegardes, Docker)' 16 276 280 36
    $bPlace.Add_Click({ Start-PlaceOccupeeJed })
    # 2.0.5 (lot 2) : faire du ménage (anciens dossiers à la Corbeille, images inutilisées, cache de Docker).
    $bMenage = New-BoutonJed 'Faire du ménage…' 306 276 280 36
    $bMenage.Add_Click({ Show-MenageJed })
    # 2.0.5 (lot 3, R16) : ajouter ou retirer l'IA locale (Ollama), comme le mode réseau.
    $bIa = New-BoutonJed 'IA locale : ajouter ou retirer' 16 322 280 36
    $bIa.Add_Click({ Show-IaLocaleJed })
    # 2.0.5 (lot 4) : désinstaller (dernière sauvegarde d'abord ; « tout effacer » demande de taper SUPPRIMER).
    $bDesinstaller = New-BoutonJed 'Désinstaller…' 306 322 280 36
    $bDesinstaller.Add_Click({ Show-DesinstallationJed })
    $note = New-EtiquetteJed 'Restaurer : choisissez d''abord, dans la liste, l''installation dont vient la sauvegarde (son dossier des sauvegardes s''ouvre). Réinitialiser l''essai : seulement une installation d''essai. Exporter / Importer : passer J-ed sur un autre ordinateur. Place occupée : rien n''est modifié. Ménage : une liste à cocher, rien n''est fait sans votre accord. Désinstaller : toujours une dernière sauvegarde d''abord.' 16 370 570 76
    $bRestaurer.Add_Click({ Show-RestaurationJed })
    $bMotDePasse.Add_Click({ Show-MotDePasseJed })
    $bMigration.Add_Click({ Start-VerificationMigrationJed })
    $bEssai.Add_Click({ Start-ReinitialisationJed })
    $bFermer = New-BoutonJed 'Fermer' 416 462 170
    $bFermer.Add_Click({ $f.Close() })
    $bSauver.Add_Click({ Start-SauvegardeJed })
    $bDossier.Add_Click({
        $i = Get-ChoixJed
        if (-not $i) { return }
        if (-not $i.DossierSauvegardes) {
            Show-InfoJed "Aucun dossier des sauvegardes n'est réglé pour « $($i.Nom) » (ligne DOSSIER_SAUVEGARDES du fichier .env) : ses sauvegardes restent dans Docker."
            return
        }
        Open-DossierJed $i.DossierSauvegardes
    })
    $f.Controls.AddRange(@($bSauver, $bDossier, $bRestaurer, $bMotDePasse, $bMigration, $bEssai, $bReseau, $bExporter, $bImporter, $bPlace, $bMenage, $bIa, $bDesinstaller, $note, $bFermer))
    [void]$f.ShowDialog()
}

function Show-IaLocaleJed {
    <# 2.0.5 (lot 3, R16, R19, D6) : ajouter ou retirer l'IA locale de l'installation choisie, depuis son dossier en
       service (celui que Docker désigne). Confirmation, puis Set-IaLocaleJed dans la fenêtre de déroulement. #>
    $i = Get-ChoixJed
    if (-not $i) { return }
    $attenteIa = { [System.Windows.Forms.Application]::DoEvents() }
    $s = Get-DossierServiceJed $i -SurAttente $attenteIa
    if (-not $s.Ok) { Show-ErreurJed $s.Raison 'IA locale'; return }
    $active = Test-IaLocaleJed $s.Dossier
    if (-not $active) {
        $texte = "Ajouter l'IA locale (Ollama) à « $($i.Nom) » ?`n`n" +
            "Ce qui sera fait : une copie du fichier .env, « ollama » ajouté à sa ligne COMPOSE_PROFILES, puis J-ed relancé " +
            "depuis son dossier en service :`n$($s.Dossier)`n`n" +
            "La première fois, Docker télécharge l'image d'Ollama (plus d'un Go : plusieurs minutes). Ensuite, dans J-ed, " +
            "Traduction → Moteurs locaux, choisissez et téléchargez un modèle. Un modèle moyen occupe environ 4 Go de mémoire pendant un résumé."
    } else {
        $taille = Get-TailleVolumeJed (Get-NomVolumeModelesJed $i.Nom) -SurAttente $attenteIa
        $modeles = 'Ses modèles sont gardés'
        if ($taille -ge 0) { $modeles += " ($(Format-TailleJed $taille))" }
        $texte = "Retirer l'IA locale de « $($i.Nom) » ?`n`n" +
            "Ce qui sera fait : une copie du fichier .env, « ollama » retiré de sa ligne COMPOSE_PROFILES, l'IA locale arrêtée, " +
            "puis J-ed relancé depuis son dossier en service :`n$($s.Dossier)`n`n" +
            "$modeles : si vous la remettez, elle les retrouve. Pour libérer cette place plus tard : « Faire du ménage »."
    }
    if (-not (Confirm-ChoixJed $texte 'IA locale')) { return }
    $iaInstallation = $i
    $iaActiver = (-not $active)
    $titreIa = "Retirer l'IA locale : « $($i.Nom) »"
    if ($iaActiver) { $titreIa = "Ajouter l'IA locale : « $($i.Nom) »" }
    [void](Start-OperationJed $titreIa {
        param($surLigne, $surAttente, $surEtape)
        & $surEtape 'Modification du réglage (copie du fichier .env gardée)…'
        $r = Set-IaLocaleJed $iaInstallation $iaActiver -SurAttente $surAttente -SurLigne $surLigne -SurEtape $surEtape
        if ($r.Ok) { return New-ResultatJed 'ok' 'IA locale' $r.Message $r.Journal $null }
        return Add-ExplicationJed (New-ResultatJed 'erreur' 'IA locale : rien n''a changé' $r.Message $r.Journal $null) @($r.Message)
    })
    Update-ListeJed
}

function Show-DesinstallationJed {
    <# 2.0.5 (lot 4, D7 et décisions du 09/12) : « Désinstaller… ». Récapitulatif (rien n'est modifié), choix (a) en
       gardant les données ou (b) tout effacer, choix de la dernière sauvegarde (dossier de migration avec les clés
       secrètes, ou copie de la sauvegarde seulement), confirmations tapées (SUPPRIMER pour (b) ; nom de
       l'installation si elle est protégée), puis sauvegarde et désinstallation dans la fenêtre de déroulement. #>
    $i = Get-ChoixJed
    if (-not $i) { return }
    if ($i.Etat -ne 'en marche') { Show-InfoJed "« $($i.Nom) » est arrêtée : démarrez-la d'abord. La dernière sauvegarde se fait avec J-ed en marche." 'Désinstaller'; return }
    $attenteDes = { [System.Windows.Forms.Application]::DoEvents() }
    $script:Fenetre.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try { $planDes = Get-PlanDesinstallationJed $i @($script:Installations) -SurAttente $attenteDes }
    finally { $script:Fenetre.Cursor = [System.Windows.Forms.Cursors]::Default }
    if (-not $planDes.Ok) { Show-ErreurJed $planDes.Raison 'Désinstaller'; return }
    $f = New-FenetreJed "Désinstaller « $($i.Nom) »" 760 700
    $recap = New-Object System.Windows.Forms.TextBox
    $recap.Location = New-Object System.Drawing.Point(16, 14)
    $recap.Size = New-Object System.Drawing.Size(710, 220)
    $recap.Multiline = $true
    $recap.ReadOnly = $true
    $recap.ScrollBars = 'Both'
    $recap.WordWrap = $false
    $recap.Text = (Format-PlanDesinstallationJed $planDes) -join "`r`n"
    $gQuoi = New-Object System.Windows.Forms.GroupBox
    $gQuoi.Text = 'Que faire ?'
    $gQuoi.Location = New-Object System.Drawing.Point(16, 244)
    $gQuoi.Size = New-Object System.Drawing.Size(710, 86)
    $rGarder = New-Object System.Windows.Forms.RadioButton
    $rGarder.Text = '(a) Désinstaller en gardant les données dans Docker (conseillé)'
    $rGarder.Location = New-Object System.Drawing.Point(12, 22); $rGarder.Size = New-Object System.Drawing.Size(680, 26)
    $rGarder.Checked = $true
    $rTout = New-Object System.Windows.Forms.RadioButton
    $rTout.Text = '(b) Tout effacer : aussi les données de cette installation (il faudra taper SUPPRIMER)'
    $rTout.Location = New-Object System.Drawing.Point(12, 50); $rTout.Size = New-Object System.Drawing.Size(680, 26)
    $gQuoi.Controls.AddRange(@($rGarder, $rTout))
    $gSauv = New-Object System.Windows.Forms.GroupBox
    $gSauv.Text = 'Dernière sauvegarde (toujours faite d''abord)'
    $gSauv.Location = New-Object System.Drawing.Point(16, 338)
    $gSauv.Size = New-Object System.Drawing.Size(710, 86)
    $rMigration = New-Object System.Windows.Forms.RadioButton
    $rMigration.Text = 'Dossier de migration : la sauvegarde et les deux clés secrètes (conseillé, pour réinstaller J-ed ailleurs)'
    $rMigration.Location = New-Object System.Drawing.Point(12, 22); $rMigration.Size = New-Object System.Drawing.Size(690, 26)
    $rMigration.Checked = $true
    $rCopie = New-Object System.Windows.Forms.RadioButton
    $rCopie.Text = 'Copie de la sauvegarde seulement (les clés d''API ne seront pas lisibles ailleurs)'
    $rCopie.Location = New-Object System.Drawing.Point(12, 50); $rCopie.Size = New-Object System.Drawing.Size(690, 26)
    $gSauv.Controls.AddRange(@($rMigration, $rCopie))
    $lDest = New-EtiquetteJed 'Où la mettre (clé USB, disque externe, dossier des sauvegardes…) :' 16 432 710 24
    $tDest = New-ZoneTexteJed 16 458 580
    $tDest.Text = Get-DossierBureauJed
    if ($i.DossierSauvegardes -and (Test-Path -LiteralPath $i.DossierSauvegardes -PathType Container)) { $tDest.Text = $i.DossierSauvegardes }
    $bChoisir = New-BoutonJed 'Choisir…' 606 456 120 30
    $bChoisir.Add_Click({
        $d = New-Object System.Windows.Forms.FolderBrowserDialog
        $d.Description = 'Dossier où mettre la dernière sauvegarde'
        if ($d.ShowDialog() -eq 'OK') { $tDest.Text = $d.SelectedPath }
    })
    $lMdp = New-EtiquetteJed 'Mot de passe du dossier de migration (conseillé ; il protège les clés secrètes) :' 16 496 710 24
    $t1 = New-ZoneTexteJed 16 522 300
    $t1.UseSystemPasswordChar = $true
    $lMdp2 = New-EtiquetteJed 'Le même, une seconde fois :' 330 496 300 24
    $t2 = New-ZoneTexteJed 330 522 300
    $t2.UseSystemPasswordChar = $true
    $majMdp = { $t1.Enabled = $rMigration.Checked; $t2.Enabled = $rMigration.Checked }
    $rMigration.Add_CheckedChanged({ & $majMdp })
    & $majMdp
    $bOk = New-BoutonJed 'Désinstaller' 386 600 160 40
    $bNon = New-BoutonJed 'Annuler' 566 600 160 40
    $bNon.DialogResult = 'Cancel'
    $f.CancelButton = $bNon
    $bOk.Add_Click({
        $raison = Test-DestinationSauvegardeFinaleJed $tDest.Text.Trim() $planDes
        if ($raison) { Show-ErreurJed $raison 'Désinstaller'; return }
        if ($rMigration.Checked -and $t1.Text -cne $t2.Text) { Show-ErreurJed 'Les deux saisies du mot de passe sont différentes.' 'Désinstaller'; return }
        if ($rMigration.Checked -and -not $t1.Text -and -not (Confirm-ChoixJed 'Sans mot de passe, les clés secrètes seront lisibles dans le dossier de migration : gardez-le en lieu sûr. Continuer ?' 'Sans mot de passe')) { return }
        $f.Tag = 'faire'
        $f.Close()
    })
    $f.Controls.AddRange(@($recap, $gQuoi, $gSauv, $lDest, $tDest, $bChoisir, $lMdp, $t1, $lMdp2, $t2, $bOk, $bNon))
    [void]$f.ShowDialog()
    if ($f.Tag -ne 'faire') { $t1.Text = ''; $t2.Text = ''; return }
    $toutDes = $rTout.Checked
    $migrationDes = $rMigration.Checked
    $mdpDes = $t1.Text
    $t1.Text = ''; $t2.Text = ''
    $destDes = $tDest.Text.Trim()
    # Confirmations : nom tapé pour l'installation protégée (décision du 09/12) ; SUPPRIMER pour tout effacer (D7).
    if ($planDes.Protegee -and -not (Read-ConfirmationJed ("« $($i.Nom) » est l'installation protégée (vos données réelles). " +
            "Elle va être désinstallée, après une dernière sauvegarde.") $i.Nom 'Installation protégée')) { $mdpDes = $null; return }
    if ($toutDes) {
        $texte = "Tout effacer : les données de « $($i.Nom) » dans Docker seront effacées POUR DE BON " +
            "($(@($planDes.Volumes).Count) volume(s), $(Format-TailleJed $planDes.TailleVolumes)), après la dernière sauvegarde."
        if (-not (Read-ConfirmationJed $texte 'SUPPRIMER' 'Tout effacer')) { $mdpDes = $null; return }
    } elseif (-not (Confirm-ChoixJed "Désinstaller « $($i.Nom) » en gardant ses données dans Docker, après une dernière sauvegarde ?" 'Désinstaller')) {
        $mdpDes = $null; return
    }
    $journalDes = Split-Path -Parent $planDes.Service
    [void](Start-OperationJed "Désinstaller « $($i.Nom) »" {
        param($surLigne, $surAttente, $surEtape)
        & $surEtape 'Dernière sauvegarde (vérifiée)…'
        $s = Save-SauvegardeFinaleJed $planDes.Installation $destDes -Migration:$migrationDes -MotDePasse $mdpDes `
            -SurAttente $surAttente -SurLigne $surLigne -SurEtape $surEtape
        $mdpDes = $null
        if (-not $s.Ok) {
            return Add-ExplicationJed (New-ResultatJed 'erreur' 'Dernière sauvegarde impossible : rien n''a été désinstallé' $s.Message $null $null) @($s.Message)
        }
        & $surLigne $s.Message
        $x = Invoke-DesinstallationJed $planDes $s.Chemin -ToutEffacer:$toutDes -DossierJournal $journalDes `
            -SurLigne $surLigne -SurAttente $surAttente -SurEtape $surEtape
        if ($x.Ok) { return New-ResultatJed 'ok' 'Désinstallation terminée' "Dernière sauvegarde : $($s.Chemin)" $x.Journal $s.Chemin }
        return New-ResultatJed 'attention' 'Désinstallation terminée, avec des éléments gardés' (($x.Gardes + @('Voir le détail ci-dessus.')) -join "`n") $x.Journal $s.Chemin
    })
    $mdpDes = $null
    Update-ListeJed
}

function Show-MenageJed {
    <# 2.0.5 (lot 2) : « Faire du ménage ». Recherche (Find-MenageJed, lecture seule), liste à cocher avec la place
       gagnée, confirmation, puis Invoke-MenageJed dans la fenêtre de déroulement habituelle. #>
    $installationsMenage = @($script:Installations)
    $attenteMenage = { [System.Windows.Forms.Application]::DoEvents() }
    $ancienCurseur = [System.Windows.Forms.Cursor]::Current
    [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
    try { $trouve = Find-MenageJed $installationsMenage -SurAttente $attenteMenage }
    finally { [System.Windows.Forms.Cursor]::Current = $ancienCurseur }
    if (-not $trouve.Ok) { Show-ErreurJed $trouve.Message 'Faire du ménage'; return }
    $cands = @($trouve.Candidats)
    if (-not $cands.Count) {
        $texte = 'Rien à enlever : pas d''ancien dossier, d''image inutilisée ni de cache.'
        if ($trouve.Avis.Count) { $texte += "`n`n" + ($trouve.Avis -join "`n`n") }
        Show-InfoJed $texte 'Faire du ménage'
        return
    }
    $f = New-FenetreJed 'Faire du ménage' 820 600
    $intro = New-EtiquetteJed 'Cochez ce que vous voulez enlever. Les dossiers vont à la Corbeille (récupérables). Jamais enlevés : les sauvegardes, les données de J-ed dans Docker, le dossier en service (les modèles d''IA locale seulement si vous cochez leur ligne).' 16 12 770 44
    $liste = New-Object System.Windows.Forms.CheckedListBox
    $liste.Location = New-Object System.Drawing.Point(16, 60)
    $liste.Size = New-Object System.Drawing.Size(770, 250)
    $liste.CheckOnClick = $true
    $liste.HorizontalScrollbar = $true
    foreach ($c in $cands) { [void]$liste.Items.Add("$($c.Libelle) ($(Format-TailleJed $c.Taille))", [bool]$c.Coche) }
    $total = New-EtiquetteJed '' 16 318 770 24
    $detail = New-Object System.Windows.Forms.TextBox
    $detail.Location = New-Object System.Drawing.Point(16, 348)
    $detail.Size = New-Object System.Drawing.Size(770, 150)
    $detail.Multiline = $true
    $detail.ReadOnly = $true
    $detail.ScrollBars = 'Vertical'
    $lignesAvis = @()
    foreach ($c in $cands) { if ($c.Avertissement) { $lignesAvis += "• $($c.Libelle) : $($c.Avertissement)" } }
    foreach ($a in $trouve.Avis) { $lignesAvis += "• Pas proposé : $a" }
    if (-not $lignesAvis.Count) { $lignesAvis = @('Rien à signaler.') }
    $detail.Text = $lignesAvis -join "`r`n`r`n"
    $majTotal = {
        param($index, $coche)
        $somme = [int64]0
        for ($n = 0; $n -lt $cands.Count; $n++) {
            $estCoche = $liste.GetItemChecked($n)
            if ($n -eq $index) { $estCoche = $coche }
            if ($estCoche -and $cands[$n].Taille -gt 0) { $somme += $cands[$n].Taille }
        }
        $total.Text = "Place gagnée avec les lignes cochées : $(Format-TailleJed $somme)"
    }
    & $majTotal -1 $false
    # ItemCheck arrive avant le changement : la nouvelle valeur est dans NewValue.
    $liste.Add_ItemCheck({ param($s, $e) & $majTotal $e.Index ($e.NewValue -eq 'Checked') })
    $bFaire = New-BoutonJed 'Faire le ménage des lignes cochées' 16 512 330 40
    $bAnnuler = New-BoutonJed 'Annuler' 616 512 170 40
    $bAnnuler.Add_Click({ $f.Close() })
    $bFaire.Add_Click({
        $n = 0
        for ($k = 0; $k -lt $cands.Count; $k++) { $cands[$k].Coche = $liste.GetItemChecked($k); if ($cands[$k].Coche) { $n++ } }
        if (-not $n) { Show-InfoJed 'Aucune ligne cochée : rien n''est fait.' 'Faire du ménage'; return }
        $question = "Enlever les $n ligne(s) cochée(s) ? Les dossiers vont à la Corbeille."
        # 2.0.5 (lot 3, D6) : les modèles d'IA locale, eux, sont effacés pour de bon.
        if (@($cands | Where-Object { $_.Coche -and $_.Type -eq 'modeles' }).Count) {
            $question += "`n`nAttention : les modèles d'IA locale cochés sont effacés pour de bon (ils se téléchargent de nouveau si besoin)."
        }
        if (-not (Confirm-ChoixJed $question 'Faire du ménage')) { return }
        $f.Tag = 'faire'
        $f.Close()
    })
    $f.Controls.AddRange(@($intro, $liste, $total, $detail, $bFaire, $bAnnuler))
    [void]$f.ShowDialog()
    if ($f.Tag -ne 'faire') { return }
    $candidatsMenage = $cands
    $journalMenage = Get-DossierJournalMenageJed $installationsMenage
    [void](Start-OperationJed 'Faire du ménage' {
        param($surLigne, $surAttente, $surEtape)
        & $surEtape 'Ménage en cours (dossiers à la Corbeille, images, cache)…'
        $faitMenage = Invoke-MenageJed $candidatsMenage $journalMenage -SurLigne $surLigne -SurAttente $surAttente
        if ($faitMenage.Ok) { return New-ResultatJed 'ok' 'Ménage terminé' "Place gagnée : environ $(Format-TailleJed $faitMenage.Gagne). Journal : $($faitMenage.Journal)" }
        return New-ResultatJed 'attention' 'Ménage terminé, avec des lignes non faites' "Voir le détail ci-dessus. Journal : $($faitMenage.Journal)"
    })
    Update-ListeJed
}

function Start-PlaceOccupeeJed {
    <# 2.0.5 (lot 1) : « Place occupée », pour toutes les installations de la liste. Lecture seule ; le calcul et le
       texte sont dans le module (Get-PlaceOccupeeJed, Format-PlaceOccupeeJed), les mêmes que dans le menu Linux. #>
    $installationsPlace = @($script:Installations)
    [void](Start-OperationJed 'Place occupée' {
        param($surLigne, $surAttente, $surEtape)
        & $surEtape 'Calcul de la place occupée (Docker peut mettre un moment à répondre)…'
        $place = Get-PlaceOccupeeJed $installationsPlace -SurAttente $surAttente
        foreach ($ligneOccupee in (Format-PlaceOccupeeJed $place)) { & $surLigne $ligneOccupee }
        if ($place.Ok) { return New-ResultatJed 'ok' 'Place occupée' 'Rien n''a été modifié. Le détail est dans la zone ci-dessus.' }
        return New-ResultatJed 'attention' 'Place occupée : tailles incomplètes' $place.Message
    })
}

function Start-CompteRenduJed {
    $i = $null
    if ($script:ListeVue.SelectedItems.Count -gt 0) { $i = $script:ListeVue.SelectedItems[0].Tag }
    $bureau = [Environment]::GetFolderPath('Desktop')
    [void](Start-OperationJed 'Ça ne marche pas : compte rendu' {
        param($surLigne, $surAttente, $surEtape)
        & $surEtape 'Préparation du compte rendu…'
        $zip = New-CompteRenduJed -Installation $i -Destination $bureau -VersionAssistant $script:Version -SurAttente $surAttente
        & $surLigne "Compte rendu : $zip"
        return New-ResultatJed 'ok' 'Compte rendu prêt' ("Fichier enregistré sur le Bureau : $zip`n" +
            'Il ne contient ni mot de passe, ni clé, ni adresse électronique. Envoyez-le à la personne qui vous aide.') $null $zip
    })
}

# --- Réseau local (2.0.4, lot 2b) -------------------------------------------------------------------------
# Montrer J-ed aux autres ordinateurs du réseau (HTTPS, port 8443), ou revenir au mode local. Toute la logique est
# dans le module (Start-ModeReseauJed, Stop-ModeReseauJed) ; ici, seulement les fenêtres.

function Get-TexteBoutonReseauJed {
    # Libellé du 7e bouton des Opérations de maintenance, selon l'installation choisie dans la liste.
    if ($script:ListeVue -and $script:ListeVue.SelectedItems.Count -gt 0) {
        $i = $script:ListeVue.SelectedItems[0].Tag
        if ($i.Valide -and (Get-EtatReseauJed $i).Ouvert) { return 'Revenir au mode local' }
    }
    return 'Montrer J-ed sur le réseau local'
}

function Update-BandeauReseauJed {
    # Rappel à l'accueil (les réglages sont dans les Opérations de maintenance, réservées à l'administrateur).
    if (-not $script:BandeauReseau) { return }
    $ouvertes = @($script:Installations | Where-Object { $_ -and $_.Valide -and -not $_.Ancien -and (Get-EtatReseauJed $_).Ouvert })
    if ($ouvertes.Count -eq 0) { $script:BandeauReseau.Visible = $false; return }
    $i = $ouvertes[0]
    $etat = Get-EtatReseauJed $i
    $texte = "Réseau local : « $($i.Nom) » est ouverte aux autres ordinateurs ($(@($etat.Adresses)[0]))."
    $ancienne = Get-AdresseIpChangeeJed $i
    if ($ancienne) { $texte += " L'adresse $ancienne a changé : Opérations de maintenance, « Revenir au mode local », « Mettre à jour les adresses »." }
    else { $texte += ' Pour revenir au mode local : Opérations de maintenance.' }
    $script:BandeauReseau.Text = $texte
    $script:BandeauReseau.Visible = $true
}

function Show-ReseauLocalJed {
    $i = Get-ChoixJed
    if (-not $i) { return }
    $etat = Get-EtatReseauJed $i
    if ($etat.Ouvert) {
        $choix = Show-RetourLocalJed $i $etat
        if ($choix -eq 'local') { Start-RetourLocalJed $i }
        elseif ($choix -eq 'adresses') { Show-OuvertureReseauJed $i -MiseAJour }
    } else {
        Show-OuvertureReseauJed $i
    }
    Update-ListeJed
}

function Show-OuvertureReseauJed($Installation, [switch]$MiseAJour) {
    $o = Get-AdressesOrdinateurJed
    $ips = @($o.Ips)
    if (-not $o.Nom -and $ips.Count -eq 0) {
        Show-ErreurJed 'Aucune adresse de réseau local trouvée pour cet ordinateur : est-il relié à la box (Wi-Fi ou câble) ?'
        return
    }
    $autres = @(Find-ReseauOuvertJed $script:Installations $Installation)
    $titre = 'Montrer J-ed sur le réseau local'
    if ($MiseAJour) { $titre = 'Mettre à jour les adresses' }
    $f = New-FenetreJed "$titre : « $($Installation.Nom) »" 660 600
    $intro = New-EtiquetteJed ("Les autres ordinateurs de votre réseau (maison, bureau) pourront ouvrir « $($Installation.Nom) » " +
        "dans leur navigateur, en HTTPS, par le port 8443. Rien n'est ouvert vers Internet : seules les adresses du réseau " +
        "local sont acceptées. Chaque personne se connecte avec son propre compte J-ed.") 16 14 610 88
    $lIp = New-EtiquetteJed 'Adresse IP de cet ordinateur à donner aux autres :' 16 108 610 24
    $liste = New-Object System.Windows.Forms.ComboBox
    $liste.DropDownStyle = 'DropDownList'
    $liste.Font = $script:Police
    $liste.Location = New-Object System.Drawing.Point(16, 136)
    $liste.Size = New-Object System.Drawing.Size(610, 28)
    foreach ($ip in $ips) { [void]$liste.Items.Add("$($ip.Adresse)   (carte « $($ip.Carte) »)") }
    if ($ips.Count -eq 0) { [void]$liste.Items.Add('(aucune : J-ed sera joint par le nom de l''ordinateur)') }
    $liste.SelectedIndex = 0
    $liste.Enabled = ($ips.Count -gt 1)
    $texteNom = 'Nom de l''ordinateur : inutilisable dans une adresse, seule l''adresse IP servira.'
    if ($o.Nom) { $texteNom = "Par le nom de l'ordinateur : https://$($o.Nom).local:8443 et https://$($o.Nom):8443 (toujours valables, même si l'adresse IP change)." }
    $lNom = New-EtiquetteJed $texteNom 16 172 610 46
    $avis = New-EtiquetteJed '' 16 226 610 260
    $avis.Padding = New-Object System.Windows.Forms.Padding(6)
    $avis.ForeColor = $script:Couleurs['attention']
    $avis.BackColor = $script:Fonds['attention']
    $majAvis = {
        $textes = @()
        if ($autres.Count -gt 0) {
            $textes += "« $($autres[0].Nom) » est déjà montrée sur le réseau. Un seul port réseau : une seule installation à la fois. " +
                "« $($autres[0].Nom) » reviendra d'abord au mode local."
        }
        $pf = Get-PareFeuReseauJed 8443
        if ($pf.Gere -and -not $pf.Presente) {
            $textes += "Le pare-feu de Windows sera réglé : règle « $($pf.Nom) », réseaux privés seulement. Windows demandera votre accord."
        }
        $cartes = @()
        if ($ips.Count -gt 0) { $cartes = @("$($ips[$liste.SelectedIndex].Carte)") }
        $textes += @(Get-AvisReseauJed -Cartes $cartes -PareFeu ([pscustomobject]@{ Gere = $false; Presente = $false; Nom = '' }))
        $avis.Text = ($textes -join "`n`n")
        $avis.Visible = ($textes.Count -gt 0)
    }
    $liste.Add_SelectedIndexChanged({ & $majAvis })
    & $majAvis
    $texteOk = 'Montrer sur le réseau'
    if ($MiseAJour) { $texteOk = 'Mettre à jour' }
    $bOk = New-BoutonJed $texteOk 256 500 210 38
    $bOk.DialogResult = 'OK'
    $bNon = New-BoutonJed 'Annuler' 476 500 150 38
    $bNon.DialogResult = 'Cancel'
    $f.AcceptButton = $bOk
    $f.CancelButton = $bNon
    $f.Controls.AddRange(@($intro, $lIp, $liste, $lNom, $avis, $bOk, $bNon))
    if ($f.ShowDialog() -ne 'OK') { return }
    $ip = $null
    if ($ips.Count -gt 0) { $ip = $ips[$liste.SelectedIndex] }
    $nom = $o.Nom
    # Pas « $etat » : Start-OperationJed a sa propre variable de ce nom, que le bloc ci-dessous verrait à la place.
    $suiviReseau = @{ Resultat = $null }
    [void](Start-OperationJed "$titre : « $($Installation.Nom) »" {
        param($surLigne, $surAttente, $surEtape)
        $x = Start-ModeReseauJed -Installation $Installation -Nom $nom -Ip $ip -Fermer $autres -SurAttente $surAttente -SurLigne $surLigne -SurEtape $surEtape
        $suiviReseau.Resultat = $x
        & $surLigne ''
        foreach ($l in ($x.Message -split "`n")) { & $surLigne $l }
        if (-not $x.Ok) { return New-ResultatJed 'erreur' 'J-ed n''est pas ouvert au réseau local' $x.Message $x.Journal $null }
        $texte = 'Les adresses à taper sur l''autre ordinateur et le certificat sont dans la fenêtre suivante.'
        if ($x.Niveau -eq 'attention') { $texte += ' Un point reste à régler : voir la fenêtre suivante.' }
        # 2.0.4-rc3 (R2) : bouton « Ouvrir le journal » = sortie complète de Docker.
        return New-ResultatJed $x.Niveau 'J-ed est ouvert au réseau local' $texte $x.Journal $x.LisezMoi
    })
    if ($suiviReseau.Resultat -and $suiviReseau.Resultat.Ok) { Show-ResultatReseauJed $Installation $suiviReseau.Resultat }
}

function Show-ResultatReseauJed($Installation, $Resultat) {
    $f = New-FenetreJed "Réseau local : « $($Installation.Nom) »" 700 600
    $titre = New-EtiquetteJed "« $($Installation.Nom) » est ouverte aux autres ordinateurs du réseau." 16 14 650 26
    $titre.Font = $script:PoliceGras
    $l1 = New-EtiquetteJed 'Sur l''autre ordinateur, ouvrez l''une de ces adresses (si la première ne répond pas, essayez la suivante) :' 16 46 650 44
    $adresses = New-Object System.Windows.Forms.TextBox
    $adresses.Multiline = $true
    $adresses.ReadOnly = $true
    $adresses.Font = New-Object System.Drawing.Font('Consolas', 11)
    $adresses.Location = New-Object System.Drawing.Point(16, 94)
    $adresses.Size = New-Object System.Drawing.Size(650, 84)
    $adresses.Text = (@($Resultat.Adresses) -join "`r`n")
    $texteCert = ("Avant la première fois, importez le certificat sur chaque autre ordinateur : il est sur le Bureau, avec son " +
        "mode d'emploi (LISEZ-MOI). Copiez-les sur une clé USB, par exemple. Chaque personne se connecte avec son propre compte J-ed " +
        "et voit ses connexions dans « Mes sessions ouvertes ».")
    if (-not $Resultat.Certificat) { $texteCert = "Le certificat n'a pas pu être copié sur le Bureau : relancez « Montrer J-ed sur le réseau local »." }
    $l2 = New-EtiquetteJed $texteCert 16 188 650 68
    $avis = New-EtiquetteJed (@($Resultat.Avis) -join "`n`n") 16 262 650 230
    $avis.Padding = New-Object System.Windows.Forms.Padding(6)
    $avis.ForeColor = $script:Couleurs['attention']
    $avis.BackColor = $script:Fonds['attention']
    $avis.Visible = (@($Resultat.Avis).Count -gt 0)
    $bCopier = New-BoutonJed 'Copier l''adresse' 16 506 150 38
    $bBureau = New-BoutonJed 'Ouvrir le Bureau' 176 506 150 38
    $bLisez = New-BoutonJed 'Mode d''emploi' 336 506 150 38
    $bFermer = New-BoutonJed 'Fermer' 516 506 150 38
    $bCopier.Add_Click({
        $a = @($Resultat.Adresses)
        if ($a.Count -eq 0) { return }
        [System.Windows.Forms.Clipboard]::SetText("$($a[0])")
        Show-InfoJed "Adresse copiée : $($a[0])"
    })
    $bBureau.Add_Click({ if ($Resultat.Certificat) { Open-DossierJed $Resultat.Certificat } else { Open-DossierJed (Get-DossierBureauJed) } })
    $bLisez.Enabled = [bool]$Resultat.LisezMoi
    $bLisez.Add_Click({ try { Start-Process -FilePath $Resultat.LisezMoi } catch { Open-DossierJed $Resultat.LisezMoi } })
    $bFermer.Add_Click({ $f.Close() })
    $f.Controls.AddRange(@($titre, $l1, $adresses, $l2, $avis, $bCopier, $bBureau, $bLisez, $bFermer))
    [void]$f.ShowDialog()
}

function Show-RetourLocalJed($Installation, $Etat) {
    <# Renvoie 'local' (revenir au mode local), 'adresses' (mettre à jour les adresses) ou '' (annuler). #>
    $f = New-FenetreJed "Revenir au mode local : « $($Installation.Nom) »" 660 460
    $texte = "« $($Installation.Nom) » est ouverte au réseau local :`n   " + (@($Etat.Adresses) -join "`n   ")
    $l1 = New-EtiquetteJed $texte 16 14 610 110
    $l2 = New-EtiquetteJed ("Revenir au mode local : les autres ordinateurs ne pourront plus ouvrir J-ed ; sur cet ordinateur, rien " +
        "ne change. Rien n'est effacé : le certificat reste valable si vous montrez J-ed de nouveau plus tard. La règle du " +
        "pare-feu de Windows est gardée (plus rien n'écoute sur ce port).") 16 128 610 92
    $l3 = New-EtiquetteJed ("Mettre à jour les adresses : après un changement d'adresse IP de cet ordinateur (box redémarrée, autre " +
        "réseau). J-ed reste ouvert au réseau.") 16 226 610 50
    $ancienne = Get-AdresseIpChangeeJed $Installation
    $l4 = New-EtiquetteJed "L'adresse $ancienne n'est plus celle de cet ordinateur : mettez à jour les adresses." 16 282 610 46
    $l4.Padding = New-Object System.Windows.Forms.Padding(6)
    $l4.ForeColor = $script:Couleurs['attention']
    $l4.BackColor = $script:Fonds['attention']
    $l4.Visible = [bool]$ancienne
    $bLocal = New-BoutonJed 'Revenir au mode local' 16 360 210 38
    $bLocal.DialogResult = 'Yes'
    $bAdresses = New-BoutonJed 'Mettre à jour les adresses' 236 360 230 38
    $bAdresses.DialogResult = 'Retry'
    $bNon = New-BoutonJed 'Annuler' 476 360 150 38
    $bNon.DialogResult = 'Cancel'
    $f.CancelButton = $bNon
    $f.Controls.AddRange(@($l1, $l2, $l3, $l4, $bLocal, $bAdresses, $bNon))
    switch ("$($f.ShowDialog())") {
        'Yes' { return 'local' }
        'Retry' { return 'adresses' }
    }
    return ''
}

function Start-RetourLocalJed($Installation) {
    [void](Start-OperationJed "Revenir au mode local : « $($Installation.Nom) »" {
        param($surLigne, $surAttente, $surEtape)
        & $surEtape 'Retour au mode local (une minute environ)…'
        # 2.0.5 (R28) : même résumé et même journal que l'ouverture.
        $c = Stop-ModeReseauJed $Installation -SurAttente $surAttente -SurLigne $surLigne
        if ($c.Ok) { return New-ResultatJed 'ok' 'Mode local' $c.Message $c.Journal $null }
        return Add-ExplicationJed (New-ResultatJed 'erreur' 'Retour au mode local incomplet' $c.Message $c.Journal $null) @($c.Message)
    })
}

# --- Exporter / importer l'installation (2.0.4, lot 3b) ----------------------------------------------------

function Show-ExportJed {
    $i = Get-ChoixJed
    if (-not $i) { return }
    if ($i.Etat -ne 'en marche') { Show-InfoJed "« $($i.Nom) » est arrêtée : démarrez-la d'abord."; return }
    $f = New-FenetreJed "Exporter « $($i.Nom) » pour un autre ordinateur" 680 560
    $intro = New-EtiquetteJed ("Un dossier de migration est créé : sauvegarde vérifiée, les deux clés secrètes, paquets en option, " +
        "mode d'emploi. Rien n'est modifié ni effacé dans « $($i.Nom) ».") 16 14 640 48
    $lDest = New-EtiquetteJed 'Dossier où le créer (clé USB, disque externe…) :' 16 68 640 24
    $tDest = New-ZoneTexteJed 16 94 520
    $tDest.Text = Get-DossierBureauJed
    $bChoisir = New-BoutonJed 'Choisir…' 546 92 110 30
    $bChoisir.Add_Click({
        $d = New-Object System.Windows.Forms.FolderBrowserDialog
        $d.Description = 'Dossier où créer le dossier de migration'
        if ($d.ShowDialog() -eq 'OK') { $tDest.Text = $d.SelectedPath }
    })
    $cArgos = New-Object System.Windows.Forms.CheckBox
    $cArgos.Text = 'Paquets de traduction Argos (sinon, à retélécharger)'
    $cArgos.Location = New-Object System.Drawing.Point(16, 136); $cArgos.Size = New-Object System.Drawing.Size(640, 26)
    $cArgos.Enabled = Test-ProfilActifJed $i 'argos'
    $cArgos.Checked = $cArgos.Enabled
    $cOllama = New-Object System.Windows.Forms.CheckBox
    $cOllama.Text = 'Modèles d''IA locale (plusieurs Go ; sinon, à retélécharger)'
    $cOllama.Location = New-Object System.Drawing.Point(16, 164); $cOllama.Size = New-Object System.Drawing.Size(640, 26)
    $cOllama.Enabled = Test-ProfilActifJed $i 'ollama'
    $cPrevenir = New-Object System.Windows.Forms.CheckBox
    $cPrevenir.Text = 'Prévenir d''abord les comptes qui ont des clés d''API'
    $cPrevenir.Location = New-Object System.Drawing.Point(16, 192); $cPrevenir.Size = New-Object System.Drawing.Size(640, 26)
    $cPrevenir.Checked = $true
    $lMdp = New-EtiquetteJed 'Mot de passe (conseillé) : il protège les deux clés secrètes ; il sera demandé à l''import.' 16 230 640 24
    $t1 = New-ZoneTexteJed 16 256 300
    $t1.UseSystemPasswordChar = $true
    $lMdp2 = New-EtiquetteJed 'Le même, une seconde fois :' 16 292 640 24
    $t2 = New-ZoneTexteJed 16 318 300
    $t2.UseSystemPasswordChar = $true
    $avis = New-EtiquetteJed '' 16 356 640 80
    $avis.Padding = New-Object System.Windows.Forms.Padding(6)
    $avis.ForeColor = $script:Couleurs['attention']
    $avis.BackColor = $script:Fonds['attention']
    $majAvis = {
        if (-not $t1.Text) { $avis.Text = 'Sans mot de passe, les clés secrètes sont lisibles dans le dossier : gardez-le en lieu sûr et effacez-le une fois la migration vérifiée.' }
        elseif ($t1.Text -cne $t2.Text) { $avis.Text = 'Les deux saisies du mot de passe sont différentes.' }
        else { $avis.Text = 'Notez ce mot de passe : sans lui, l''import est impossible. Il n''est écrit nulle part.' }
    }
    $t1.Add_TextChanged({ & $majAvis })
    $t2.Add_TextChanged({ & $majAvis })
    & $majAvis
    $bOk = New-BoutonJed 'Exporter' 316 460 160
    $bOk.DialogResult = 'OK'
    $bNon = New-BoutonJed 'Annuler' 496 460 160
    $bNon.DialogResult = 'Cancel'
    $f.CancelButton = $bNon
    $f.Controls.AddRange(@($intro, $lDest, $tDest, $bChoisir, $cArgos, $cOllama, $cPrevenir, $lMdp, $t1, $lMdp2, $t2, $avis, $bOk, $bNon))
    if ($f.ShowDialog() -ne 'OK') { $t1.Text = ''; $t2.Text = ''; return }
    if ($t1.Text -cne $t2.Text) { $t1.Text = ''; $t2.Text = ''; Show-ErreurJed 'Les deux saisies du mot de passe sont différentes : rien n''a été fait.'; return }
    if (-not $t1.Text -and -not (Confirm-ChoixJed 'Exporter sans mot de passe ? Les clés secrètes seront lisibles dans le dossier : gardez-le en lieu sûr.' 'Sans mot de passe')) { return }
    $mdp = $t1.Text
    $t1.Text = ''; $t2.Text = ''
    $dest = $tDest.Text.Trim()
    $argos = $cArgos.Checked; $ollama = $cOllama.Checked; $prevenir = $cPrevenir.Checked
    $suiviExport = @{ Dossier = '' }
    [void](Start-OperationJed "Exporter « $($i.Nom) »" {
        param($surLigne, $surAttente, $surEtape)
        $x = Export-InstallationJed -Installation $i -Destination $dest -MotDePasse $mdp -AvecArgos:$argos -AvecOllama:$ollama `
            -Prevenir:$prevenir -SurAttente $surAttente -SurLigne $surLigne -SurEtape $surEtape
        $mdp = $null
        $suiviExport.Dossier = $x.Dossier
        foreach ($l in ($x.Message -split "`n")) { & $surLigne $l }
        # 2.0.4-rc3 (R10) : « Ouvrir le journal » = le journal de l'export.
        if (-not $x.Ok) { return Add-ExplicationJed (New-ResultatJed 'erreur' 'Export impossible' $x.Message $x.Journal $null) @($x.Message) }
        $niveau = 'ok'
        if (@($x.Avis).Count -gt 0) { $niveau = 'attention' }
        return New-ResultatJed $niveau 'Dossier de migration prêt' ("Copiez-le sur le nouvel ordinateur, puis « Importer une installation ». " +
            "Le détail est dans le journal.") $x.Journal (Join-CheminJed $x.Dossier 'LISEZ-MOI.html')
    })
    $mdp = $null
}

function Show-ImportJed {
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = 'Dossier de migration de J-ed (J-ed-migration-…)'
    if ($d.ShowDialog() -ne 'OK') { return }
    $script:Fenetre.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    $l = Read-DossierMigrationJed $d.SelectedPath
    $script:Fenetre.Cursor = [System.Windows.Forms.Cursors]::Default
    if (-not $l.Ok) { Show-ErreurJed $l.Probleme; return }
    $f = New-FenetreJed 'Importer une installation' 640 360
    $f.Controls.Add((New-EtiquetteJed "Dossier : $($d.SelectedPath)" 16 14 600 44))
    $f.Controls.Add((New-EtiquetteJed $l.Texte 16 62 600 66))
    $texte = 'Une nouvelle installation va être créée (rien d''existant n''est touché) ; ses clés secrètes, la sauvegarde et les paquets y seront repris, puis la migration sera vérifiée.'
    $f.Controls.Add((New-EtiquetteJed $texte 16 132 600 66))
    $t = $null
    if ($l.MotDePasse) {
        $f.Controls.Add((New-EtiquetteJed 'Mot de passe du dossier :' 16 206 600 24))
        $t = New-ZoneTexteJed 16 232 300
        $t.UseSystemPasswordChar = $true
        $f.Controls.Add($t)
    }
    $bOk = New-BoutonJed 'Continuer' 276 276 160
    $bOk.DialogResult = 'OK'
    $bNon = New-BoutonJed 'Annuler' 456 276 160
    $bNon.DialogResult = 'Cancel'
    $f.CancelButton = $bNon
    $f.Controls.AddRange(@($bOk, $bNon))
    if ($f.ShowDialog() -ne 'OK') { if ($t) { $t.Text = '' }; return }
    $mdp = ''
    if ($t) { $mdp = $t.Text; $t.Text = '' }
    $cles = Read-ClesMigrationJed $l $mdp
    $mdp = $null
    if (-not $cles.Ok) { Show-ErreurJed "$($cles.Message)`n`nRien n'a été fait."; return }
    $cible = Show-NouvelleInstallationJed -NomPropose $l.Installation -PourRestauration -VersionSauvegarde $l.Version
    if (-not $cible) { $cles = $null; return }
    $script = Get-ScriptInstallationJed $cible 'verifier-migration.ps1' $Racine
    [void](Start-OperationJed "Importer dans « $($cible.Nom) »" {
        param($surLigne, $surAttente, $surEtape)
        $x = Import-InstallationJed -Installation $cible -Lecture $l -Cles $cles -ScriptMigration $script -SurAttente $surAttente `
            -SurLigne $surLigne -SurEtape $surEtape
        foreach ($ligne in ($x.Message -split "`n")) { & $surLigne $ligne }
        # 2.0.4-rc3 (R10) : « Ouvrir le journal » = le journal de l'import.
        if (-not $x.Ok) { return Add-ExplicationJed (New-ResultatJed 'erreur' 'Import incomplet' $x.Message $x.Journal $null) @($x.Message) }
        return New-ResultatJed $x.Niveau 'Installation importée' 'Connectez-vous avec votre compte habituel. Le détail est dans le journal.' $x.Journal $null
    })
    $cles = $null
    Update-ListeJed
}

# --- Fenêtre principale ----------------------------------------------------------------------------------

function Show-AssistantJed {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = "Assistant J-ed $script:Version"
    if ($script:IconeJed) { $f.Icon = $script:IconeJed }   # 2.0.2-rc6 (N11)
    Set-TailleJed $f 1000 680
    $f.StartPosition = 'CenterScreen'
    $f.Font = $script:Police
    $f.FormBorderStyle = 'FixedSingle'
    $f.MaximizeBox = $false
    $script:Fenetre = $f

    $titre = New-EtiquetteJed 'Assistant J-ed' 20 14 600 32
    $titre.Font = $script:PoliceTitre
    $sous = New-EtiquetteJed 'Installer, mettre à jour, vérifier et sauvegarder J-ed, sans ouvrir PowerShell.' 20 48 900 24
    $bMaj = New-BoutonJed 'Mettre à jour une installation' 20 84 450 54
    $bMaj.Font = $script:PoliceGras
    $bNouvelle = New-BoutonJed 'Nouvelle installation' 510 84 450 54
    $bNouvelle.Font = $script:PoliceGras

    $groupe = New-Object System.Windows.Forms.GroupBox
    $groupe.Text = 'Vos installations'
    $groupe.Location = New-Object System.Drawing.Point(20, 152)
    $groupe.Size = New-Object System.Drawing.Size(940, 350)
    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = 'Details'
    $lv.FullRowSelect = $true
    $lv.MultiSelect = $false
    $lv.HideSelection = $false
    $lv.Location = New-Object System.Drawing.Point(12, 26)
    $lv.Size = New-Object System.Drawing.Size(914, 230)
    foreach ($c in @(@('Nom', 170), @('Version', 80), @('Port', 60), @('État', 130), @('Dernière sauvegarde', 150), @('Dossier', 300))) {
        [void]$lv.Columns.Add($c[0], $c[1])
    }
    $script:ListeVue = $lv
    $bDemarrer = New-BoutonJed 'Démarrer' 12 266 140
    $bArreter = New-BoutonJed 'Arrêter' 160 266 140
    $bOuvrir = New-BoutonJed 'Ouvrir J-ed' 308 266 140
    $bVerifier = New-BoutonJed 'Vérifier' 456 266 140
    $bRaccourcis = New-BoutonJed 'Créer les raccourcis' 604 266 170
    $bAjouter = New-BoutonJed 'Ajouter une installation…' 12 306 220
    $bActualiser = New-BoutonJed 'Actualiser' 240 306 140
    # 2.0.4 (lot 2b) : rappel quand une installation est montrée sur le réseau local.
    $script:BandeauReseau = New-EtiquetteJed '' 388 300 538 46
    $script:BandeauReseau.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
    $script:BandeauReseau.ForeColor = $script:Couleurs['attention']
    $script:BandeauReseau.BackColor = $script:Fonds['attention']
    $script:BandeauReseau.Visible = $false
    $groupe.Controls.AddRange(@($lv, $bDemarrer, $bArreter, $bOuvrir, $bVerifier, $bRaccourcis, $bAjouter, $bActualiser, $script:BandeauReseau))

    $script:EtiquettePrerequis = New-EtiquetteJed 'Prérequis : vérification…' 20 514 640 26
    $script:EtiquettePrerequis.Font = $script:PoliceGras
    $bPrerequis = New-BoutonJed 'Voir les prérequis' 680 510 280
    $bMaintenance = New-BoutonJed 'Opérations de maintenance' 20 560 230 40
    $bPanne = New-BoutonJed 'Ça ne marche pas' 260 560 210 40
    $bAide = New-BoutonJed 'Aide : avant de commencer' 480 560 260 40
    $bFermer = New-BoutonJed 'Fermer' 750 560 210 40
    $f.Controls.AddRange(@($titre, $sous, $bMaj, $bNouvelle, $groupe, $script:EtiquettePrerequis, $bPrerequis, $bMaintenance, $bPanne, $bAide, $bFermer))

    $bMaj.Add_Click({ Show-MiseAJourJed })
    $bNouvelle.Add_Click({ [void](Show-NouvelleInstallationJed) })
    $bDemarrer.Add_Click({ $i = Get-ChoixJed; if ($i) { [void](Start-ActionDockerJed $i 'Demarrer' 'Démarrer' 'J-ed démarre : il répond en général au bout d''une minute.') } })
    $bArreter.Add_Click({ $i = Get-ChoixJed; if ($i) { [void](Start-ActionDockerJed $i 'Arreter' 'Arrêter' 'J-ed est arrêté. Ses données sont intactes.') } })
    $bOuvrir.Add_Click({
        $i = Get-ChoixJed
        if (-not $i) { return }
        if ($i.Etat -ne 'en marche') { Show-InfoJed "« $($i.Nom) » est arrêtée : cliquez d'abord sur « Démarrer »."; return }
        Start-Process (Get-AdresseJed $i)
    })
    $bVerifier.Add_Click({ Start-VerificationJed })
    $bRaccourcis.Add_Click({
        $i = Get-ChoixJed
        if (-not $i) { return }
        $faits = New-RaccourcisJed $i $i.Dossier
        Show-InfoJed ("Raccourcis créés :`n" + ($faits -join "`n"))
    })
    $bAjouter.Add_Click({
        $d = New-Object System.Windows.Forms.FolderBrowserDialog
        $d.Description = 'Dossier de l''installation de J-ed (celui qui contient docker-compose.yml et .env)'
        if ($d.ShowDialog() -ne 'OK') { return }
        $i = Get-InstallationJed $d.SelectedPath
        if (-not $i.Valide) { Show-ErreurJed "Ce dossier n'est pas une installation de J-ed : $($i.Probleme)."; return }
        Add-InstallationListeJed -Fichier $script:Liste -Dossier $i.Dossier
        Update-ListeJed
    })
    $bActualiser.Add_Click({ Update-ListeJed })
    $bPrerequis.Add_Click({ Show-PrerequisJed })
    $bMaintenance.Add_Click({ Show-MaintenanceJed })
    $bPanne.Add_Click({ Start-CompteRenduJed })
    $bAide.Add_Click({ Open-AideJed '' })
    $bFermer.Add_Click({ $f.Close() })
    $f.Add_Shown({
        [System.Windows.Forms.Application]::DoEvents()
        # 2.0.5 (lot 3, D5) : juste après l'allumage, Docker peut mettre plusieurs minutes à répondre ; l'assistant
        # l'attend (au plus 5 minutes) au lieu de conclure à une panne.
        $attenteDocker = { [System.Windows.Forms.Application]::DoEvents() }
        $etapeDocker = { param($t) $script:EtiquettePrerequis.Text = $t; [System.Windows.Forms.Application]::DoEvents() }
        $null = Wait-DockerJed -Secondes 300 -SurAttente $attenteDocker -SurEtape $etapeDocker
        $bilan = Update-BilanJed
        Update-ListeJed
        if ($bilan.Erreurs -gt 0) { Show-PrerequisJed }
    })
    [void]$f.ShowDialog()
}

try {
    Show-AssistantJed
} catch {
    Show-ErreurJed ("L'assistant J-ed a rencontré une erreur :`n`n$($_.Exception.Message)`n`n" +
        'Vous pouvez toujours utiliser les scripts en ligne de commande (aide « Mettre à jour J-ed »).')
    exit 1
}
