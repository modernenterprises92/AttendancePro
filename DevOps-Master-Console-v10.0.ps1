# ==============================================================================
# SECTION 1: GLOBAL CONFIGURATION & NATIVE VISUAL STYLES (PS 5.1 & PS 7 SAFE)
# ==============================================================================
try {
    if ([Console]::Out) {
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        [Console]::InputEncoding  = [System.Text.Encoding]::UTF8
    }
} catch { }

try { $OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
$env:GIT_REDIRECT_STDERR = '2>&1'
$ProgressPreference = 'SilentlyContinue'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$scriptDir = if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
    $PSScriptRoot
} elseif (-not [string]::IsNullOrWhiteSpace($MyInvocation.MyCommand.Path)) {
    Split-Path -Parent $MyInvocation.MyCommand.Path
} else {
    (Get-Location).Path
}

$global:ConfigFilePath   = Join-Path $scriptDir "config.json"
$global:HistoryFilePath  = Join-Path $scriptDir "history.json"
$global:ProfilesFilePath = Join-Path $scriptDir "profiles.json"
$global:IsInitializing   = $true
$global:Profiles         = @()
$global:ActiveProfileId  = $null
$global:ProfileSaveTimer = $null
$global:PreferredBranch  = "main"
$global:LastGhAccount    = "Unknown"
$global:DefaultProjectRef = "digjmgbhlqfnenkplgoo"

function Ensure-GitSafeDirectory {
    param([string]$RepoPath)
    if ([string]::IsNullOrWhiteSpace($RepoPath) -or -not (Test-Path (Join-Path $RepoPath ".git"))) { return }
    if (-not (Get-Command "git" -ErrorAction SilentlyContinue)) { return }
    $normalized = $RepoPath.Replace('\', '/').TrimEnd('/')
    $existing = @(& git config --global --get-all safe.directory 2>$null)
    if ($existing -notcontains $normalized -and $existing -notcontains '*') {
        & git config --global --add safe.directory $normalized 2>$null | Out-Null
    }
}

# ==============================================================================
# SECTION 2: MAIN FORM SETUP (Fluent Slate Edition)
# ==============================================================================
$form = New-Object System.Windows.Forms.Form
$form.Text = "Modern DevOps Master Console v10.0   Multi-Account & Multi-Project"
$screenWorkHeight = 980
try { $screenWorkHeight = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea.Height - 40 } catch { }
$initialHeight = [Math]::Max(620,[Math]::Min(1020,$screenWorkHeight))
$form.Size = New-Object System.Drawing.Size(670, $initialHeight)
$form.MinimumSize = New-Object System.Drawing.Size(670, 620)
$form.StartPosition = "CenterScreen"
$form.FormBorderStyle = "Sizable"
$form.MaximizeBox = $true
$form.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
$form.AutoScroll = $true
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi

$fontMain    = New-Object System.Drawing.Font("Segoe UI", 9)
$fontBold    = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$fontSmall   = New-Object System.Drawing.Font("Segoe UI", 8)
$fontEmoji   = New-Object System.Drawing.Font("Segoe UI Emoji", 9)
$fontConsole = New-Object System.Drawing.Font("Consolas", 9)

# ==============================================================================
# SECTION 3: HEADER PANEL, LIVE REPO & GITHUB AUTH BADGES
# ==============================================================================
$headerPanel = New-Object System.Windows.Forms.Panel
$headerPanel.Location = New-Object System.Drawing.Point(0, 0)
$headerPanel.Size = New-Object System.Drawing.Size(670, 68)
$headerPanel.BackColor = [System.Drawing.Color]::FromArgb(15, 23, 42)
$form.Controls.Add($headerPanel)

$headerTitle = New-Object System.Windows.Forms.Label
$headerTitle.Location = New-Object System.Drawing.Point(15, 10)
$headerTitle.Size = New-Object System.Drawing.Size(345, 26)
$headerTitle.Text = "🚀 DevOps Master Controller"
$headerTitle.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 12, [System.Drawing.FontStyle]::Bold)
$headerTitle.ForeColor = [System.Drawing.Color]::White
$headerPanel.Controls.Add($headerTitle)

$headerSub = New-Object System.Windows.Forms.Label
$headerSub.Location = New-Object System.Drawing.Point(15, 38)
$headerSub.Size = New-Object System.Drawing.Size(355, 18)
$headerSub.Text = "Multi-Profile | Repository-Local Identity | Safe GitHub Operations"
$headerSub.Font = $fontSmall
$headerSub.ForeColor = [System.Drawing.Color]::FromArgb(148, 163, 184)
$headerPanel.Controls.Add($headerSub)

$lblGitStatus = New-Object System.Windows.Forms.Label
$lblGitStatus.Location = New-Object System.Drawing.Point(375, 18)
$lblGitStatus.Size = New-Object System.Drawing.Size(130, 30)
$lblGitStatus.Text = "⚪ Checking..."
$lblGitStatus.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 8, [System.Drawing.FontStyle]::Bold)
$lblGitStatus.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
$lblGitStatus.ForeColor = [System.Drawing.Color]::FromArgb(148, 163, 184)
$lblGitStatus.BackColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$headerPanel.Controls.Add($lblGitStatus)

$lblGhAuthStatus = New-Object System.Windows.Forms.Label
$lblGhAuthStatus.Location = New-Object System.Drawing.Point(512, 18)
$lblGhAuthStatus.Size = New-Object System.Drawing.Size(132, 30)
$lblGhAuthStatus.Text = "⚪ GH Checking..."
$lblGhAuthStatus.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 8, [System.Drawing.FontStyle]::Bold)
$lblGhAuthStatus.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
$lblGhAuthStatus.ForeColor = [System.Drawing.Color]::FromArgb(148, 163, 184)
$lblGhAuthStatus.BackColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$headerPanel.Controls.Add($lblGhAuthStatus)

# ==============================================================================
# SECTION 4: DEPENDENCY BAR & PROJECT DASHBOARD CARD
# ==============================================================================
$depPanel = New-Object System.Windows.Forms.Panel
$depPanel.Location = New-Object System.Drawing.Point(15, 74)
$depPanel.Size = New-Object System.Drawing.Size(625, 28)
$depPanel.BackColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$form.Controls.Add($depPanel)

$lblDependencies = New-Object System.Windows.Forms.Label
$lblDependencies.Location = New-Object System.Drawing.Point(10, 4)
$lblDependencies.Size = New-Object System.Drawing.Size(605, 20)
$lblDependencies.Text = "Checking environment dependencies..."
$lblDependencies.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 8.2, [System.Drawing.FontStyle]::Bold)
$lblDependencies.ForeColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
$depPanel.Controls.Add($lblDependencies)

$dashCard = New-Object System.Windows.Forms.Panel
$dashCard.Location = New-Object System.Drawing.Point(15, 108)
$dashCard.Size = New-Object System.Drawing.Size(625, 58)
$dashCard.BackColor = [System.Drawing.Color]::White
$dashCard.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($dashCard)

$lblDashBranch = New-Object System.Windows.Forms.Label
$lblDashBranch.Location = New-Object System.Drawing.Point(10, 7)
$lblDashBranch.Size = New-Object System.Drawing.Size(295, 20)
$lblDashBranch.Text = "Current Branch : -"
$lblDashBranch.Font = $fontBold
$lblDashBranch.ForeColor = [System.Drawing.Color]::FromArgb(15, 23, 42)
$dashCard.Controls.Add($lblDashBranch)

$lblDashPending = New-Object System.Windows.Forms.Label
$lblDashPending.Location = New-Object System.Drawing.Point(315, 7)
$lblDashPending.Size = New-Object System.Drawing.Size(295, 20)
$lblDashPending.Text = "Pending Files : 0"
$lblDashPending.Font = $fontBold
$lblDashPending.ForeColor = [System.Drawing.Color]::FromArgb(30, 64, 175)
$dashCard.Controls.Add($lblDashPending)

$lblDashCommit = New-Object System.Windows.Forms.Label
$lblDashCommit.Location = New-Object System.Drawing.Point(10, 31)
$lblDashCommit.Size = New-Object System.Drawing.Size(295, 20)
$lblDashCommit.Text = "Last Commit : -"
$lblDashCommit.Font = $fontSmall
$lblDashCommit.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
$dashCard.Controls.Add($lblDashCommit)

$lblDashType = New-Object System.Windows.Forms.Label
$lblDashType.Location = New-Object System.Drawing.Point(315, 31)
$lblDashType.Size = New-Object System.Drawing.Size(295, 20)
$lblDashType.Text = "Project Type : Unknown"
$lblDashType.Font = $fontBold
$lblDashType.ForeColor = [System.Drawing.Color]::FromArgb(21, 128, 61)
$dashCard.Controls.Add($lblDashType)
$global:DashboardToolTip = New-Object System.Windows.Forms.ToolTip
$global:DashboardToolTip.SetToolTip($dashCard, "Active profile, GitHub account, project path, preferred branch, repository URL and authentication are shown in the profile controls and status badges.")

# ==============================================================================
# SECTION 5: CARD 1 - ACCOUNT & REPO CONFIG + QUICK PRESETS
# ==============================================================================
$card1 = New-Object System.Windows.Forms.Panel
$card1.Location = New-Object System.Drawing.Point(15, 173)
$card1.Size = New-Object System.Drawing.Size(625, 192)
$card1.BackColor = [System.Drawing.Color]::White
$card1.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($card1)

$lblPreset = New-Object System.Windows.Forms.Label
$lblPreset.Location = New-Object System.Drawing.Point(12, 9)
$lblPreset.Size = New-Object System.Drawing.Size(90, 20)
$lblPreset.Text = "Saved Profile:"
$lblPreset.Font = $fontBold
$lblPreset.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$card1.Controls.Add($lblPreset)

$cmbPreset = New-Object System.Windows.Forms.ComboBox
$cmbPreset.Location = New-Object System.Drawing.Point(105, 6)
$cmbPreset.Size = New-Object System.Drawing.Size(300, 24)
$cmbPreset.DropDownStyle = "DropDownList"
$cmbPreset.Font = $fontSmall
$cmbPreset.SelectedIndex = -1
$card1.Controls.Add($cmbPreset)
$global:ProfileSelectionToolTip = New-Object System.Windows.Forms.ToolTip
$global:ProfileSelectionToolTip.SetToolTip($cmbPreset, 'Select a profile to activate its project root and Git settings. SQL Master reads that profile Supabase Ref and encrypted Database URL.')

$btnLoadPreset = New-Object System.Windows.Forms.Button
$btnLoadPreset.Location = New-Object System.Drawing.Point(518, 5)
$btnLoadPreset.Size = New-Object System.Drawing.Size(92, 25)
$btnLoadPreset.Text = "⚡ Load Profile"
$btnLoadPreset.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 8, [System.Drawing.FontStyle]::Bold)
$btnLoadPreset.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
$btnLoadPreset.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$btnLoadPreset.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnLoadPreset.FlatAppearance.BorderSize = 1
$btnLoadPreset.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
$card1.Controls.Add($btnLoadPreset)
$global:ProfileSelectionToolTip.SetToolTip($btnLoadPreset, 'Apply the selected profile. Pending repository changes may require confirmation.')

$btnManageProfiles = New-Object System.Windows.Forms.Button
$btnManageProfiles.Location = New-Object System.Drawing.Point(412, 5)
$btnManageProfiles.Size = New-Object System.Drawing.Size(100, 25)
$btnManageProfiles.Text = "Profiles..."
$btnManageProfiles.Font = $fontBold
$btnManageProfiles.BackColor = [System.Drawing.Color]::FromArgb(219, 234, 254)
$btnManageProfiles.ForeColor = [System.Drawing.Color]::FromArgb(30, 64, 175)
$btnManageProfiles.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnManageProfiles.FlatAppearance.BorderSize = 1
$btnManageProfiles.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(147, 197, 253)
$card1.Controls.Add($btnManageProfiles)
$global:ProfileSelectionToolTip.SetToolTip($btnManageProfiles, 'Edit saved profiles, including the Supabase Project Ref.')

$lblPath = New-Object System.Windows.Forms.Label
$lblPath.Location = New-Object System.Drawing.Point(12, 34)
$lblPath.Size = New-Object System.Drawing.Size(300, 18)
$lblPath.Text = "1. Local Project Directory Path:"
$lblPath.Font = $fontBold
$lblPath.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$card1.Controls.Add($lblPath)

$txtPath = New-Object System.Windows.Forms.TextBox
$txtPath.Location = New-Object System.Drawing.Point(12, 53)
$txtPath.Size = New-Object System.Drawing.Size(500, 25)
$txtPath.Font = $fontMain
$txtPath.Text = "F:\destop\Attendance Pro Enterprise"
$card1.Controls.Add($txtPath)

$btnBrowse = New-Object System.Windows.Forms.Button
$btnBrowse.Location = New-Object System.Drawing.Point(518, 51)
$btnBrowse.Size = New-Object System.Drawing.Size(92, 28)
$btnBrowse.Text = "📁 Browse"
$btnBrowse.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 8.5, [System.Drawing.FontStyle]::Bold)
$btnBrowse.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
$btnBrowse.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$btnBrowse.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnBrowse.FlatAppearance.BorderSize = 1
$btnBrowse.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
$btnBrowse.Add_Click({
    $folderBrowser = New-Object System.Windows.Forms.FolderBrowserDialog
    $folderBrowser.Description = "Select Your Project Root Folder"
    if (Test-Path $txtPath.Text.Trim()) { $folderBrowser.SelectedPath = $txtPath.Text.Trim() }
    if ($folderBrowser.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $txtPath.Text = $folderBrowser.SelectedPath
        Save-AppConfig
        Update-ProjectDashboard
    }
})
$card1.Controls.Add($btnBrowse)

$lblGitName = New-Object System.Windows.Forms.Label
$lblGitName.Location = New-Object System.Drawing.Point(12, 83)
$lblGitName.Size = New-Object System.Drawing.Size(285, 18)
$lblGitName.Text = "2. Git Commit Username:"
$lblGitName.Font = $fontBold
$lblGitName.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$card1.Controls.Add($lblGitName)

$txtGitName = New-Object System.Windows.Forms.TextBox
$txtGitName.Location = New-Object System.Drawing.Point(12, 102)
$txtGitName.Size = New-Object System.Drawing.Size(285, 25)
$txtGitName.Font = $fontMain
$txtGitName.Text = "modernenterprises92"
$card1.Controls.Add($txtGitName)

$lblGitEmail = New-Object System.Windows.Forms.Label
$lblGitEmail.Location = New-Object System.Drawing.Point(312, 83)
$lblGitEmail.Size = New-Object System.Drawing.Size(298, 18)
$lblGitEmail.Text = "3. Git Commit Email:"
$lblGitEmail.Font = $fontBold
$lblGitEmail.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$card1.Controls.Add($lblGitEmail)

$txtGitEmail = New-Object System.Windows.Forms.TextBox
$txtGitEmail.Location = New-Object System.Drawing.Point(312, 102)
$txtGitEmail.Size = New-Object System.Drawing.Size(298, 25)
$txtGitEmail.Font = $fontMain
$txtGitEmail.Text = "modernenterprises92@gmail.com"
$card1.Controls.Add($txtGitEmail)

$lblGitUrl = New-Object System.Windows.Forms.Label
$lblGitUrl.Location = New-Object System.Drawing.Point(12, 132)
$lblGitUrl.Size = New-Object System.Drawing.Size(500, 18)
$lblGitUrl.Text = "4. Remote GitHub Repository URL:"
$lblGitUrl.Font = $fontBold
$lblGitUrl.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$card1.Controls.Add($lblGitUrl)

$txtGitUrl = New-Object System.Windows.Forms.TextBox
$txtGitUrl.Location = New-Object System.Drawing.Point(12, 152)
$txtGitUrl.Size = New-Object System.Drawing.Size(500, 25)
$txtGitUrl.Font = $fontMain
$txtGitUrl.Text = "https://github.com/modernenterprises92/AttendancePro.git"
$card1.Controls.Add($txtGitUrl)

$btnApplyAccount = New-Object System.Windows.Forms.Button
$btnApplyAccount.Location = New-Object System.Drawing.Point(518, 150)
$btnApplyAccount.Size = New-Object System.Drawing.Size(92, 28)
$btnApplyAccount.Text = "Apply Local Git"
$btnApplyAccount.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 8.5, [System.Drawing.FontStyle]::Bold)
$btnApplyAccount.BackColor = [System.Drawing.Color]::FromArgb(219, 234, 254)
$btnApplyAccount.ForeColor = [System.Drawing.Color]::FromArgb(30, 64, 175)
$btnApplyAccount.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnApplyAccount.FlatAppearance.BorderSize = 1
$btnApplyAccount.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(147, 197, 253)
$btnApplyAccount.Add_Click({
    $uName  = $txtGitName.Text.Trim()
    $uEmail = $txtGitEmail.Text.Trim()
    $uUrl   = $txtGitUrl.Text.Trim()
    $uPath  = $txtPath.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($uPath) -or -not (Test-Path $uPath)) {
        [System.Windows.Forms.MessageBox]::Show("Select an existing project folder first.", "Project Path", "OK", "Warning") | Out-Null
        return
    }
    if (-not (Test-Path (Join-Path $uPath ".git"))) {
        [System.Windows.Forms.MessageBox]::Show("The selected folder is not a Git repository. Use Connect Local Folder or Clone first.", "Git Repository Required", "OK", "Warning") | Out-Null
        return
    }
    Ensure-GitSafeDirectory -RepoPath $uPath
    if ([string]::IsNullOrWhiteSpace($uName) -or [string]::IsNullOrWhiteSpace($uEmail)) {
        [System.Windows.Forms.MessageBox]::Show("Git commit username and email are required.", "Git Identity", "OK", "Warning") | Out-Null
        return
    }
    if (-not (Get-GitHubRepoSlug -url $uUrl)) {
        [System.Windows.Forms.MessageBox]::Show("Enter a valid GitHub repository URL.", "Repository URL", "OK", "Warning") | Out-Null
        return
    }
    $oldOriginRaw = (& git -C $uPath remote get-url origin 2>&1 | Out-String).Trim()
    $oldOrigin = if ($LASTEXITCODE -eq 0 -and $oldOriginRaw -match '^(https?://|git@|ssh://)') { $oldOriginRaw } else { "" }
    if ($oldOrigin -and ((Get-GitHubRepoSlug $oldOrigin) -ine (Get-GitHubRepoSlug $uUrl))) {
        $answer = [System.Windows.Forms.MessageBox]::Show("This changes the repository origin:`r`n`r`nFROM: $oldOrigin`r`nTO:   $uUrl`r`n`r`nContinue?", "Confirm Origin Change", "YesNo", "Warning")
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    }
    try {
        if ((Invoke-GitArgs -Arguments @("-C",$uPath,"config","--local","user.name",$uName) -Label "Setting repository-local Git username...") -ne 0) { throw "Could not set local Git username." }
        if ((Invoke-GitArgs -Arguments @("-C",$uPath,"config","--local","user.email",$uEmail) -Label "Setting repository-local Git email...") -ne 0) { throw "Could not set local Git email." }
        if ($oldOrigin) {
            if ((Invoke-GitArgs -Arguments @("-C",$uPath,"remote","set-url","origin",$uUrl) -Label "Updating origin URL...") -ne 0) { throw "Could not update origin URL." }
        } else {
            if ((Invoke-GitArgs -Arguments @("-C",$uPath,"remote","add","origin",$uUrl) -Label "Adding origin URL...") -ne 0) { throw "Could not add origin URL." }
        }
        Save-ActiveProfileFromFields
        Update-ProjectDashboard
        Update-GitHubAuthBadge
        Append-Log "[SUCCESS] Repository-local Git identity and origin configured. GitHub authentication was not changed.`r`n" "SUCCESS"
        Add-CommandHistory -TaskName "Set Local Git Identity & Remote" -Status "SUCCESS"
    } catch {
        Append-Log "[ERROR] Set identity/remote failed: $_`r`n" "ERROR"
        Add-CommandHistory -TaskName "Set Local Git Identity & Remote" -Status "FAILED"
    }
})
$card1.Controls.Add($btnApplyAccount)

$btnLoadPreset.Add_Click({
    Load-SelectedProfile
})
$cmbPreset.Add_SelectedIndexChanged({
    if (-not $global:IsInitializing -and $cmbPreset.SelectedIndex -ge 0) {
        Load-SelectedProfile
    }
})

# ==============================================================================
# SECTION 6: CARD 2 - WORKFLOW SELECTOR & DYNAMIC PARAMETER
# ==============================================================================
$card2 = New-Object System.Windows.Forms.Panel
$card2.Location = New-Object System.Drawing.Point(15, 372)
$card2.Size = New-Object System.Drawing.Size(625, 202)
$card2.BackColor = [System.Drawing.Color]::White
$card2.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($card2)

$lblCategory = New-Object System.Windows.Forms.Label
$lblCategory.Location = New-Object System.Drawing.Point(12, 8)
$lblCategory.Size = New-Object System.Drawing.Size(285, 18)
$lblCategory.Text = "5. Main Category:"
$lblCategory.Font = $fontBold
$lblCategory.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$card2.Controls.Add($lblCategory)

$cmbCategory = New-Object System.Windows.Forms.ComboBox
$cmbCategory.Location = New-Object System.Drawing.Point(12, 28)
$cmbCategory.Size = New-Object System.Drawing.Size(285, 30)
$cmbCategory.DropDownStyle = "DropDownList"
$cmbCategory.Font = $fontEmoji

$categories = @(
    "🔗 GitHub Setup & Connection",
    "🚀 Build & Deployment",
    "🌿 Branching & Feature Testing",
    "⏪ Version Tagging & Rollback",
    "🛠️ Maintenance & System Check",
    "🗂️ GitHub File & Comment Management",
    "⚙️ Custom Manual Command",
    "📖 Help Manual & User Guide"
)
foreach ($c in $categories) { [void]$cmbCategory.Items.Add($c) }
$card2.Controls.Add($cmbCategory)

$lblAction = New-Object System.Windows.Forms.Label
$lblAction.Location = New-Object System.Drawing.Point(312, 8)
$lblAction.Size = New-Object System.Drawing.Size(298, 18)
$lblAction.Text = "6. Sub-Menu Task:"
$lblAction.Font = $fontBold
$lblAction.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$card2.Controls.Add($lblAction)

$cmbSubTask = New-Object System.Windows.Forms.ComboBox
$cmbSubTask.Location = New-Object System.Drawing.Point(312, 28)
$cmbSubTask.Size = New-Object System.Drawing.Size(298, 30)
$cmbSubTask.DropDownStyle = "DropDownList"
$cmbSubTask.Font = $fontEmoji
$card2.Controls.Add($cmbSubTask)

$lblMsg = New-Object System.Windows.Forms.Label
$lblMsg.Location = New-Object System.Drawing.Point(12, 62)
$lblMsg.Size = New-Object System.Drawing.Size(598, 18)
$lblMsg.Text = "Dynamic Parameter (multi-line supported; paths/comments one per line):"
$lblMsg.Font = $fontBold
$lblMsg.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
$card2.Controls.Add($lblMsg)

$txtInput = New-Object System.Windows.Forms.TextBox
$txtInput.Location = New-Object System.Drawing.Point(12, 81)
$txtInput.Size = New-Object System.Drawing.Size(598, 48)
$txtInput.Multiline = $true
$txtInput.AcceptsReturn = $true
$txtInput.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
$txtInput.WordWrap = $true
$txtInput.Font = $fontMain
$global:placeholderText = "Type parameter here (one file path or comment ID per line when requested)..."
$txtInput.ForeColor = [System.Drawing.Color]::Gray
$txtInput.Text = $global:placeholderText

$txtInput.Add_GotFocus({
    if ($this.Text -eq $global:placeholderText) {
        $this.Text = ""
        $this.ForeColor = [System.Drawing.Color]::FromArgb(15, 23, 42)
    }
})
$txtInput.Add_LostFocus({
    if ([string]::IsNullOrWhiteSpace($this.Text)) {
        $this.Text = $global:placeholderText
        $this.ForeColor = [System.Drawing.Color]::Gray
    }
})
$card2.Controls.Add($txtInput)

$lblCmdPreview = New-Object System.Windows.Forms.Label
$lblCmdPreview.Location = New-Object System.Drawing.Point(12, 133)
$lblCmdPreview.Size = New-Object System.Drawing.Size(598, 16)
$lblCmdPreview.Text = "🔍 Exact Command Preview (Before Execution):"
$lblCmdPreview.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 8.5, [System.Drawing.FontStyle]::Bold)
$lblCmdPreview.ForeColor = [System.Drawing.Color]::FromArgb(180, 83, 9)
$card2.Controls.Add($lblCmdPreview)

$txtCmdPreview = New-Object System.Windows.Forms.TextBox
$txtCmdPreview.Location = New-Object System.Drawing.Point(12, 151)
$txtCmdPreview.Size = New-Object System.Drawing.Size(598, 43)
$txtCmdPreview.Multiline = $true
$txtCmdPreview.ReadOnly = $true
$txtCmdPreview.Font = New-Object System.Drawing.Font("Consolas", 8.5)
$txtCmdPreview.BackColor = [System.Drawing.Color]::FromArgb(15, 23, 42)
$txtCmdPreview.ForeColor = [System.Drawing.Color]::FromArgb(251, 191, 36)
$card2.Controls.Add($txtCmdPreview)

# ==============================================================================
# SECTION 7: PROGRESS BAR & CONSOLE LOG VIEWER
# ==============================================================================
$lblProgress = New-Object System.Windows.Forms.Label
$lblProgress.Location = New-Object System.Drawing.Point(15, 580)
$lblProgress.Size = New-Object System.Drawing.Size(440, 18)
$lblProgress.Text = "Operation Progress: Ready (0%)"
$lblProgress.Font = $fontSmall
$lblProgress.ForeColor = [System.Drawing.Color]::FromArgb(51, 65, 85)
$form.Controls.Add($lblProgress)

$progressBar = New-Object System.Windows.Forms.ProgressBar
$progressBar.Location = New-Object System.Drawing.Point(15, 599)
$progressBar.Size = New-Object System.Drawing.Size(625, 16)
$progressBar.Minimum = 0
$progressBar.Maximum = 100
$progressBar.Value = 0
$progressBar.Style = [System.Windows.Forms.ProgressBarStyle]::Continuous
$form.Controls.Add($progressBar)

$lblLog = New-Object System.Windows.Forms.Label
$lblLog.Location = New-Object System.Drawing.Point(15, 622)
$lblLog.Size = New-Object System.Drawing.Size(375, 20)
$lblLog.Text = "Execution Output & Info Console (Smart Color Highlighting):"
$lblLog.Font = $fontBold
$lblLog.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$form.Controls.Add($lblLog)

$btnCopyLog = New-Object System.Windows.Forms.Button
$btnCopyLog.Location = New-Object System.Drawing.Point(410, 619)
$btnCopyLog.Size = New-Object System.Drawing.Size(100, 24)
$btnCopyLog.Text = "📋 Copy Log"
$btnCopyLog.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 8, [System.Drawing.FontStyle]::Bold)
$btnCopyLog.BackColor = [System.Drawing.Color]::White
$btnCopyLog.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
$btnCopyLog.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnCopyLog.FlatAppearance.BorderSize = 1
$btnCopyLog.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
$btnCopyLog.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnCopyLog.Add_Click({
    if (-not [string]::IsNullOrEmpty($txtLogs.Text)) {
        [System.Windows.Forms.Clipboard]::SetText($txtLogs.Text)
        Append-Log "[INFO] Console output copied to clipboard.`r`n" "INFO"
    }
})
$form.Controls.Add($btnCopyLog)

$btnClearLog = New-Object System.Windows.Forms.Button
$btnClearLog.Location = New-Object System.Drawing.Point(515, 619)
$btnClearLog.Size = New-Object System.Drawing.Size(125, 24)
$btnClearLog.Text = "🧹 Clear Console"
$btnClearLog.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 8, [System.Drawing.FontStyle]::Bold)
$btnClearLog.BackColor = [System.Drawing.Color]::White
$btnClearLog.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
$btnClearLog.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnClearLog.FlatAppearance.BorderSize = 1
$btnClearLog.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
$btnClearLog.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnClearLog.Add_Click({
    $txtLogs.Clear()
    Set-ProgressState -Percent 0 -Status "Ready (0%)"
    Append-Log "[INFO] Console screen cleared.`r`n" "INFO"
})
$form.Controls.Add($btnClearLog)

$txtLogs = New-Object System.Windows.Forms.RichTextBox
$txtLogs.Location = New-Object System.Drawing.Point(15, 646)
$txtLogs.Size = New-Object System.Drawing.Size(625, 185)
$txtLogs.ReadOnly = $true
$txtLogs.Font = $fontConsole
$txtLogs.BackColor = [System.Drawing.Color]::FromArgb(15, 23, 42)
$txtLogs.ForeColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
$form.Controls.Add($txtLogs)

# ==============================================================================
# SECTION 8: CORE ENGINE HELPERS (CONFIG, HISTORY, DASHBOARD, SAFETY, RUNNERS)
# ==============================================================================
function Set-ProgressState {
    param(
        [int]$Percent = 0,
        [string]$Status = ""
    )
    if ($Percent -lt 0) { $Percent = 0 }
    if ($Percent -gt 100) { $Percent = 100 }
    $progressBar.Value = $Percent
    if ($Status) {
        $lblProgress.Text = "Operation Progress: $Status ($Percent%)"
    } else {
        $lblProgress.Text = "Operation Progress: $Percent%"
    }
    [System.Windows.Forms.Application]::DoEvents()
}

function Test-DangerousCommand {
    param([string]$CommandText)
    if ([string]::IsNullOrWhiteSpace($CommandText)) { return $false }
    $patterns = @(
        '(?i)(^|[;&|\s])format(\.com|\.exe)?(\s|$)',
        '(?i)(^|[;&|\s])diskpart(\.exe)?(\s|$)',
        '(?i)(^|[;&|\s])shutdown(\.exe)?(\s|$)',
        '(?i)Remove-Item\s+["'']?C:\\',
        '(?i)(^|[;&|\s])(rmdir|rd|del|erase)\s+.*["'']?C:\\'
    )
    foreach ($pat in $patterns) {
        if ($CommandText -match $pat) {
            return $true
        }
    }
    return $false
}

function Get-StagedSensitiveFiles {
    $staged = @(& git diff --cached --name-only 2>$null | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $flagged = @()
    foreach ($file in $staged) {
        if ($file -match '(?i)(^|/)\.env($|\.(local|development|production|test|staging))(\.|$)') {
            $flagged += $file
        } elseif ($file -match '(?i)\.(pem|key|p12|pfx|jks|keystore)$') {
            $flagged += $file
        } elseif ($file -match '(?i)(^|/)(id_rsa|id_ed25519|credentials\.json|service-account.*\.json|backup\.bundle)$') {
            $flagged += $file
        }
    }
    return $flagged
}

function Update-DependencyBar {
    $gitOk  = [bool](Get-Command "git" -ErrorAction SilentlyContinue)
    $nodeOk = [bool](Get-Command "node" -ErrorAction SilentlyContinue)
    $npmOk  = [bool](Get-Command "npm.cmd","npm" -ErrorAction SilentlyContinue)
    $ghOk   = [bool](Get-Command "gh" -ErrorAction SilentlyContinue)
    $vsOk   = [bool](Get-Command "code.cmd","code.exe","code" -ErrorAction SilentlyContinue)

    $sGit  = if ($gitOk)  { "✅ Git" }     else { "❌ Git" }
    $sNode = if ($nodeOk) { "✅ Node" }    else { "❌ Node" }
    $sNpm  = if ($npmOk)  { "✅ NPM" }     else { "❌ NPM" }
    $sGh   = if ($ghOk)   { "✅ GH CLI" }  else { "❌ GH CLI" }
    $sVs   = if ($vsOk)   { "✅ VS Code" } else { "❌ VS Code" }

    $lblDependencies.Text = "Dependencies:   $sGit   |   $sNode   |   $sNpm   |   $sGh   |   $sVs"
}

function Update-GitHubAuthBadge {
    $ghCmd = Get-Command "gh" -ErrorAction SilentlyContinue
    if (-not $ghCmd) {
        $lblGhAuthStatus.Text = "🔴 GH CLI Missing"
        $lblGhAuthStatus.ForeColor = [System.Drawing.Color]::FromArgb(248,113,113)
        return
    }
    $account = Get-GhAuthenticatedAccount
    if ($account) {
        $global:LastGhAccount = $account
        $active = Get-ActiveProfile
        if ($active -and $active.GitHubAccountUsername -and $account -ine $active.GitHubAccountUsername) {
            $lblGhAuthStatus.Text = "🟠 $account (Mismatch)"
            $lblGhAuthStatus.ForeColor = [System.Drawing.Color]::FromArgb(251,191,36)
        } else {
            $lblGhAuthStatus.Text = "🟢 $account"
            $lblGhAuthStatus.ForeColor = [System.Drawing.Color]::FromArgb(74,222,128)
        }
    } else {
        $lblGhAuthStatus.Text = "🔴 Login Required"
        $lblGhAuthStatus.ForeColor = [System.Drawing.Color]::FromArgb(248,113,113)
    }
}

function Get-DetectedProjectType {
    param([string]$ProjectPath)
    if (-not (Test-Path $ProjectPath)) { return "Unknown" }

    $tags = New-Object System.Collections.Generic.List[string]
    $pkgPath  = Join-Path $ProjectPath "package.json"
    $nextJs   = (Test-Path (Join-Path $ProjectPath "next.config.js")) -or (Test-Path (Join-Path $ProjectPath "next.config.mjs")) -or (Test-Path (Join-Path $ProjectPath "next.config.ts"))
    $viteJs   = (Test-Path (Join-Path $ProjectPath "vite.config.js")) -or (Test-Path (Join-Path $ProjectPath "vite.config.ts"))
    $supaDir  = Test-Path (Join-Path $ProjectPath "supabase")

    $pkgContent = ""
    if (Test-Path $pkgPath) {
        try { $pkgContent = Get-Content -Path $pkgPath -Raw -Encoding UTF8 } catch { }
    }

    if ($nextJs -or $pkgContent -match '"next"\s*:') {
        $tags.Add("Next.js")
    } elseif ($viteJs -or $pkgContent -match '"vite"\s*:') {
        $tags.Add("Vite")
    } elseif ($pkgContent -match '"react"\s*:') {
        $tags.Add("React")
    } elseif (Test-Path $pkgPath) {
        $tags.Add("Node.js")
    }

    if ($supaDir -or $pkgContent -match '@supabase/') {
        $tags.Add("Supabase")
    }

    if ($tags.Count -eq 0) { return "Standard / Static" }
    return ($tags -join " + ")
}

function Update-ProjectDashboard {
    $p = $txtPath.Text.Trim()
    $projType = Get-DetectedProjectType -ProjectPath $p
    $lblDashType.Text = "Project Type : $projType"
    $activeProfile = Get-ActiveProfile
    if ($activeProfile -and $global:DashboardToolTip) {
        $global:DashboardToolTip.SetToolTip($lblDashBranch, "Current branch is read-only dashboard data. Profile preferred branch: $($activeProfile.PreferredBranch)")
        $global:DashboardToolTip.SetToolTip($lblDashPending, "Working-tree status includes staged, modified and untracked files.")
        $global:DashboardToolTip.SetToolTip($lblDashType, "Project: $p`r`nGitHub account: $($activeProfile.GitHubAccountUsername)`r`nRepository: $($activeProfile.RepositoryUrl)")
    }

    if ($p -and (Test-Path (Join-Path $p ".git"))) {
        Ensure-GitSafeDirectory -RepoPath $p
        $branch = (& git -C $p branch --show-current 2>$null | Out-String).Trim()
        if (-not $branch) {
            $branch = (& git -C $p rev-parse --short HEAD 2>$null | Out-String).Trim()
            if ($branch) { $branch = "HEAD ($branch)" } else { $branch = "main (unborn)" }
        }
        $lblGitStatus.Text = "🟢 $branch"
        $lblGitStatus.ForeColor = [System.Drawing.Color]::FromArgb(74, 222, 128)
        $lblDashBranch.Text = "Current Branch : $branch"

        $statusLines = @(& git -C $p status --porcelain 2>$null | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $pendingCount = $statusLines.Count
        $lblDashPending.Text = "Pending Files : $pendingCount"
        if ($pendingCount -gt 0) {
            $lblDashPending.ForeColor = [System.Drawing.Color]::FromArgb(180, 83, 9)
        } else {
            $lblDashPending.ForeColor = [System.Drawing.Color]::FromArgb(21, 128, 61)
        }

        $lastCommit = (& git -C $p log -1 --format="%cr" 2>$null | Out-String).Trim()
        if (-not $lastCommit) { $lastCommit = "No commits yet" }
        $activeProf = Get-ActiveProfile
        $profName = if ($activeProf) { $activeProf.DisplayName } else { "Default" }
        $lblDashCommit.Text = "Profile: $profName | Last Commit: $lastCommit"
    } elseif ($p -and (Test-Path $p)) {
        $lblGitStatus.Text = "🟡 No Git Repo"
        $lblGitStatus.ForeColor = [System.Drawing.Color]::FromArgb(251, 191, 36)
        $lblDashBranch.Text = "Current Branch : Not Initialized"
        $lblDashPending.Text = "Pending Files : -"
        $lblDashPending.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
        $lblDashCommit.Text = "Last Commit : -"
    } else {
        $lblGitStatus.Text = "🔴 Invalid Path"
        $lblGitStatus.ForeColor = [System.Drawing.Color]::FromArgb(248, 113, 113)
        $lblDashBranch.Text = "Current Branch : Invalid Path"
        $lblDashPending.Text = "Pending Files : -"
        $lblDashPending.ForeColor = [System.Drawing.Color]::FromArgb(185, 28, 28)
        $lblDashCommit.Text = "Last Commit : -"
    }
}

function Append-Log {
    param(
        [string]$text,
        [string]$type = "INFO"
    )
    if (-not $text) { return }

    $txtLogs.SelectionStart = $txtLogs.TextLength
    $txtLogs.SelectionLength = 0

    $normalizedType = $type.ToUpperInvariant()
    if ($normalizedType -eq "INFO") {
        if ($text -match "ERROR|fatal|failed|Exception|cannot|rejected|unmerged|blocked") { $normalizedType = "ERROR" }
        elseif ($text -match "WARNING|cancel|stopped|conflict") { $normalizedType = "WARNING" }
        elseif ($text -match "success|Finished|Created|Switched|Merged|pushed|deleted|Replaced|OK|Complete") { $normalizedType = "SUCCESS" }
    }

    switch ($normalizedType) {
        "ERROR"   { $txtLogs.SelectionColor = [System.Drawing.Color]::FromArgb(248, 113, 113) }
        "WARNING" { $txtLogs.SelectionColor = [System.Drawing.Color]::FromArgb(251, 191, 36) }
        "SUCCESS" { $txtLogs.SelectionColor = [System.Drawing.Color]::FromArgb(74, 222, 128) }
        "GIT"     { $txtLogs.SelectionColor = [System.Drawing.Color]::FromArgb(56, 189, 248) }
        "GITHUB"  { $txtLogs.SelectionColor = [System.Drawing.Color]::FromArgb(192, 132, 252) }
        "BUILD"   { $txtLogs.SelectionColor = [System.Drawing.Color]::FromArgb(45, 212, 191) }
        default   { $txtLogs.SelectionColor = [System.Drawing.Color]::FromArgb(226, 232, 240) }
    }

    $txtLogs.AppendText($text)
    $txtLogs.SelectionStart = $txtLogs.TextLength
    $txtLogs.ScrollToCaret()
    [System.Windows.Forms.Application]::DoEvents()
}

function Get-UserInputClean {
    $val = $txtInput.Text.Trim()
    if ($val -eq $global:placeholderText -or $txtInput.ForeColor -eq [System.Drawing.Color]::Gray) {
        return ""
    }
    return $val
}

function Get-UserInputLines {
    $value = Get-UserInputClean
    if ([string]::IsNullOrWhiteSpace($value)) { return @() }
    return @($value -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function Get-GitHubRepoSlug {
    param([string]$url)
    if ([string]::IsNullOrWhiteSpace($url)) { return "" }
    $pattern = '^(?:https?://github\.com/|git@github\.com:|ssh://git@github\.com/)(?<owner>[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?)/(?<repo>[A-Za-z0-9_.-]+?)(?:\.git)?/?$'
    $match = [regex]::Match($url.Trim(), $pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $match.Success) { return "" }
    $repoName = $match.Groups['repo'].Value
    if ($repoName -eq "." -or $repoName -eq "..") { return "" }
    return "$($match.Groups['owner'].Value)/$repoName"
}

function Invoke-ProcessWithEvents {
    param(
        [string]$FilePath,
        [string[]]$Arguments = @(),
        [string]$Label = "",
        [string]$LogCategory = "GIT",
        [string]$WorkingDirectory = "",
        [scriptblock]$OnLine = $null,
        [string[]]$RedactValues = @()
    )
    if ($Label) { Append-Log "$Label`r`n" $LogCategory }

    $resolvedCmd = Get-Command $FilePath -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $resolvedCmd) {
        Append-Log "[ERROR] Executable not found: $FilePath`r`n" "ERROR"
        return 1
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $exePath = if ($resolvedCmd.Source) { $resolvedCmd.Source } elseif ($resolvedCmd.Path) { $resolvedCmd.Path } else { $FilePath }
    $psi.FileName = $exePath
    $psi.WorkingDirectory = if ($WorkingDirectory -and (Test-Path $WorkingDirectory)) { (Resolve-Path $WorkingDirectory).Path } else { (Get-Location).Path }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding  = [System.Text.Encoding]::UTF8

    $escapedArgs = @()
    foreach ($arg in $Arguments) {
        if ($arg -match '[\s"]') {
            $escaped = $arg -replace '(\\*)"', '$1$1\"'
            $escaped = $escaped -replace '(\\+)$', '$1$1'
            $escapedArgs += "`"$escaped`""
        } else {
            $escapedArgs += $arg
        }
    }
    if ($exePath -match '(?i)\.(cmd|bat)$') {
        $comspec = if ($env:ComSpec) { $env:ComSpec } else { "cmd.exe" }
        $psi.FileName = $comspec
        $psi.Arguments = '/d /s /c ""' + $exePath + '" ' + ($escapedArgs -join ' ') + '"'
    } else {
        $psi.Arguments = ($escapedArgs -join ' ')
    }

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    try { [void]$proc.Start() } catch {
        Append-Log "[ERROR] Could not start '$FilePath': $_`r`n" "ERROR"
        return 1
    }

    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()

    while (-not $proc.HasExited) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 40
    }
    $proc.WaitForExit()
    [System.Windows.Forms.Application]::DoEvents()

    $outText = $stdoutTask.GetAwaiter().GetResult()
    $errText = $stderrTask.GetAwaiter().GetResult()
    foreach ($redactValue in $RedactValues) {
        if (-not [string]::IsNullOrEmpty($redactValue)) {
            $escapedValue = [regex]::Escape($redactValue)
            $outText = [regex]::Replace($outText, $escapedValue, '[REDACTED]')
            $errText = [regex]::Replace($errText, $escapedValue, '[REDACTED]')
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($outText)) {
        Append-Log $outText $LogCategory
        if ($OnLine) { & $OnLine $outText }
    }
    if (-not [string]::IsNullOrWhiteSpace($errText)) {
        $errType = if ($proc.ExitCode -ne 0) { "ERROR" } else { $LogCategory }
        Append-Log $errText $errType
        if ($OnLine) { & $OnLine $errText }
    }
    if ([string]::IsNullOrWhiteSpace($outText) -and [string]::IsNullOrWhiteSpace($errText) -and $proc.ExitCode -eq 0) {
        Append-Log "Command completed successfully.`r`n" "SUCCESS"
    }

    return [int]$proc.ExitCode
}

function Invoke-GitArgs {
    param(
        [string[]]$Arguments,
        [string]$Label = ""
    )
    return (Invoke-ProcessWithEvents -FilePath "git" -Arguments $Arguments -Label $Label -LogCategory "GIT")
}

function Invoke-GhChecked {
    param(
        [string[]]$Arguments,
        [string]$Label = ""
    )
    return (Invoke-ProcessWithEvents -FilePath "gh" -Arguments $Arguments -Label $Label -LogCategory "GITHUB")
}

function Get-AttendanceProEdgeFunctions {
    param([string]$FunctionsRoot = "")

    $fixedOrder = @(
        "manage-biometric-enrollment",
        "verify-attendance",
        "web-qr-punch",
        "manage-qr-credentials",
        "cleanup-attendance-verifications",
        "delete-attendance-verification",
        "create-razorpay-order",
        "verify-razorpay-payment",
        "razorpay-webhook",
        "google-drive-oauth"
    )

    if ([string]::IsNullOrWhiteSpace($FunctionsRoot)) { return $fixedOrder }
    $resolvedRoot = [System.IO.Path]::GetFullPath($FunctionsRoot)
    $leafName = [System.IO.Path]::GetFileName($resolvedRoot.TrimEnd([char[]]@('\','/')))
    if ($leafName -ieq '_shared') {
        $resolvedRoot = Split-Path -Parent $resolvedRoot
    }
    if (-not (Test-Path -LiteralPath $resolvedRoot -PathType Container)) { return $fixedOrder }

    $discovered = @(
        Get-ChildItem -LiteralPath $resolvedRoot -Directory -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Name -notlike '_*' -and
                $_.Name -notlike '.*' -and
                $_.Name -ne 'node_modules'
            } |
            Select-Object -ExpandProperty Name |
            Sort-Object -Unique
    )

    if ($discovered.Count -eq 0) {
        return $fixedOrder
    }

    $ordered = New-Object System.Collections.Generic.List[string]
    foreach ($fn in $fixedOrder) {
        if ($discovered -contains $fn) { [void]$ordered.Add($fn) }
    }
    foreach ($fn in $discovered) {
        if ($ordered -notcontains $fn) { [void]$ordered.Add($fn) }
    }
    return @($ordered)
}

function Invoke-EdgeFunctionsDynamic {
    param(
        [string]$RepoRoot,
        [string]$FunctionsRoot = "",
        [string]$ProjectRef = "digjmgbhlqfnenkplgoo",
        [bool]$UseApi = $true,
        [bool]$DryRun = $false,
        [string[]]$SelectedFunctions = @(),
        [string]$LogFile = "",
        [scriptblock]$OnLine = $null
    )
    $fnRoot = if (-not [string]::IsNullOrWhiteSpace($FunctionsRoot)) {
        $FunctionsRoot
    } elseif (-not [string]::IsNullOrWhiteSpace($RepoRoot)) {
        Join-Path $RepoRoot "supabase\functions"
    } else {
        ""
    }
    if (-not [string]::IsNullOrWhiteSpace($fnRoot) -and
        [System.IO.Path]::GetFileName($fnRoot.TrimEnd([char[]]@('\','/'))) -ieq '_shared') {
        $fnRoot = Split-Path -Parent $fnRoot
    }
    if (-not $fnRoot -or -not (Test-Path -LiteralPath $fnRoot -PathType Container)) {
        throw "Functions folder not found: $fnRoot"
    }
    $allFns = @(Get-AttendanceProEdgeFunctions -FunctionsRoot $fnRoot)
    $fns = if ($SelectedFunctions -and $SelectedFunctions.Count -gt 0) {
        @($allFns | Where-Object { $SelectedFunctions -contains $_ })
    } else {
        $allFns
    }
    if ($fns.Count -eq 0) {
        throw "No deployable Edge Functions found in $fnRoot"
    }

    $msg = "Auto-fetched Edge Functions from $fnRoot : $($fns -join ', ')"
    Write-SqlMasterLog $msg $LogFile 'INFO'
    if ($OnLine) { & $OnLine "[INFO] $msg`r`n" }

    if ($DryRun) {
        foreach ($fn in $fns) {
            $dLine = "DRY-RUN deploy: $fn -> $ProjectRef (use-api=$UseApi)"
            Write-SqlMasterLog $dLine $LogFile 'INFO'
            if ($OnLine) { & $OnLine "[DRY-RUN] $dLine`r`n" }
        }
        return @($fns)
    }

    $npxCmd = Get-Command "npx.cmd","npx" -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $npxCmd) { throw "npx not found in PATH." }

    $workDir = if ($RepoRoot -and (Test-Path -LiteralPath $RepoRoot -PathType Container)) { $RepoRoot } else { Split-Path -Parent $fnRoot }
    foreach ($fn in $fns) {
        $label = "Deploying Edge Function '$fn' -> $ProjectRef"
        Write-SqlMasterLog $label $LogFile 'INFO'
        if ($OnLine) { & $OnLine "[RUN] $label...`r`n" }
        $args = @("supabase", "functions", "deploy", $fn, "--project-ref", $ProjectRef, "--yes")
        if ($UseApi) { $args += "--use-api" }
        $code = Invoke-ProcessWithEvents -FilePath $npxCmd.Source -Arguments $args -Label "" -LogCategory "BUILD" -WorkingDirectory $workDir
        if ($code -ne 0) {
            Write-SqlMasterLog "FAILED deploying $fn (exit $code)" $LogFile 'ERROR'
            throw "Failed deploying Edge Function '$fn' (exit code $code)."
        }
        Write-SqlMasterLog "SUCCESS deployed $fn" $LogFile 'SUCCESS'
        if ($OnLine) { & $OnLine "[OK] Deployed: $fn`r`n" }
    }
    return @($fns)
}

function Read-SupabaseEnvFile {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Secrets .env file not found: $Path"
    }

    $values = @{}
    foreach ($envLine in [System.IO.File]::ReadAllLines($Path)) {
        $trimmedLine = $envLine.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmedLine) -or $trimmedLine.StartsWith('#')) { continue }
        if ($trimmedLine -match '^export\s+') { $trimmedLine = $trimmedLine -replace '^export\s+', '' }
        $separatorIndex = $trimmedLine.IndexOf('=')
        if ($separatorIndex -lt 1) { continue }

        $keyName = $trimmedLine.Substring(0, $separatorIndex).Trim()
        if ($keyName -notmatch '^[A-Za-z_][A-Za-z0-9_]*$') { continue }
        $keyValue = $trimmedLine.Substring($separatorIndex + 1).Trim()
        if ($keyValue.Length -ge 2) {
            $firstChar = $keyValue.Substring(0, 1)
            $lastChar = $keyValue.Substring($keyValue.Length - 1, 1)
            if (($firstChar -eq '"' -and $lastChar -eq '"') -or
                ($firstChar -eq "'" -and $lastChar -eq "'")) {
                $keyValue = $keyValue.Substring(1, $keyValue.Length - 2)
            }
        }
        if ($values.ContainsKey($keyName)) {
            throw "Duplicate environment key '$keyName' found. Remove duplicate keys before loading or syncing."
        }
        $values[$keyName] = $keyValue
    }
    return $values
}

function Invoke-SupabaseSecretsSync {
    param(
        [string]$ProjectRef = "digjmgbhlqfnenkplgoo",
        [ValidateSet("List","SetFace","SetAll")] [string]$Mode = "List",
        [string]$FaceVerificationUrl = "",
        [string]$FaceVerificationSecret = "",
        [string]$MinConfidence = "0.80",
        [string]$AllowedOrigins = "",
        [string]$EnvFilePath = "",
        [string]$WorkingDirectory = "",
        [string]$LogFile = "",
        [scriptblock]$OnLine = $null
    )
    $npxCmd = Get-Command "npx.cmd","npx" -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $npxCmd) { throw "npx not found in PATH." }

    if ($Mode -eq "List") {
        Write-SqlMasterLog "Listing Supabase secrets for $ProjectRef" $LogFile 'INFO'
        if ($OnLine) { & $OnLine "[RUN] Listing secrets for $ProjectRef...`r`n" }
        $code = Invoke-ProcessWithEvents -FilePath $npxCmd.Source -Arguments @("supabase","secrets","list","--remote=$ProjectRef") -Label "" -LogCategory "INFO" -WorkingDirectory $WorkingDirectory -OnLine $OnLine -RedactValues @($env:SUPABASE_ACCESS_TOKEN)
        if ($code -ne 0) { throw "Failed to list secrets (exit code $code)." }
        return
    }

    if ($Mode -eq "SetAll") {
        $envValues = Read-SupabaseEnvFile -Path $EnvFilePath
        if ($envValues.Count -eq 0) { throw "No valid KEY=VALUE entries found in the selected .env file." }
        if ($envValues.ContainsKey('SUPABASE_ACCESS_TOKEN')) {
            throw "SUPABASE_ACCESS_TOKEN is session-only and cannot be synced from a .env file."
        }
        if ($envValues.ContainsKey('FACE_VERIFICATION_URL') -and
            [string]$envValues['FACE_VERIFICATION_URL'] -like "*example.com*") {
            throw "Replace the example.com FACE_VERIFICATION_URL placeholder before syncing .env secrets."
        }
        $setArgs = @("supabase","secrets","set","--env-file",$EnvFilePath,"--remote=$ProjectRef","--yes")
        $redactValues = @($env:SUPABASE_ACCESS_TOKEN) + @($envValues.Values)
        $statusLabel = "Setting $($envValues.Count) environment secrets for $ProjectRef"
    } else {
        if ([string]::IsNullOrWhiteSpace($FaceVerificationUrl) -or $FaceVerificationUrl -like "*example.com*") {
            throw "Provide a real FACE_VERIFICATION_URL (example.com placeholder is blocked)."
        }
        if ([string]::IsNullOrWhiteSpace($FaceVerificationSecret)) {
            throw "FACE_VERIFICATION_SECRET cannot be empty."
        }

        $pairs = @(
            "FACE_VERIFICATION_URL=$FaceVerificationUrl",
            "FACE_VERIFICATION_SECRET=$FaceVerificationSecret",
            "FACE_VERIFICATION_MIN_CONFIDENCE=$MinConfidence"
        )
        if (-not [string]::IsNullOrWhiteSpace($AllowedOrigins)) {
            $pairs += "ALLOWED_APP_ORIGINS=$AllowedOrigins"
        }
        $setArgs = @("supabase","secrets","set") + $pairs + @("--remote=$ProjectRef","--yes")
        $redactValues = @($env:SUPABASE_ACCESS_TOKEN,$FaceVerificationUrl,$FaceVerificationSecret,$MinConfidence,$AllowedOrigins)
        $statusLabel = "Setting face verification secrets for $ProjectRef"
    }

    Write-SqlMasterLog $statusLabel $LogFile 'INFO'
    if ($OnLine) { & $OnLine "[RUN] Setting secrets on $ProjectRef...`r`n" }
    $code = Invoke-ProcessWithEvents -FilePath $npxCmd.Source -Arguments $setArgs -Label "" -LogCategory "BUILD" -WorkingDirectory $WorkingDirectory -OnLine $OnLine -RedactValues $redactValues
    if ($code -ne 0) { throw "Failed to set secrets (exit code $code)." }
    Write-SqlMasterLog "SUCCESS updated secrets for $ProjectRef" $LogFile 'SUCCESS'
    if ($OnLine) { & $OnLine "[OK] Secrets updated.`r`n" }
}

function New-AutomaticGitBackup {
    param([string]$Reason = "operation")
    if (-not (Test-Path ".git")) { return $true }
    $hasCommits = (& git rev-parse --verify HEAD 2>$null)
    if ($LASTEXITCODE -ne 0 -or -not $hasCommits) {
        $sourceRoot=(Get-Location).Path
        $parentDir=Split-Path -Parent $sourceRoot
        $repoFolder=Split-Path -Leaf $sourceRoot
        $snapshot=Join-Path $parentDir ("{0}_snapshot_{1}" -f $repoFolder,(Get-Date -Format "yyyyMMdd_HHmmss"))
        try {
            New-Item -ItemType Directory -Path $snapshot -Force -ErrorAction Stop | Out-Null
            foreach ($item in (Get-ChildItem -LiteralPath $sourceRoot -Force -ErrorAction Stop | Where-Object { $_.Name -notin @(".git","node_modules",".next","dist","build") })) {
                Copy-Item -LiteralPath $item.FullName -Destination $snapshot -Recurse -Force -ErrorAction Stop
            }
            Append-Log "[SUCCESS] No commit history exists; filesystem snapshot created: $snapshot`r`n" "SUCCESS"
            return $true
        } catch {
            Append-Log "[ERROR] Filesystem backup failed; destructive operation blocked: $_`r`n" "ERROR"
            return $false
        }
    }
    $currentRoot = (Get-Location).Path
    $parentDir   = Split-Path -Parent $currentRoot
    $repoFolder  = Split-Path -Leaf $currentRoot
    $ts          = Get-Date -Format "yyyyMMdd_HHmmss"
    $bundlePath  = Join-Path $parentDir "${repoFolder}_backup_${ts}.bundle"

    Append-Log "[GIT] Creating automatic repository backup before $Reason...`r`n" "GIT"
    $code = Invoke-GitArgs -Arguments @("bundle", "create", $bundlePath, "--all") -Label "Running: git bundle create `"$bundlePath`" --all"
    if ($code -eq 0) {
        Append-Log "[SUCCESS] Backup created safely outside repo: $bundlePath`r`n" "SUCCESS"
        return $true
    } else {
        Append-Log "[ERROR] Failed to create git bundle backup.`r`n" "ERROR"
        return $false
    }
}

function Sync-And-PushBranch {
    param(
        [string]$branch,
        [int]$StartPercent = 45,
        [int]$EndPercent = 95
    )
    Set-ProgressState -Percent $StartPercent -Status "Checking remote origin/$branch"
    Append-Log "Checking origin/$branch for GitHub-side updates...`r`n" "GIT"
    $remoteRefs = (& git ls-remote --heads origin $branch 2>&1 | Out-String)
    $lookupExitCode = $LASTEXITCODE
    if ($lookupExitCode -ne 0) {
        if (-not [string]::IsNullOrWhiteSpace($remoteRefs)) { Append-Log $remoteRefs "ERROR" }
        Append-Log "Could not check the remote branch. No push was attempted.`r`n" "ERROR"
        return 1
    }

    $midPercent = [int](($StartPercent + $EndPercent) / 2)
    if (-not [string]::IsNullOrWhiteSpace($remoteRefs)) {
        $rebaseConfirm = [System.Windows.Forms.MessageBox]::Show("The remote branch origin/$branch already exists.`r`n`r`nThe next step runs git pull --rebase, which replays local commits and changes their commit IDs. Continue?", "Confirm Rebase", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
        if ($rebaseConfirm -ne [System.Windows.Forms.DialogResult]::Yes) {
            Append-Log "[CANCELLED] Rebase and push cancelled; no push attempted.`r`n" "WARNING"
            return 130
        }
        Set-ProgressState -Percent $midPercent -Status "Rebasing on origin/$branch"
        if ((Invoke-GitArgs -Arguments @("pull", "--rebase", "origin", $branch) -Label "Rebasing local commit(s) on the latest GitHub changes...") -ne 0) {
            Append-Log "Rebase stopped. Resolve conflicts, then run 'git rebase --continue' (or 'git rebase --abort'). No push was attempted.`r`n" "ERROR"
            return 1
        }
    } else {
        Append-Log "No origin/$branch branch exists yet; this will be the first push.`r`n" "INFO"
    }

    Set-ProgressState -Percent $EndPercent -Status "Pushing to origin/$branch"
    return (Invoke-GitArgs -Arguments @("push", "-u", "origin", $branch) -Label "Pushing to origin/$branch...")
}

function Update-CommandPreview {
    $param = Get-UserInputClean
    $paramLines = @(Get-UserInputLines)
    $url   = $txtGitUrl.Text.Trim()
    $cmd   = ""

    switch -Wildcard ($cmbSubTask.SelectedItem) {
        "*Switch to Existing Branch*"          { $cmd = "git fetch origin`r`ngit checkout `"$(if($param){$param}else{'main'})`"" }
        "*List All Available Branches*"        { $cmd = "git fetch origin`r`ngit branch -a" }
        "*Verify & Update Git Identity*"       { $cmd = "git config --local user.name `"$($txtGitName.Text)`"`r`ngit config --local user.email `"$($txtGitEmail.Text)`"`r`ngit remote -v" }
        "*Connect Local Folder*"               { $cmd = "git init`r`ngit remote add origin `"$url`"`r`ngit branch -M main" }
        "*Clone Fresh Repository*"             {
            $dest = if ($param) { $param } else { $txtPath.Text.Trim() }
            $cmd = "git clone `"$url`" `"$dest`""
        }
        "*Quick Push*"                         { $cmd = "git add -A`r`ngit commit -m `"$(if($param){$param}else{'feat: update'})`"`r`ngit pull --rebase origin <current-branch>`r`ngit push -u origin <current-branch>" }
        "*Clean Orphan Reset & Force Push*"    {
            $cMsg = if ($param) { $param } else { "Replace all files with clean codebase" }
            $cmd = "git checkout --orphan clean-main`r`ngit add -A`r`ngit commit -m `"$cMsg`"`r`ngit branch -D main`r`ngit branch -m main`r`ngit push -f origin main"
        }
        "*Step 1: Create & Switch*"            { $cmd = "git checkout -b `"$(if($param){$param}else{'feature-testing'})`"" }
        "*Step 2: Push Feature Branch*"        { $cmd = "git add -A`r`ngit commit -m `"$(if($param){$param}else{'feat: testing'})`"`r`ngit pull --rebase origin <current-branch>`r`ngit push -u origin <current-branch>" }
        "*Step 3: Merge Feature*"              { $cmd = "git checkout main`r`ngit pull --rebase origin main`r`ngit merge `"$(if($param){$param}else{'feature-testing'})`"`r`ngit push origin main" }
        "*Step 4: Delete Feature Branch*"      { $cmd = "git bundle create <parent>\backup.bundle --all`r`ngit checkout main`r`ngit branch -d `"$(if($param){$param}else{'feature-testing'})`"`r`ngit push origin --delete `"$(if($param){$param}else{'feature-testing'})`"" }
        "*Create and Push New Version Tag*"    { $cmd = "git tag -a `"$(if($param){$param}else{'v1.0.0'})`" -m `"Release`"`r`ngit push origin main --tags" }
        "*Delete Version Tag*"                 { $cmd = "git bundle create <parent>\backup.bundle --all`r`ngit tag -d `"$(if($param){$param}else{'v1.0.0'})`"`r`ngit push origin --delete `"$(if($param){$param}else{'v1.0.0'})`"" }
        "*Rollback Code*"                      { $cmd = "git bundle create <parent>\backup.bundle --all`r`ngit fetch --tags`r`ngit checkout `"$(if($param){$param}else{'v1.0.0'})`"" }
        "*Return Back to Latest Main Branch*"  { $cmd = "git checkout main" }
        "*Clean Build Check*"                  { $cmd = "Remove-Item .next -Recurse -Force`r`nnpm run build" }
        "*Start Local Dev Server*"             { $cmd = "npm run dev" }
        "*Pull Latest Updates*"                { $cmd = "git pull --rebase origin main" }
        "*View Full Git Log*"                  { $cmd = "git status -s`r`ngit log -n 5 --oneline --graph --decorate`r`ngit tag --sort=-creatordate" }
        "*Reinstall Node Modules*"             { $cmd = "npm install" }
        "*Delete GitHub Files*"                {
            if ($paramLines.Count -gt 0) {
                $commands = @($paramLines | ForEach-Object { 'git rm -- ":(literal)' + $_ + '"' })
                $cmd = ($commands -join "`r`n") + "`r`ngit commit -m `"chore: delete selected files`"`r`ngit pull --rebase origin <current-branch>`r`ngit push -u origin <current-branch>"
            } else {
                $cmd = "# Enter one tracked repository-relative file path per line"
            }
        }
        "*List Issue/PR Comments*"             {
            $repoSlug = Get-GitHubRepoSlug $url
            if ($repoSlug -and $param -match '^\d+$') {
                $cmd = "gh api repos/$repoSlug/issues/$param/comments --paginate"
            } else {
                $cmd = "# Enter a valid GitHub repository URL and one issue/PR number"
            }
        }
        "*Delete Issue/PR Comments*"           {
            $repoSlug = Get-GitHubRepoSlug $url
            if ($repoSlug -and $paramLines.Count -gt 0) {
                $commands = @($paramLines | ForEach-Object { "gh api repos/$repoSlug/issues/comments/$_ -X DELETE" })
                $cmd = $commands -join "`r`n"
            } else {
                $cmd = "# Enter one GitHub issue/PR comment ID per line"
            }
        }
        "*Run Custom Manual Command*"          {
            if ($param) { $cmd = $param } else { $cmd = "# Type your custom command in the parameter box above" }
        }
        "*Guide*"                              { $cmd = "# Documentation Guide active. Preview not required." }
    }
    $txtCmdPreview.Text = $cmd
}

$txtPath.Add_TextChanged({
    Save-AppConfig
    Update-ProjectDashboard
    Update-CommandPreview
})
$txtGitName.Add_TextChanged({
    Save-AppConfig
    Update-CommandPreview
})
$txtGitEmail.Add_TextChanged({
    Save-AppConfig
    Update-CommandPreview
})
$txtGitUrl.Add_TextChanged({
    Save-AppConfig
    Update-CommandPreview
})
$txtInput.Add_TextChanged({ Update-CommandPreview })

# ==============================================================================
# SECTION 9: POPULATE CATEGORIES & SUB-TASK MENUS
# ==============================================================================
$cmbCategory.Add_SelectedIndexChanged({
    $cmbSubTask.Items.Clear()
    switch -Wildcard ($cmbCategory.SelectedItem) {
        "*GitHub Setup*" {
            [void]$cmbSubTask.Items.Add("Verify & Update Git Identity / Status")
            [void]$cmbSubTask.Items.Add("Connect Local Folder to GitHub Remote")
            [void]$cmbSubTask.Items.Add("Clone Fresh Repository from GitHub")
        }
        "*Build & Deployment*" {
            [void]$cmbSubTask.Items.Add("Quick Push to Main Branch")
            [void]$cmbSubTask.Items.Add("Clean Orphan Reset & Force Push (main)")
            [void]$cmbSubTask.Items.Add("Clean Build Check (npm run build)")
            [void]$cmbSubTask.Items.Add("Start Local Dev Server (npm run dev)")
            [void]$cmbSubTask.Items.Add("Pull Latest Updates (git pull --rebase)")
        }
        "*Branching & Feature Testing*" {
            [void]$cmbSubTask.Items.Add("Switch to Existing Branch (Local/Remote)")
            [void]$cmbSubTask.Items.Add("List All Available Branches")
            [void]$cmbSubTask.Items.Add("Step 1: Create & Switch Feature Branch")
            [void]$cmbSubTask.Items.Add("Step 2: Push Feature Branch (Vercel Preview URL)")
            [void]$cmbSubTask.Items.Add("Step 3: Merge Feature to Main & Deploy")
            [void]$cmbSubTask.Items.Add("Step 4: Delete Feature Branch (Local & Remote)")
        }
        "*Version Tagging & Rollback*" {
            [void]$cmbSubTask.Items.Add("Create and Push New Version Tag")
            [void]$cmbSubTask.Items.Add("Delete Version Tag (Local & Remote)")
            [void]$cmbSubTask.Items.Add("Rollback Code to Specific Version/Tag")
            [void]$cmbSubTask.Items.Add("Return Back to Latest Main Branch")
        }
        "*Maintenance & System Check*" {
            [void]$cmbSubTask.Items.Add("View Full Git Log and Tag History")
            [void]$cmbSubTask.Items.Add("Reinstall Node Modules (npm install)")
        }
        "*GitHub File & Comment Management*" {
            [void]$cmbSubTask.Items.Add("Delete GitHub Files (Commit & Push)")
            [void]$cmbSubTask.Items.Add("List Issue/PR Comments (Show IDs)")
            [void]$cmbSubTask.Items.Add("Delete Issue/PR Comments by ID")
        }
        "*Custom Manual Command*" {
            [void]$cmbSubTask.Items.Add("Run Custom Manual Command")
        }
        "*Help Manual*" {
            [void]$cmbSubTask.Items.Add("Guide: Complete Software Overview")
            [void]$cmbSubTask.Items.Add("Guide: Error Handling & Safety Popups")
            [void]$cmbSubTask.Items.Add("Guide: Master Operations Quick Table")
        }
    }
    if ($cmbSubTask.Items.Count -gt 0) { $cmbSubTask.SelectedIndex = 0 }
})

# ==============================================================================
# SECTION 10: DETAILED TASK GUIDELINES & MANUAL CONSOLE DISPATCHER
# ==============================================================================
$cmbSubTask.Add_SelectedIndexChanged({
    $txtLogs.Clear()
    Set-ProgressState -Percent 0 -Status "Ready (0%)"
    switch -Wildcard ($cmbSubTask.SelectedItem) {
        "*Clean Orphan Reset & Force Push*" { $lblMsg.Text = "Commit message for clean orphan main branch (optional):" }
        "*Delete GitHub Files*" { $lblMsg.Text = "File paths to delete (one tracked, repo-relative path per line):" }
        "*List Issue/PR Comments*" { $lblMsg.Text = "Issue or pull-request number (one number):" }
        "*Delete Issue/PR Comments*" { $lblMsg.Text = "Comment IDs to delete (one numeric ID per line):" }
        "*Run Custom Manual Command*" { $lblMsg.Text = "Custom command (review exact command; checks are not a complete security sandbox):" }
        default { $lblMsg.Text = "Dynamic Parameter (one entry per line for bulk operations):" }
    }
    if ($cmbCategory.SelectedItem -like "*Help Manual*") {
        Append-Log "DEVOPS MASTER USER GUIDE`r`n======================================================================`r`n" "INFO"
        Append-Log "1. Settings automatically save atomically to config.json and reload on startup.`r`n" "INFO"
        Append-Log "2. Every operation is logged to history.json with Date, Task, and Status.`r`n" "INFO"
        Append-Log "3. Clean Orphan Reset creates a backup bundle, allows .env.example, blocks real secrets, and force-pushes clean main.`r`n" "GIT"
        Append-Log "4. Health Check runs git status, git remote -v, git branch -vv, and git fsck.`r`n" "GIT"
        Append-Log "5. Localhost button auto-detects active servers on ports 3000, 3001, 4173, 5173, 8080, 5000.`r`n" "BUILD"
        Update-CommandPreview
        return
    }
    Append-Log "[INFO] Task selected: $($cmbSubTask.SelectedItem)`r`nClick RUN SELECTED TASK to proceed.`r`n" "INFO"
    Update-CommandPreview
})

# ==============================================================================
# SECTION 11: ACTION BUTTONS & SMART LAUNCHERS (ALIGNED 6-COLUMN GRID)
# ==============================================================================
$btnRun = New-Object System.Windows.Forms.Button
$btnRun.Location = New-Object System.Drawing.Point(15, 840)
$btnRun.Size = New-Object System.Drawing.Size(305, 42)
$btnRun.Text = "▶  RUN SELECTED TASK"
$btnRun.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 9.5, [System.Drawing.FontStyle]::Bold)
$btnRun.BackColor = [System.Drawing.Color]::FromArgb(37, 99, 235)
$btnRun.ForeColor = [System.Drawing.Color]::White
$btnRun.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnRun.FlatAppearance.BorderSize = 0
$btnRun.Cursor = [System.Windows.Forms.Cursors]::Hand

$btnExit = New-Object System.Windows.Forms.Button
$btnExit.Location = New-Object System.Drawing.Point(335, 840)
$btnExit.Size = New-Object System.Drawing.Size(305, 42)
$btnExit.Text = "✖  EXIT CONSOLE"
$btnExit.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 9.5, [System.Drawing.FontStyle]::Bold)
$btnExit.BackColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
$btnExit.ForeColor = [System.Drawing.Color]::FromArgb(51, 65, 85)
$btnExit.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnExit.FlatAppearance.BorderSize = 0
$btnExit.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnExit.Add_Click({
    Save-AppConfig
    $form.Close()
})

$form.Controls.Add($btnRun)
$form.Controls.Add($btnExit)

# 6-column equal grid: x = 15, 120, 225, 330, 435, 540 | w = 99 | gap = 6 | total = 625
$gridY = 890
$gridH = 38
$gridW = 99
$gridGap = 6
$fontGridBtn = New-Object System.Drawing.Font("Segoe UI Emoji", 7.8, [System.Drawing.FontStyle]::Bold)

$btnReplaceFiles = New-Object System.Windows.Forms.Button
$btnReplaceFiles.Location = New-Object System.Drawing.Point((15 + 0*($gridW+$gridGap)), $gridY)
$btnReplaceFiles.Size = New-Object System.Drawing.Size($gridW, $gridH)
$btnReplaceFiles.Text = "📂 Replace"
$btnReplaceFiles.Font = $fontGridBtn
$btnReplaceFiles.BackColor = [System.Drawing.Color]::FromArgb(254, 243, 199)
$btnReplaceFiles.ForeColor = [System.Drawing.Color]::FromArgb(146, 64, 14)
$btnReplaceFiles.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnReplaceFiles.FlatAppearance.BorderSize = 1
$btnReplaceFiles.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(245, 158, 11)
$btnReplaceFiles.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnReplaceFiles.Add_Click({
    $destRoot = $txtPath.Text.Trim()
    if (-not (Test-Path $destRoot)) {
        [System.Windows.Forms.MessageBox]::Show("Target project folder does not exist!", "Path Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        return
    }

    $srcDialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $srcDialog.Description = "Select SOURCE Folder Containing Updated Files to Replace Into Project"
    if ($srcDialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }

    $srcRoot = $srcDialog.SelectedPath
    if ($srcRoot.TrimEnd('\') -ieq $destRoot.TrimEnd('\')) {
        [System.Windows.Forms.MessageBox]::Show("Source and Target folders cannot be the same!", "Invalid Selection", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
        return
    }

    $filesToCopy = @(Get-ChildItem -Path $srcRoot -File -Recurse -ErrorAction SilentlyContinue | Where-Object {
        $_.FullName -notmatch "\\(\.git|node_modules|\.next|dist|build)\\"
    })

    if ($filesToCopy.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show("No replaceable files found in selected source folder.", "No Files", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
        return
    }

    $confirmMsg = "Source: $srcRoot`r`nTarget: $destRoot`r`nFiles Found: $($filesToCopy.Count)`r`n`r`nAn automatic backup of existing files will be created before replacing.`r`nProceed?"
    $ans = [System.Windows.Forms.MessageBox]::Show($confirmMsg, "Confirm Bulk File Replace", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) {
        Append-Log "[WARNING] Bulk file replace cancelled by user.`r`n" "WARNING"
        Add-CommandHistory -TaskName "Bulk Replace Files" -Status "CANCELLED"
        return
    }

    $txtLogs.Clear()
    Set-ProgressState -Percent 5 -Status "Preparing backup"
    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $backupDir = Join-Path (Split-Path -Parent $destRoot) "_backup_${timestamp}"
    try {
        New-Item -ItemType Directory -Path $backupDir -Force -ErrorAction Stop | Out-Null
    } catch {
        Append-Log "[ERROR] Could not create backup directory. No files were replaced: $_`r`n" "ERROR"
        Add-CommandHistory -TaskName "Bulk Replace Files" -Status "FAILED"
        return
    }

    Append-Log "[INFO] Starting Bulk File Replace...`r`n" "INFO"
    Append-Log "[INFO] Backup Folder: $backupDir`r`n`r`n" "INFO"

    $replacedCount = 0
    $totalFiles = $filesToCopy.Count
    foreach ($f in $filesToCopy) {
        $relPath = $f.FullName.Substring($srcRoot.Length).TrimStart('\')
        $targetFile = Join-Path $destRoot $relPath

        try {
            if (Test-Path $targetFile) {
                $bakFile = Join-Path $backupDir $relPath
                $bakParent = Split-Path -Parent $bakFile
                if (-not (Test-Path $bakParent)) { New-Item -ItemType Directory -Path $bakParent -Force -ErrorAction Stop | Out-Null }
                Copy-Item -LiteralPath $targetFile -Destination $bakFile -Force -ErrorAction Stop
                if (-not (Test-Path $bakFile)) { throw "Backup verification failed for $relPath." }
            }

            $targetParent = Split-Path -Parent $targetFile
            if (-not (Test-Path $targetParent)) { New-Item -ItemType Directory -Path $targetParent -Force -ErrorAction Stop | Out-Null }
            Copy-Item -LiteralPath $f.FullName -Destination $targetFile -Force -ErrorAction Stop
            if (-not (Test-Path $targetFile)) { throw "Replacement verification failed for $relPath." }
        } catch {
            Append-Log "[ERROR] File replacement stopped at '$relPath': $_`r`nBackup folder: $backupDir`r`n" "ERROR"
            Add-CommandHistory -TaskName "Bulk Replace Files ($replacedCount files)" -Status "FAILED"
            return
        }
        $replacedCount++
        $pct = [int](($replacedCount / $totalFiles) * 100)
        Set-ProgressState -Percent $pct -Status "Replacing files ($replacedCount/$totalFiles)"
        Append-Log "[SUCCESS] Replaced: $relPath`r`n" "SUCCESS"
    }

    Update-ProjectDashboard
    Add-CommandHistory -TaskName "Bulk Replace Files ($replacedCount files)" -Status "SUCCESS"
    Append-Log "`r`n[SUCCESS] Total $replacedCount files replaced successfully! Backup saved at: $backupDir`r`n" "SUCCESS"
    [System.Windows.Forms.MessageBox]::Show("$replacedCount files successfully replaced!`r`nBackup saved in:`r`n$backupDir", "Done", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
})
$form.Controls.Add($btnReplaceFiles)

$btnSqlMaster = New-Object System.Windows.Forms.Button
$btnSqlMaster.Location = New-Object System.Drawing.Point((15 + 1*($gridW+$gridGap)), $gridY)
$btnSqlMaster.Size = New-Object System.Drawing.Size($gridW, $gridH)
$btnSqlMaster.Text = '🗄 SQL Master'
$btnSqlMaster.Font = $fontGridBtn
$btnSqlMaster.BackColor = [System.Drawing.Color]::FromArgb(219,234,254)
$btnSqlMaster.ForeColor = [System.Drawing.Color]::FromArgb(30,64,175)
$btnSqlMaster.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSqlMaster.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(147,197,253)
$btnSqlMaster.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnSqlMaster.Add_Click({ Show-SqlMasterRunner })
$form.Controls.Add($btnSqlMaster)

$btnVSCode = New-Object System.Windows.Forms.Button
$btnVSCode.Location = New-Object System.Drawing.Point((15 + 2*($gridW+$gridGap)), $gridY)
$btnVSCode.Size = New-Object System.Drawing.Size($gridW, $gridH)
$btnVSCode.Text = "💻 Editor"
$btnVSCode.Font = $fontGridBtn
$btnVSCode.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
$btnVSCode.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$btnVSCode.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnVSCode.FlatAppearance.BorderSize = 1
$btnVSCode.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
$btnVSCode.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnVSCode.Add_Click({
    $targetPath = $txtPath.Text.Trim()
    if (-not (Test-Path $targetPath)) {
        [System.Windows.Forms.MessageBox]::Show("Project directory path does not exist!", "Path Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        return
    }
    $codeCmd = Get-Command "code.cmd","code.exe","code" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($codeCmd) {
        Start-Process $codeCmd.Source -ArgumentList "`"$targetPath`""
        Append-Log "[SUCCESS] Opened in VS Code: $targetPath`r`n" "SUCCESS"
        Add-CommandHistory -TaskName "Open VS Code" -Status "SUCCESS"
    } else {
        [System.Windows.Forms.MessageBox]::Show("VS Code CLI ('code') not found!", "Editor Not Found", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
        Add-CommandHistory -TaskName "Open VS Code" -Status "FAILED"
    }
})
$form.Controls.Add($btnVSCode)

$btnOpenRepo = New-Object System.Windows.Forms.Button
$btnOpenRepo.Location = New-Object System.Drawing.Point((15 + 3*($gridW+$gridGap)), $gridY)
$btnOpenRepo.Size = New-Object System.Drawing.Size($gridW, $gridH)
$btnOpenRepo.Text = "🌐 Repo"
$btnOpenRepo.Font = $fontGridBtn
$btnOpenRepo.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
$btnOpenRepo.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$btnOpenRepo.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnOpenRepo.FlatAppearance.BorderSize = 1
$btnOpenRepo.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
$btnOpenRepo.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnOpenRepo.Add_Click({
    $url = $txtGitUrl.Text.Trim()
    if ($url -match "^https?://") {
        Start-Process ($url -replace '\.git$', '')
        Append-Log "[GITHUB] Opened repository in browser.`r`n" "GITHUB"
    } else {
        [System.Windows.Forms.MessageBox]::Show("Enter a valid GitHub URL!", "URL Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
    }
})
$form.Controls.Add($btnOpenRepo)

$btnOpenLocal = New-Object System.Windows.Forms.Button
$btnOpenLocal.Location = New-Object System.Drawing.Point((15 + 4*($gridW+$gridGap)), $gridY)
$btnOpenLocal.Size = New-Object System.Drawing.Size($gridW, $gridH)
$btnOpenLocal.Text = "⚡ Localhost"
$btnOpenLocal.Font = $fontGridBtn
$btnOpenLocal.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
$btnOpenLocal.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$btnOpenLocal.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnOpenLocal.FlatAppearance.BorderSize = 1
$btnOpenLocal.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
$btnOpenLocal.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnOpenLocal.Add_Click({
    $param = Get-UserInputClean
    $targetPath = $txtPath.Text.Trim()
    $candidatePorts = if ($param -match '^\d{2,5}$') {
        @([int]$param, 5000, 3000, 3001, 4173, 5173, 8080)
    } else {
        @(5000, 3000, 3001, 4173, 5173, 8080)
    }
    $activePort = $null

    foreach ($port in $candidatePorts) {
        $tcp = New-Object System.Net.Sockets.TcpClient
        try {
            $iar = $tcp.BeginConnect("127.0.0.1", $port, $null, $null)
            if ($iar.AsyncWaitHandle.WaitOne(200, $false) -and $tcp.Connected) {
                $activePort = $port
                $tcp.EndConnect($iar)
                break
            }
        } catch {
        } finally {
            $tcp.Close()
        }
        [System.Windows.Forms.Application]::DoEvents()
    }

    if (-not $activePort) {
        $pyCmd = Get-Command "python.exe","python","py.exe","py" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($pyCmd -and (Test-Path $targetPath)) {
            $fallbackPort = if ($param -match '^\d{2,5}$') { [int]$param } else { 5000 }
            Append-Log "[BUILD] Starting Python HTTP server on port $fallbackPort in '$targetPath'...`r`n" "BUILD"
            Start-Process $pyCmd.Source -ArgumentList "-m", "http.server", "$fallbackPort", "--bind", "127.0.0.1" -WorkingDirectory $targetPath
            for ($i = 0; $i -lt 5; $i++) {
                Start-Sleep -Milliseconds 150
                [System.Windows.Forms.Application]::DoEvents()
            }
            $activePort = $fallbackPort
        } else {
            $activePort = if ($param -match '^\d{2,5}$') { [int]$param } else { 5000 }
            Append-Log "[BUILD] Python or target folder not found; opening http://127.0.0.1:$activePort`r`n" "WARNING"
        }
    } else {
        Append-Log "[BUILD] Active localhost detected on port $activePort -> Opening http://127.0.0.1:$activePort`r`n" "BUILD"
    }

    Start-Process "http://127.0.0.1:$activePort"
})
$form.Controls.Add($btnOpenLocal)

$btnHealthCheck = New-Object System.Windows.Forms.Button
$btnHealthCheck.Location = New-Object System.Drawing.Point((15 + 5*($gridW+$gridGap)), $gridY)
$btnHealthCheck.Size = New-Object System.Drawing.Size($gridW, $gridH)
$btnHealthCheck.Text = "🩺 Health"
$btnHealthCheck.Font = $fontGridBtn
$btnHealthCheck.BackColor = [System.Drawing.Color]::FromArgb(220, 252, 231)
$btnHealthCheck.ForeColor = [System.Drawing.Color]::FromArgb(22, 101, 52)
$btnHealthCheck.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnHealthCheck.FlatAppearance.BorderSize = 1
$btnHealthCheck.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(134, 239, 172)
$btnHealthCheck.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnHealthCheck.Add_Click({
    $targetPath = $txtPath.Text.Trim()
    if (-not (Test-Path $targetPath)) {
        [System.Windows.Forms.MessageBox]::Show("Project directory path does not exist!", "Path Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        return
    }
    if (-not (Test-Path (Join-Path $targetPath ".git"))) {
        [System.Windows.Forms.MessageBox]::Show("Selected folder is not a Git repository!", "Git Repo Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
        return
    }
    Ensure-GitSafeDirectory -RepoPath $targetPath

    Set-Location $targetPath
    $txtLogs.Clear()
    $btnHealthCheck.Enabled = $false
    $btnRun.Enabled = $false
    $overallOk = $true

    try {
        Append-Log "[GIT] Running Repository Health Check on: $targetPath`r`n===================================================`r`n" "GIT"

        Set-ProgressState -Percent 20 -Status "Health Check: git status"
        if ((Invoke-GitArgs -Arguments @("status") -Label "1/4 Checking git status...") -ne 0) { $overallOk = $false }

        Set-ProgressState -Percent 45 -Status "Health Check: git remote -v"
        if ((Invoke-GitArgs -Arguments @("remote", "-v") -Label "2/4 Checking git remote -v...") -ne 0) { $overallOk = $false }

        Set-ProgressState -Percent 70 -Status "Health Check: git branch -vv"
        if ((Invoke-GitArgs -Arguments @("branch", "-vv") -Label "3/4 Checking git branch -vv...") -ne 0) { $overallOk = $false }

        Set-ProgressState -Percent 95 -Status "Health Check: git fsck"
        if ((Invoke-GitArgs -Arguments @("fsck", "--full") -Label "4/4 Verifying object database integrity (git fsck)...") -ne 0) { $overallOk = $false }

        Set-ProgressState -Percent 100 -Status "Health Check Complete"
        if ($overallOk) {
            Append-Log "`r`n[SUCCESS] Repository Health Check Passed.`r`n" "SUCCESS"
            Add-CommandHistory -TaskName "Health Check" -Status "SUCCESS"
        } else {
            Append-Log "`r`n[WARNING] Health Check completed with warnings or errors.`r`n" "WARNING"
            Add-CommandHistory -TaskName "Health Check" -Status "WARNING"
        }
    } finally {
        Update-ProjectDashboard
        $btnHealthCheck.Enabled = $true
        $btnRun.Enabled = $true
    }
})
$form.Controls.Add($btnHealthCheck)

$btnOpenFolder = New-Object System.Windows.Forms.Button
$btnOpenFolder.Location = New-Object System.Drawing.Point(15, 935)
$btnOpenFolder.Size = New-Object System.Drawing.Size(625, 32)
$btnOpenFolder.Text = "📁 Open Active Project Folder in File Explorer"
$btnOpenFolder.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 8.5, [System.Drawing.FontStyle]::Bold)
$btnOpenFolder.BackColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
$btnOpenFolder.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
$btnOpenFolder.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnOpenFolder.FlatAppearance.BorderSize = 1
$btnOpenFolder.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(148, 163, 184)
$btnOpenFolder.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnOpenFolder.Add_Click({
    $p = $txtPath.Text.Trim()
    if (Test-Path $p) {
        Start-Process "explorer.exe" -ArgumentList "`"$p`""
    } else {
        [System.Windows.Forms.MessageBox]::Show("Folder does not exist: $p", "Path Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
    }
})
$form.Controls.Add($btnOpenFolder)

# ==============================================================================
# SECTION 12A: SUPABASE SQL MASTER, EDGE FUNCTIONS & SECRETS RUNNER
# ==============================================================================
$global:SqlVerifyQuery = @"
select table_name, grantee,
       string_agg(privilege_type, ', ' order by privilege_type) as privileges
from information_schema.role_table_grants
where table_schema = 'public'
  and table_name in ('attendance_breaks', 'attendance_photos', 'attendance_site_visits')
  and grantee in ('authenticated', 'service_role', 'anon')
group by table_name, grantee
order by table_name, grantee;
"@

function Write-SqlMasterLog {
    param([string]$Message, [string]$LogFile, [string]$Level = 'INFO')
    $line = '[{0}] [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Append-Log ($line + "`r`n") $(if ($Level -eq 'ERROR') { 'ERROR' } elseif ($Level -eq 'SUCCESS') { 'SUCCESS' } else { 'INFO' })
    if ($LogFile) { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 }
}

function Get-ProfileDatabaseUrlStorePath {
    param([string]$ProfileId)
    $parsedProfileId = [guid]::Empty
    if (-not [guid]::TryParse($ProfileId, [ref]$parsedProfileId)) {
        throw "Cannot create a profile database URL path for invalid ProfileId."
    }
    $localAppDataRoot = [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData)
    if ([string]::IsNullOrWhiteSpace($localAppDataRoot)) { throw "Local AppData folder could not be resolved." }
    $storeDirectory = Join-Path (Join-Path $localAppDataRoot 'AttendancePro') 'DevOpsMasterConsole\database-urls'
    return (Join-Path $storeDirectory ($parsedProfileId.ToString('N') + '.dpapi'))
}

function Get-ProfileDatabaseUrl {
    param([string]$ProfileId)
    $storePath = Get-ProfileDatabaseUrlStorePath -ProfileId $ProfileId
    if (-not (Test-Path -LiteralPath $storePath -PathType Leaf)) { return "" }
    $secureUrl = $null
    $urlPointer = [IntPtr]::Zero
    try {
        $encryptedUrl = [System.IO.File]::ReadAllText($storePath, [System.Text.Encoding]::ASCII).Trim()
        if ([string]::IsNullOrWhiteSpace($encryptedUrl)) { return "" }
        $secureUrl = ConvertTo-SecureString -String $encryptedUrl -ErrorAction Stop
        $urlPointer = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureUrl)
        return [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($urlPointer)
    } finally {
        if ($urlPointer -ne [IntPtr]::Zero) {
            [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($urlPointer)
        }
        if ($secureUrl) { $secureUrl.Dispose() }
    }
}

function Save-ProfileDatabaseUrl {
    param([string]$ProfileId, [string]$DatabaseUrl)
    if ([string]::IsNullOrWhiteSpace($DatabaseUrl)) { throw "Database URL cannot be empty." }
    $storePath = Get-ProfileDatabaseUrlStorePath -ProfileId $ProfileId
    $storeDirectory = Split-Path -Parent $storePath
    if (-not (Test-Path -LiteralPath $storeDirectory -PathType Container)) {
        New-Item -ItemType Directory -Path $storeDirectory -Force -ErrorAction Stop | Out-Null
    }
    $secureUrl = $null
    try {
        $secureUrl = ConvertTo-SecureString -String $DatabaseUrl -AsPlainText -Force
        $encryptedUrl = ConvertFrom-SecureString -SecureString $secureUrl -ErrorAction Stop
        [System.IO.File]::WriteAllText($storePath, $encryptedUrl, [System.Text.Encoding]::ASCII)
    } finally {
        if ($secureUrl) { $secureUrl.Dispose() }
    }
}

function Invoke-SqlMasterPsql {
    param(
        [string]$FilePath,
        [string]$ConnectionString,
        [string]$Label,
        [string]$LogFile,
        [bool]$DryRunMode = $false,
        [bool]$ForceMode = $false
    )
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) { throw "SQL file not found: $FilePath" }
    if ($DryRunMode) {
        Write-SqlMasterLog "DRY-RUN: $Label ($FilePath)" $LogFile 'INFO'
        return $true
    }
    if (-not $ForceMode) {
        $answer = [System.Windows.Forms.MessageBox]::Show("Execute SQL file?`r`n`r`n$Label`r`n`r`nDatabase changes may be irreversible. Ensure you have a current backup.", 'Confirm SQL Execution', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) {
            Write-SqlMasterLog "SKIPPED by user: $Label" $LogFile 'INFO'
            return $false
        }
    }
    $psqlCmd = Get-Command psql -ErrorAction SilentlyContinue
    if (-not $psqlCmd) { throw "psql is not installed or not available in PATH. Install PostgreSQL client or use Supabase SQL Editor." }
    Write-SqlMasterLog "Starting: $Label" $LogFile 'INFO'
    $output = @(& $psqlCmd.Source $ConnectionString -v ON_ERROR_STOP=1 -f $FilePath 2>&1)
    $exitCode = $LASTEXITCODE
    foreach ($item in $output) {
        $line = [string]$item
        if ($LogFile) { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 }
        Append-Log ($line + "`r`n") $(if ($exitCode -eq 0) { 'INFO' } else { 'ERROR' })
    }
    if ($exitCode -ne 0) {
        Write-SqlMasterLog "FAILED: $Label (psql exit code $exitCode)" $LogFile 'ERROR'
        throw "psql failed on '$Label' (exit code $exitCode). See SQL log: $LogFile"
    }
    Write-SqlMasterLog "SUCCESS: $Label" $LogFile 'SUCCESS'
    return $true
}

function Get-PostgresBackupConnectionInfo {
    param([string]$ConnectionString)
    if ([string]::IsNullOrWhiteSpace($ConnectionString)) { throw 'Database URL is required for a database backup.' }

    $parsedUri = $null
    if (-not [System.Uri]::TryCreate($ConnectionString.Trim(), [System.UriKind]::Absolute, [ref]$parsedUri)) {
        throw 'Database URL is not a valid PostgreSQL URI. Use the PostgreSQL URI format from Supabase.'
    }
    if ($parsedUri.Scheme -notin @('postgres', 'postgresql') -or
        [string]::IsNullOrWhiteSpace($parsedUri.Host) -or
        [string]::IsNullOrWhiteSpace($parsedUri.AbsolutePath.Trim('/')) -or
        -not [string]::IsNullOrWhiteSpace($parsedUri.Fragment)) {
        throw 'Database URL must be a PostgreSQL URI with a host and database name, and no fragment.'
    }

    $userInfo = $parsedUri.UserInfo
    if ([string]::IsNullOrWhiteSpace($userInfo)) { throw 'Database URL must include the PostgreSQL username.' }
    $separator = $userInfo.IndexOf(':')
    if ($separator -lt 0) {
        $username = $userInfo
        $password = ''
    } else {
        $username = $userInfo.Substring(0, $separator)
        $password = [System.Uri]::UnescapeDataString($userInfo.Substring($separator + 1))
    }
    if ([string]::IsNullOrWhiteSpace($username)) { throw 'Database URL must include the PostgreSQL username.' }

    $safeUriBuilder = New-Object System.UriBuilder($parsedUri)
    $safeUriBuilder.Password = ''
    $safeConnectionString = $safeUriBuilder.Uri.AbsoluteUri
    $safeUri = [System.Uri]$safeConnectionString
    if ($safeUri.UserInfo.Contains(':')) { throw 'Could not remove the password from the backup connection arguments.' }

    return [PSCustomObject]@{
        SafeConnectionString = $safeConnectionString
        Password = $password
        Host = $parsedUri.Host
        Port = $parsedUri.Port
        DatabaseName = [System.Uri]::UnescapeDataString($parsedUri.AbsolutePath.Trim('/'))
    }
}

function Protect-PostgresDiagnostic {
    param(
        [string]$Text,
        [string]$DatabaseUrl,
        $ConnectionInfo
    )
    $diagnostic = ([string]$Text).Trim()
    if ($DatabaseUrl) { $diagnostic = $diagnostic.Replace($DatabaseUrl.Trim(), '[DATABASE URL REDACTED]') }
    if ($ConnectionInfo -and $ConnectionInfo.SafeConnectionString) {
        $diagnostic = $diagnostic.Replace($ConnectionInfo.SafeConnectionString, '[DATABASE CONNECTION REDACTED]')
    }
    if ($ConnectionInfo -and -not [string]::IsNullOrEmpty($ConnectionInfo.Password)) {
        if ($ConnectionInfo.Password.Length -ge 3) {
            $diagnostic = $diagnostic.Replace($ConnectionInfo.Password, '[PASSWORD REDACTED]')
        }
        $encodedPassword = [System.Uri]::EscapeDataString($ConnectionInfo.Password)
        if ($encodedPassword.Length -ge 3 -and $encodedPassword -ne $ConnectionInfo.Password) {
            $diagnostic = $diagnostic.Replace($encodedPassword, '[PASSWORD REDACTED]')
        }
    }
    if ($diagnostic.Length -gt 2000) { $diagnostic = $diagnostic.Substring(0, 2000) }
    return $diagnostic
}

function Invoke-PostgresClientProcess {
    param(
        [string]$ExecutablePath,
        [string]$Arguments,
        [string]$Password,
        [string]$WorkingDirectory = ''
    )
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $ExecutablePath
    $startInfo.Arguments = $Arguments
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $startInfo.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $startInfo.CreateNoWindow = $true
    $startInfo.EnvironmentVariables['PGPASSWORD'] = $Password
    $startInfo.EnvironmentVariables['PGCLIENTENCODING'] = 'UTF8'
    if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $startInfo.WorkingDirectory = $WorkingDirectory
    }

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        [void]$process.Start()
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        return [PSCustomObject]@{
            ExitCode = [int]$process.ExitCode
            Stdout = $stdoutTask.GetAwaiter().GetResult()
            Stderr = $stderrTask.GetAwaiter().GetResult()
        }
    } finally {
        $process.Dispose()
    }
}

function Test-PostgresBackupArchive {
    param([string]$ArchivePath)
    $pgRestoreCmd = Get-Command pg_restore -ErrorAction SilentlyContinue
    if (-not $pgRestoreCmd) { throw 'pg_restore not found in PATH. Install PostgreSQL command-line tools to verify or import a backup.' }
    if (-not (Test-Path -LiteralPath $ArchivePath -PathType Leaf)) { throw "Backup archive not found: $ArchivePath" }

    $restoreStartInfo = New-Object System.Diagnostics.ProcessStartInfo
    $restoreStartInfo.FileName = $pgRestoreCmd.Source
    $restoreStartInfo.Arguments = '--list "' + [System.IO.Path]::GetFullPath($ArchivePath) + '"'
    $restoreStartInfo.UseShellExecute = $false
    $restoreStartInfo.RedirectStandardOutput = $true
    $restoreStartInfo.RedirectStandardError = $true
    $restoreStartInfo.CreateNoWindow = $true
    $restoreProcess = New-Object System.Diagnostics.Process
    $restoreProcess.StartInfo = $restoreStartInfo
    [void]$restoreProcess.Start()
    $stdoutTask = $restoreProcess.StandardOutput.ReadToEndAsync()
    $stderrTask = $restoreProcess.StandardError.ReadToEndAsync()
    $restoreProcess.WaitForExit()
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    $exitCode = $restoreProcess.ExitCode
    $restoreProcess.Dispose()
    if ($exitCode -ne 0) {
        $diagnostic = (($stdout + "`r`n" + $stderr).Trim())
        if ($diagnostic.Length -gt 2000) { $diagnostic = $diagnostic.Substring(0, 2000) }
        throw "Backup archive verification failed (pg_restore exit code $exitCode). $diagnostic"
    }
    if ([string]::IsNullOrWhiteSpace($stdout)) { throw 'pg_restore did not return an archive listing; backup verification failed.' }
    return [PSCustomObject]@{
        Path = [System.IO.Path]::GetFullPath($ArchivePath)
        Listing = $stdout
    }
}

function Invoke-PostgresDatabaseBackup {
    param(
        [string]$ConnectionString,
        [string]$DestinationPath,
        [string]$ProjectRoot
    )
    $pgDumpCmd = Get-Command pg_dump -ErrorAction SilentlyContinue
    if (-not $pgDumpCmd) { throw 'pg_dump not found in PATH. Install PostgreSQL command-line tools before creating a database backup.' }

    $connectionInfo = Get-PostgresBackupConnectionInfo -ConnectionString $ConnectionString
    $fullDestination = [System.IO.Path]::GetFullPath($DestinationPath)
    $fullProjectRoot = [System.IO.Path]::GetFullPath($ProjectRoot).TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
    $projectPrefix = $fullProjectRoot + [System.IO.Path]::DirectorySeparatorChar
    if ($fullDestination.StartsWith($projectPrefix, [System.StringComparison]::OrdinalIgnoreCase) -or
        $fullDestination.Equals($fullProjectRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw 'Choose a backup location outside the project/repository folder so the dump cannot be committed accidentally.'
    }
    $destinationDirectory = Split-Path -Parent $fullDestination
    if (-not (Test-Path -LiteralPath $destinationDirectory -PathType Container)) {
        throw "Backup destination folder does not exist: $destinationDirectory"
    }

    $stageName = '.{0}.{1}.partial.dump' -f [System.IO.Path]::GetFileNameWithoutExtension($fullDestination), [guid]::NewGuid().ToString('N')
    $stagingPath = Join-Path $destinationDirectory $stageName
    try {
        $dumpStartInfo = New-Object System.Diagnostics.ProcessStartInfo
        $dumpStartInfo.FileName = $pgDumpCmd.Source
        $dumpStartInfo.Arguments = '--format=custom --no-owner --no-acl --no-password --file "' + $stagingPath + '" --dbname "' + $connectionInfo.SafeConnectionString + '"'
        $dumpStartInfo.UseShellExecute = $false
        $dumpStartInfo.RedirectStandardOutput = $true
        $dumpStartInfo.RedirectStandardError = $true
        $dumpStartInfo.CreateNoWindow = $true
        $dumpStartInfo.EnvironmentVariables['PGPASSWORD'] = $connectionInfo.Password

        $dumpProcess = New-Object System.Diagnostics.Process
        $dumpProcess.StartInfo = $dumpStartInfo
        [void]$dumpProcess.Start()
        $dumpStdoutTask = $dumpProcess.StandardOutput.ReadToEndAsync()
        $dumpStderrTask = $dumpProcess.StandardError.ReadToEndAsync()
        $dumpProcess.WaitForExit()
        $dumpStdout = $dumpStdoutTask.GetAwaiter().GetResult()
        $dumpStderr = $dumpStderrTask.GetAwaiter().GetResult()
        $dumpExitCode = $dumpProcess.ExitCode
        $dumpProcess.Dispose()

        if ($dumpExitCode -ne 0) {
            $diagnostic = (($dumpStdout + "`r`n" + $dumpStderr).Trim())
            if ($ConnectionString) { $diagnostic = $diagnostic.Replace($ConnectionString.Trim(), '[DATABASE URL REDACTED]') }
            if ($connectionInfo.SafeConnectionString) { $diagnostic = $diagnostic.Replace($connectionInfo.SafeConnectionString, '[DATABASE CONNECTION REDACTED]') }
            if (-not [string]::IsNullOrEmpty($connectionInfo.Password)) {
                $diagnostic = $diagnostic.Replace($connectionInfo.Password, '[PASSWORD REDACTED]')
                $encodedPassword = [System.Uri]::EscapeDataString($connectionInfo.Password)
                if ($encodedPassword -ne $connectionInfo.Password) {
                    $diagnostic = $diagnostic.Replace($encodedPassword, '[PASSWORD REDACTED]')
                }
            }
            if ($diagnostic.Length -gt 2000) { $diagnostic = $diagnostic.Substring(0, 2000) }
            throw "pg_dump failed (exit code $dumpExitCode). $diagnostic"
        }
        if (-not (Test-Path -LiteralPath $stagingPath -PathType Leaf) -or (Get-Item -LiteralPath $stagingPath).Length -le 0) {
            throw 'pg_dump returned success but did not create a non-empty backup archive.'
        }

        [void](Test-PostgresBackupArchive -ArchivePath $stagingPath)

        Move-Item -LiteralPath $stagingPath -Destination $fullDestination -Force -ErrorAction Stop
        $backupFile = Get-Item -LiteralPath $fullDestination -ErrorAction Stop
        return [PSCustomObject]@{
            Path = $backupFile.FullName
            SizeBytes = [long]$backupFile.Length
            Host = $connectionInfo.Host
            Port = $connectionInfo.Port
            DatabaseName = $connectionInfo.DatabaseName
        }
    } finally {
        if (Test-Path -LiteralPath $stagingPath -PathType Leaf) {
            try {
                Remove-Item -LiteralPath $stagingPath -Force -ErrorAction Stop
            } catch {
                Append-Log "[WARNING] An incomplete PostgreSQL backup could not be removed. Securely delete this partial file: $stagingPath`r`n" 'WARNING'
            }
        }
    }
}

function Invoke-PostgresPublicDataImport {
    param(
        [string]$ConnectionString,
        [string]$ArchivePath
    )
    $pgRestoreCmd = Get-Command pg_restore -ErrorAction SilentlyContinue
    if (-not $pgRestoreCmd) { throw 'pg_restore not found in PATH. Install PostgreSQL command-line tools before importing a backup.' }
    $connectionInfo = Get-PostgresBackupConnectionInfo -ConnectionString $ConnectionString
    $archive = Test-PostgresBackupArchive -ArchivePath $ArchivePath
    if ($archive.Listing -notmatch '(?im)\bpublic\b') {
        throw 'The archive does not list the public schema; no data was imported.'
    }

    $restoreStartInfo = New-Object System.Diagnostics.ProcessStartInfo
    $restoreStartInfo.FileName = $pgRestoreCmd.Source
    $restoreStartInfo.Arguments = '--data-only --schema=public --no-blobs --no-owner --no-acl --no-password --exit-on-error --single-transaction --dbname "' + $connectionInfo.SafeConnectionString + '" "' + $archive.Path + '"'
    $restoreStartInfo.UseShellExecute = $false
    $restoreStartInfo.RedirectStandardOutput = $true
    $restoreStartInfo.RedirectStandardError = $true
    $restoreStartInfo.CreateNoWindow = $true
    $restoreStartInfo.EnvironmentVariables['PGPASSWORD'] = $connectionInfo.Password

    $restoreProcess = New-Object System.Diagnostics.Process
    $restoreProcess.StartInfo = $restoreStartInfo
    [void]$restoreProcess.Start()
    $stdoutTask = $restoreProcess.StandardOutput.ReadToEndAsync()
    $stderrTask = $restoreProcess.StandardError.ReadToEndAsync()
    $restoreProcess.WaitForExit()
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    $exitCode = $restoreProcess.ExitCode
    $restoreProcess.Dispose()
    if ($exitCode -ne 0) {
        $diagnostic = (($stdout + "`r`n" + $stderr).Trim())
        if ($diagnostic) { $diagnostic = $diagnostic.Replace($ConnectionString.Trim(), '[DATABASE URL REDACTED]') }
        if ($diagnostic) { $diagnostic = $diagnostic.Replace($connectionInfo.SafeConnectionString, '[DATABASE CONNECTION REDACTED]') }
        if (-not [string]::IsNullOrEmpty($connectionInfo.Password)) {
            $diagnostic = $diagnostic.Replace($connectionInfo.Password, '[PASSWORD REDACTED]')
            $encodedPassword = [System.Uri]::EscapeDataString($connectionInfo.Password)
            if ($encodedPassword -ne $connectionInfo.Password) {
                $diagnostic = $diagnostic.Replace($encodedPassword, '[PASSWORD REDACTED]')
            }
        }
        if ($diagnostic.Length -gt 2000) { $diagnostic = $diagnostic.Substring(0, 2000) }
        throw "Public-data import failed and was rolled back (pg_restore exit code $exitCode). $diagnostic"
    }
    return [PSCustomObject]@{
        ArchivePath = $archive.Path
        Host = $connectionInfo.Host
        Port = $connectionInfo.Port
        DatabaseName = $connectionInfo.DatabaseName
    }
}

function Show-SqlMasterDatabaseBackup {
    param(
        $Owner,
        [string]$ConnectionString,
        [string]$ProjectRoot,
        [string]$ProfileName,
        [string]$ProjectRef,
        [string]$LogFile,
        [bool]$ShowSuccessDialog = $true,
        [string]$DoNotOverwritePath = ''
    )
    $connectionInfo = Get-PostgresBackupConnectionInfo -ConnectionString $ConnectionString
    $documentsPath = [System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::MyDocuments)
    if (-not (Test-Path -LiteralPath $documentsPath -PathType Container)) {
        $documentsPath = [System.IO.Path]::GetTempPath()
    }

    $saveDialog = New-Object System.Windows.Forms.SaveFileDialog
    $saveDialog.Title = 'Save PostgreSQL Database Backup'
    $saveDialog.Filter = 'PostgreSQL custom backup (*.dump)|*.dump'
    $saveDialog.DefaultExt = 'dump'
    $saveDialog.AddExtension = $true
    $saveDialog.OverwritePrompt = $true
    $saveDialog.InitialDirectory = $documentsPath
    $saveDialog.FileName = 'attendancepro-db-backup-{0}.dump' -f (Get-Date -Format 'yyyyMMdd-HHmmss')
    try {
        if ($Owner) {
            if ($saveDialog.ShowDialog($Owner) -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        } elseif ($saveDialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
            return $null
        }

        $fullDestination = [System.IO.Path]::GetFullPath($saveDialog.FileName)
        if (-not [string]::IsNullOrWhiteSpace($DoNotOverwritePath) -and
            $fullDestination.Equals([System.IO.Path]::GetFullPath($DoNotOverwritePath), [System.StringComparison]::OrdinalIgnoreCase)) {
            throw 'Choose a different destination for the target backup; do not overwrite the archive you plan to import.'
        }
        $targetProfile = if ($ProfileName) { $ProfileName } else { 'No Profile' }
        $targetRef = if ($ProjectRef) { $ProjectRef } else { 'Project Ref not set' }
        $confirmationText = @"
Create and verify a database backup before proceeding?

Profile: $targetProfile
Project Ref: $targetRef
Database: $($connectionInfo.Host):$($connectionInfo.Port)/$($connectionInfo.DatabaseName)
Backup file: $fullDestination

The custom-format dump contains sensitive database data. Store it securely outside the repository. This does not back up Supabase Storage files, Edge Function deployments, or project secrets/settings.
"@
        $confirm = [System.Windows.Forms.MessageBox]::Show(
            $confirmationText,
            'Confirm Database Backup',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { return $null }

        $backupResult = Invoke-PostgresDatabaseBackup -ConnectionString $ConnectionString -DestinationPath $fullDestination -ProjectRoot $ProjectRoot
        Write-SqlMasterLog "Verified PostgreSQL database backup created: $($backupResult.Path) ($($backupResult.SizeBytes) bytes)." $LogFile 'SUCCESS'
        if ($ShowSuccessDialog) {
            [System.Windows.Forms.MessageBox]::Show(
                "Database dump created and verified with pg_restore.`r`n`r`nFile: $($backupResult.Path)`r`nSize: $($backupResult.SizeBytes) bytes`r`n`r`nThis is a database backup, not a full Supabase project backup.",
                'Database Backup Complete',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Information
            ) | Out-Null
        }
        return $backupResult
    } finally {
        $saveDialog.Dispose()
    }
}

function Show-SqlMasterDatabaseImport {
    param(
        $Owner,
        [string]$ConnectionString,
        [string]$ProjectRoot,
        [string]$ProfileName,
        [string]$ProjectRef,
        [string]$LogFile
    )
    $connectionInfo = Get-PostgresBackupConnectionInfo -ConnectionString $ConnectionString
    $openDialog = New-Object System.Windows.Forms.OpenFileDialog
    $openDialog.Title = 'Select PostgreSQL Backup to Import'
    $openDialog.Filter = 'PostgreSQL custom backup (*.dump;*.backup;*.custom)|*.dump;*.backup;*.custom|All Files (*.*)|*.*'
    $openDialog.CheckFileExists = $true
    try {
        if ($Owner) {
            if ($openDialog.ShowDialog($Owner) -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        } elseif ($openDialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
            return $null
        }

        $archive = Test-PostgresBackupArchive -ArchivePath $openDialog.FileName
        if ($archive.Listing -notmatch '(?im)^\s*\d+;\s+\d+\s+\d+\s+SCHEMA\s+-\s+public(?:\s|$)') {
            throw 'Selected archive has no public schema entry; public application data import is not available.'
        }
        $targetProfile = if ($ProfileName) { $ProfileName } else { 'No Profile' }
        $targetRef = if ($ProjectRef) { $ProjectRef } else { 'Project Ref not set' }
        $confirmationText = @"
Import public-schema data from this backup?

Backup archive: $($archive.Path)
Target profile: $targetProfile
Target Project Ref: $targetRef
Target database: $($connectionInfo.Host):$($connectionInfo.Port)/$($connectionInfo.DatabaseName)

Only public-schema table data is imported; schema is not changed and existing rows are not cleared. Table data runs in one transaction and rolls back on error. PostgreSQL sequence counters in a dump may still advance. The target must have compatible migrations/schema. Auth users, Storage files, functions, secrets, and project settings are not imported.
"@
        $confirm = [System.Windows.Forms.MessageBox]::Show(
            $confirmationText,
            'Confirm Public Data Import',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { return $null }

        $targetBackup = Show-SqlMasterDatabaseBackup -Owner $Owner `
            -ConnectionString $ConnectionString `
            -ProjectRoot $ProjectRoot `
            -ProfileName $ProfileName `
            -ProjectRef $ProjectRef `
            -LogFile $LogFile `
            -ShowSuccessDialog $false `
            -DoNotOverwritePath $archive.Path
        if ($null -eq $targetBackup) { return $null }

        $finalConfirmText = @"
The target database backup is verified:
$($targetBackup.Path)

Import public data from:
$($archive.Path)

Into:
$($connectionInfo.Host):$($connectionInfo.Port)/$($connectionInfo.DatabaseName)

Continue? Existing conflicting rows may cause the import to roll back. This import does not delete or merge existing data.
"@
        $finalConfirm = [System.Windows.Forms.MessageBox]::Show(
            $finalConfirmText,
            'Final Import Confirmation',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($finalConfirm -ne [System.Windows.Forms.DialogResult]::Yes) { return $null }

        $importResult = Invoke-PostgresPublicDataImport -ConnectionString $ConnectionString -ArchivePath $archive.Path
        Write-SqlMasterLog "Public data imported from verified archive $($importResult.ArchivePath) into $($importResult.Host):$($importResult.Port)/$($importResult.DatabaseName). Target backup: $($targetBackup.Path)" $LogFile 'SUCCESS'
        [System.Windows.Forms.MessageBox]::Show(
            "Public-schema data import completed in one transaction.`r`n`r`nTarget backup: $($targetBackup.Path)`r`nSource archive: $($importResult.ArchivePath)`r`n`r`nReview application behavior and RLS policies before using the target.",
            'Database Import Complete',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
        return [PSCustomObject]@{
            ArchivePath = $importResult.ArchivePath
            Host = $importResult.Host
            Port = $importResult.Port
            DatabaseName = $importResult.DatabaseName
            TargetBackupPath = $targetBackup.Path
        }
    } finally {
        $openDialog.Dispose()
    }
}

function Invoke-PostgresPublicSchemaReset {
    param(
        [string]$ConnectionString,
        [string]$LogFile
    )
    $psqlCmd = Get-Command psql -ErrorAction SilentlyContinue
    if (-not $psqlCmd) { throw 'psql not found in PATH. Install PostgreSQL command-line tools before resetting the public schema.' }
    $connectionInfo = Get-PostgresBackupConnectionInfo -ConnectionString $ConnectionString
    $resetSql = 'BEGIN; DROP SCHEMA IF EXISTS public CASCADE; CREATE SCHEMA public; GRANT ALL ON SCHEMA public TO postgres; GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role; TRUNCATE TABLE supabase_migrations.schema_migrations; COMMIT;'
    $arguments = '-X -q --no-password -v ON_ERROR_STOP=1 --dbname "' + $connectionInfo.SafeConnectionString + '" --command "' + $resetSql + '"'
    $result = Invoke-PostgresClientProcess -ExecutablePath $psqlCmd.Source -Arguments $arguments -Password $connectionInfo.Password
    if ($result.ExitCode -ne 0) {
        $diagnostic = Protect-PostgresDiagnostic -Text ($result.Stdout + "`r`n" + $result.Stderr) -DatabaseUrl $ConnectionString -ConnectionInfo $connectionInfo
        throw "Fresh public-schema reset failed; its transaction was rolled back (psql exit code $($result.ExitCode)). $diagnostic"
    }
    Write-SqlMasterLog "Fresh public-schema reset completed for $($connectionInfo.Host):$($connectionInfo.Port)/$($connectionInfo.DatabaseName)." $LogFile 'SUCCESS'
    return [PSCustomObject]@{
        Host = $connectionInfo.Host
        Port = $connectionInfo.Port
        DatabaseName = $connectionInfo.DatabaseName
    }
}

function Confirm-SqlMasterPublicSchemaReset {
    param(
        $Owner,
        [string]$BackupPath,
        $ConnectionInfo,
        [string]$ProfileName,
        [string]$ProjectRef
    )
    $targetProfile = if ($ProfileName) { $ProfileName } else { 'No Profile' }
    $targetProjectRef = if ($ProjectRef) { $ProjectRef } else { 'Not set' }
    $confirmForm = New-Object System.Windows.Forms.Form
    $confirmForm.Text = 'Confirm Fresh Database Reset'
    $confirmForm.StartPosition = 'CenterParent'
    $confirmForm.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $confirmForm.MaximizeBox = $false
    $confirmForm.MinimizeBox = $false
    $confirmForm.ShowInTaskbar = $false
    $confirmForm.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $confirmForm.ClientSize = New-Object System.Drawing.Size(560, 292)
    $confirmForm.Font = New-Object System.Drawing.Font('Segoe UI', 9)

    $warningLabel = New-Object System.Windows.Forms.Label
    $warningLabel.Location = New-Object System.Drawing.Point(16, 14)
    $warningLabel.Size = New-Object System.Drawing.Size(528, 158)
    $warningLabel.AutoSize = $false
    $warningLabel.Text = @"
IRREVERSIBLE: This will drop every object and all data in public, then clear Supabase migration history.

Profile: $targetProfile
Project Ref: $targetProjectRef
Database: $($ConnectionInfo.Host):$($ConnectionInfo.Port)/$($ConnectionInfo.DatabaseName)
Verified backup: $BackupPath

After reset, reapply all timestamped migrations. Auth/Storage schemas are not explicitly dropped, but CASCADE may remove dependent objects. This action does not restore project settings, functions, secrets, or Storage files.
"@
    $confirmForm.Controls.Add($warningLabel)

    $instructionLabel = New-Object System.Windows.Forms.Label
    $instructionLabel.Text = 'Type RESET PUBLIC SCHEMA exactly to enable the reset:'
    $instructionLabel.Location = New-Object System.Drawing.Point(16, 178)
    $instructionLabel.Size = New-Object System.Drawing.Size(528, 22)
    $confirmForm.Controls.Add($instructionLabel)

    $confirmTextBox = New-Object System.Windows.Forms.TextBox
    $confirmTextBox.Location = New-Object System.Drawing.Point(16, 204)
    $confirmTextBox.Size = New-Object System.Drawing.Size(528, 26)
    $confirmForm.Controls.Add($confirmTextBox)

    $cancelButton = New-Object System.Windows.Forms.Button
    $cancelButton.Text = 'Cancel'
    $cancelButton.Location = New-Object System.Drawing.Point(350, 248)
    $cancelButton.Size = New-Object System.Drawing.Size(88, 28)
    $cancelButton.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $confirmForm.Controls.Add($cancelButton)

    $resetButton = New-Object System.Windows.Forms.Button
    $resetButton.Text = 'Reset Schema'
    $resetButton.Location = New-Object System.Drawing.Point(446, 248)
    $resetButton.Size = New-Object System.Drawing.Size(98, 28)
    $resetButton.Enabled = $false
    $resetButton.BackColor = [System.Drawing.Color]::FromArgb(185, 28, 28)
    $resetButton.ForeColor = [System.Drawing.Color]::White
    $resetButton.FlatStyle = 'Flat'
    $resetButton.FlatAppearance.BorderSize = 0
    $resetButton.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $confirmForm.Controls.Add($resetButton)
    $confirmForm.AcceptButton = $resetButton
    $confirmForm.CancelButton = $cancelButton

    $confirmTextBox.Add_TextChanged({
        $resetButton.Enabled = ($confirmTextBox.Text -ceq 'RESET PUBLIC SCHEMA')
    })
    try {
        if ($Owner) {
            $dialogResult = $confirmForm.ShowDialog($Owner)
        } else {
            $dialogResult = $confirmForm.ShowDialog()
        }
        return ($dialogResult -eq [System.Windows.Forms.DialogResult]::OK -and
            $confirmTextBox.Text -ceq 'RESET PUBLIC SCHEMA')
    } finally {
        $confirmForm.Dispose()
    }
}

function Get-SqlFileExecutionOrder {
    param([System.IO.FileInfo[]]$Files)
    $sortItems = foreach ($file in $Files) {
        $prefixGroup = 1
        $prefixNumber = [long]::MaxValue
        if ($file.BaseName -match '^(\d+)') {
            $parsedNumber = [long]0
            if ([long]::TryParse($Matches[1], [ref]$parsedNumber)) {
                $prefixGroup = 0
                $prefixNumber = $parsedNumber
            }
        }
        [PSCustomObject]@{
            PrefixGroup = $prefixGroup
            PrefixNumber = $prefixNumber
            Name = $file.Name
            File = $file
        }
    }
    return @($sortItems | Sort-Object PrefixGroup, PrefixNumber, Name | ForEach-Object { $_.File })
}

function Show-SqlRlsChoiceDialog {
    param($Owner)
    $prompt = New-Object System.Windows.Forms.Form
    $prompt.Text = 'SQL Run - RLS Choice'
    $prompt.ClientSize = New-Object System.Drawing.Size(600, 310)
    $prompt.StartPosition = 'CenterParent'
    $prompt.FormBorderStyle = 'FixedDialog'
    $prompt.MaximizeBox = $false
    $prompt.MinimizeBox = $false
    $prompt.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
    $prompt.Font = New-Object System.Drawing.Font('Segoe UI', 9)

    $message = New-Object System.Windows.Forms.Label
    $message.Location = New-Object System.Drawing.Point(18, 18)
    $message.Size = New-Object System.Drawing.Size(564, 205)
    $message.Text = "Choose how to run this SQL batch.`r`n`r`nRun without RLS: execute the SQL as written. Any explicit RLS statements already in the files still run.`r`n`r`nRun and enable RLS: after the SQL run, enable RLS only on newly created public tables. No policies are created automatically; anon/authenticated access may be blocked until policies are added."
    $message.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $message.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $prompt.Controls.Add($message)

    $choiceState = @{ Value = 'Cancel' }
    $cancelButton = New-Object System.Windows.Forms.Button
    $cancelButton.Text = 'Cancel'
    $cancelButton.Location = New-Object System.Drawing.Point(18, 250)
    $cancelButton.Size = New-Object System.Drawing.Size(100, 38)
    $cancelButton.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $cancelButton.FlatStyle = 'Flat'
    $cancelButton.BackColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
    $cancelButton.Add_Click({ $choiceState.Value = 'Cancel'; $prompt.Close() })
    $prompt.Controls.Add($cancelButton)

    $withoutRlsButton = New-Object System.Windows.Forms.Button
    $withoutRlsButton.Text = 'Run without RLS'
    $withoutRlsButton.Location = New-Object System.Drawing.Point(128, 250)
    $withoutRlsButton.Size = New-Object System.Drawing.Size(180, 38)
    $withoutRlsButton.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $withoutRlsButton.FlatStyle = 'Flat'
    $withoutRlsButton.BackColor = [System.Drawing.Color]::FromArgb(217, 119, 6)
    $withoutRlsButton.ForeColor = [System.Drawing.Color]::White
    $withoutRlsButton.Add_Click({ $choiceState.Value = 'AsWritten'; $prompt.Close() })
    $prompt.Controls.Add($withoutRlsButton)

    $enableRlsButton = New-Object System.Windows.Forms.Button
    $enableRlsButton.Text = 'Run and enable RLS'
    $enableRlsButton.Location = New-Object System.Drawing.Point(318, 250)
    $enableRlsButton.Size = New-Object System.Drawing.Size(264, 38)
    $enableRlsButton.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $enableRlsButton.FlatStyle = 'Flat'
    $enableRlsButton.BackColor = [System.Drawing.Color]::FromArgb(22, 163, 74)
    $enableRlsButton.ForeColor = [System.Drawing.Color]::White
    $enableRlsButton.Add_Click({ $choiceState.Value = 'EnableNewTables'; $prompt.Close() })
    $prompt.Controls.Add($enableRlsButton)
    $prompt.CancelButton = $cancelButton

    try {
        if ($Owner) { [void]$prompt.ShowDialog($Owner) } else { [void]$prompt.ShowDialog() }
    } finally {
        $prompt.Dispose()
    }
    return [string]$choiceState.Value
}

function Show-SqlBatchConfirmationDialog {
    param(
        $Owner,
        [int]$FileCount
    )
    $prompt = New-Object System.Windows.Forms.Form
    $prompt.Text = 'SQL Batch Confirmation'
    $prompt.ClientSize = New-Object System.Drawing.Size(600, 310)
    $prompt.StartPosition = 'CenterParent'
    $prompt.FormBorderStyle = 'FixedDialog'
    $prompt.MaximizeBox = $false
    $prompt.MinimizeBox = $false
    $prompt.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
    $prompt.Font = New-Object System.Drawing.Font('Segoe UI', 9)

    $message = New-Object System.Windows.Forms.Label
    $message.Location = New-Object System.Drawing.Point(18, 18)
    $message.Size = New-Object System.Drawing.Size(564, 205)
    $message.Text = "This SQL folder contains $FileCount file(s), which will run in the configured order.`r`n`r`nConfirm All Files: approve this batch once and skip per-file prompts.`r`nAsk Before Each File: keep the individual confirmation before each SQL file.`r`nCancel: do not start the batch.`r`n`r`nSQL can make irreversible database changes. Check the active project and ensure you have a current backup."
    $message.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $message.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $prompt.Controls.Add($message)

    $choiceState = @{ Value = 'Cancel' }
    $cancelButton = New-Object System.Windows.Forms.Button
    $cancelButton.Text = 'Cancel'
    $cancelButton.Location = New-Object System.Drawing.Point(18, 250)
    $cancelButton.Size = New-Object System.Drawing.Size(100, 38)
    $cancelButton.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $cancelButton.FlatStyle = 'Flat'
    $cancelButton.BackColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
    $cancelButton.Add_Click({ $choiceState.Value = 'Cancel'; $prompt.Close() })
    $prompt.Controls.Add($cancelButton)

    $askEachButton = New-Object System.Windows.Forms.Button
    $askEachButton.Text = 'Ask Each File'
    $askEachButton.Location = New-Object System.Drawing.Point(128, 250)
    $askEachButton.Size = New-Object System.Drawing.Size(180, 38)
    $askEachButton.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $askEachButton.FlatStyle = 'Flat'
    $askEachButton.BackColor = [System.Drawing.Color]::FromArgb(217, 119, 6)
    $askEachButton.ForeColor = [System.Drawing.Color]::White
    $askEachButton.Add_Click({ $choiceState.Value = 'AskEach'; $prompt.Close() })
    $prompt.Controls.Add($askEachButton)

    $confirmAllButton = New-Object System.Windows.Forms.Button
    $confirmAllButton.Text = 'Confirm All Files'
    $confirmAllButton.Location = New-Object System.Drawing.Point(318, 250)
    $confirmAllButton.Size = New-Object System.Drawing.Size(264, 38)
    $confirmAllButton.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $confirmAllButton.FlatStyle = 'Flat'
    $confirmAllButton.BackColor = [System.Drawing.Color]::FromArgb(22, 163, 74)
    $confirmAllButton.ForeColor = [System.Drawing.Color]::White
    $confirmAllButton.Add_Click({ $choiceState.Value = 'ConfirmAll'; $prompt.Close() })
    $prompt.Controls.Add($confirmAllButton)
    $prompt.CancelButton = $cancelButton

    try {
        if ($Owner) { [void]$prompt.ShowDialog($Owner) } else { [void]$prompt.ShowDialog() }
    } finally {
        $prompt.Dispose()
    }
    return [string]$choiceState.Value
}

function Get-PublicTableIdentifiers {
    param([string]$ConnectionString)
    $psqlCmd = Get-Command psql -ErrorAction SilentlyContinue
    if (-not $psqlCmd) { throw "psql not found in PATH; cannot safely inspect new public tables for RLS." }
    $query = "SELECT quote_ident(table_name) FROM information_schema.tables WHERE table_schema = 'public' AND table_type = 'BASE TABLE' ORDER BY table_name;"
    $output = @(& $psqlCmd.Source $ConnectionString -X -q -A -t -v ON_ERROR_STOP=1 -c $query 2>&1)
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "Could not inspect public tables for RLS (psql exit code $exitCode): $($output -join ' ')"
    }

    $identifiers = New-Object System.Collections.Generic.List[string]
    foreach ($item in $output) {
        $identifier = ([string]$item).Trim()
        if ([string]::IsNullOrWhiteSpace($identifier)) { continue }
        if ($identifier -notmatch '^(?:[a-z_][a-z0-9_$]*|"(?:[^"]|"")*")$') {
            throw "Unexpected table-list output while checking RLS; aborting the automatic RLS step."
        }
        [void]$identifiers.Add($identifier)
    }
    return @($identifiers)
}

function Enable-RlsForNewPublicTables {
    param(
        [string]$ConnectionString,
        [string[]]$TablesBeforeRun = @(),
        [string]$LogFile = ''
    )
    $tablesAfterRun = @(Get-PublicTableIdentifiers -ConnectionString $ConnectionString)
    $newTables = @($tablesAfterRun | Where-Object { $TablesBeforeRun -cnotcontains $_ })
    if ($newTables.Count -eq 0) {
        Write-SqlMasterLog 'RLS choice selected; no new public tables were created.' $LogFile 'INFO'
        return 0
    }

    $statements = foreach ($identifier in $newTables) {
        if ($identifier -notmatch '^(?:[a-z_][a-z0-9_$]*|"(?:[^"]|"")*")$') {
            throw "Unsafe public table identifier returned from database; RLS was not enabled."
        }
        "ALTER TABLE public.$identifier ENABLE ROW LEVEL SECURITY;"
    }
    $temporarySql = Join-Path ([System.IO.Path]::GetTempPath()) ('ap_enable_rls_{0}.sql' -f [guid]::NewGuid().ToString('N'))
    try {
        [System.IO.File]::WriteAllText($temporarySql, ($statements -join "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
        $enabled = Invoke-SqlMasterPsql -FilePath $temporarySql -ConnectionString $ConnectionString -Label "Enable RLS on $($newTables.Count) newly created public table(s)" -LogFile $LogFile -DryRunMode $false -ForceMode $true
        if (-not $enabled) { throw "RLS changes were not applied to newly created public tables." }
        Write-SqlMasterLog "RLS enabled on $($newTables.Count) newly created public table(s); no policies were generated." $LogFile 'SUCCESS'
        return $newTables.Count
    } finally {
        Remove-Item -LiteralPath $temporarySql -Force -ErrorAction SilentlyContinue
    }
}

function Show-SqlMasterRunnerUserManual {
    param($Owner)

    $manualForm = New-Object System.Windows.Forms.Form
    $manualForm.Text = 'DevOps Master Console - User Manual'
    $manualForm.ClientSize = New-Object System.Drawing.Size(720, 570)
    $manualForm.StartPosition = 'CenterParent'
    $manualForm.FormBorderStyle = 'FixedDialog'
    $manualForm.MaximizeBox = $false
    $manualForm.MinimizeBox = $false
    $manualForm.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
    $manualForm.Font = New-Object System.Drawing.Font('Segoe UI', 9)

    $manualTitle = New-Object System.Windows.Forms.Label
    $manualTitle.Text = 'Quick User Manual (Hinglish)'
    $manualTitle.Location = New-Object System.Drawing.Point(16, 12)
    $manualTitle.Size = New-Object System.Drawing.Size(680, 28)
    $manualTitle.Font = New-Object System.Drawing.Font('Segoe UI', 14, [System.Drawing.FontStyle]::Bold)
    $manualTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $manualForm.Controls.Add($manualTitle)

    $manualText = New-Object System.Windows.Forms.TextBox
    $manualText.Location = New-Object System.Drawing.Point(16, 48)
    $manualText.Size = New-Object System.Drawing.Size(688, 452)
    $manualText.Multiline = $true
    $manualText.ReadOnly = $true
    $manualText.ScrollBars = 'Vertical'
    $manualText.WordWrap = $true
    $manualText.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $manualText.BackColor = [System.Drawing.Color]::White
    $manualText.Text = @'
START
1. Project Root me sahi local repository select karein. Supabase commands isi active root se chalti hain.
2. Saved Profile me profile select karke Load Profile dabayein. Profiles... me Supabase Project Ref set karke Save Profile karein. WinToolsPro ke liye apna sahi ref bharna zaroori hai.
3. Pehle project ref aur root check karein. RUN ACTIVE TAB sirf currently selected tab ka operation chalata hai.

SQL MASTER
1. Project Root ka Browse button repository/project folder select karta hai. Supabase CLI aur SQL paths isi root ke hisaab se chalte hain.
2. SQL Folder me folder path dein. Folder button se browse karein; root ke andar wala path relative save hota hai. Default supabase\feature_sql hai; folder na mile to supabase\migrations fallback hota hai.
3. Single SQL File ka File button ek .sql file choose karta hai. Yeh field filled ho to sirf wahi file run hoti hai; blank ho to SQL Folder files numeric/timestamp prefix ke order me run hoti hain (1, 2, 10; timestamps bhi), aur unnumbered files baad me alphabetically. Filesystem creation time use nahi hota kyunki copy/checkout se woh badal sakta hai.
4. Database URL password se masked hota hai. Show button sirf screen par URL dikhata/chhupata hai. URL blank ho to process-wide DATABASE_URL, phir SUPABASE_DB_URL use hota hai; verify karein ki fallback selected profile ka hi hai. Connected DB role ko SQL changes ke required privileges chahiye.
5. Save URL current profile ke liye alag DPAPI-encrypted storage use karta hai; URL profiles.json/config.json/logs me nahi jata. Har profile ka URL pehli baar separately save karein; profile switch par usi profile ka encrypted URL load hota hai.
6. [1] Format direct :5432 aur pooler :6543 URI examples dikhata hai. [2] Where to Find Supabase Database settings ke steps deta hai aur browser kholne ka option deta hai. [3] Password Rules URL-encoding help dikhata hai.
7. Verify Only sirf permission query chalata hai, selected SQL files nahi. Query public grants ke liye attendance_breaks, attendance_photos aur attendance_site_visits check karti hai.
8. Dry Run SQL execute kiye bina preview karta hai. Skip Post-Verify normal SQL run ke baad wala permission check rokta hai.
9. Folder run me Force off ho to ek batch choice milti hai: Confirm All Files poori ordered list ko ek baar approve karke chalata hai; Ask Each File har file se pehle alag confirmation rakhta hai; Cancel run rokta hai. Confirm All sirf current batch ke liye hai.
10. Force checkbox batch choice aur per-file confirmations bypass karta hai; sirf project/ref aur SQL files verify karne ke baad use karein. SQL errors ignore nahi hote; pehli error par folder run rukta hai. Pehle backup lein.
11. Sab SQL files aur baad ka permission check chalane ke liye: Single SQL File blank, sahi SQL Folder selected, Verify Only off, Dry Run off, Skip Post-Verify off rakhein; phir RUN ACTIVE TAB. Post-Verify read-only permission query hai aur alag confirmation nahi mangta.
12. RUN ACTIVE TAB selected SQL operation chalata hai. Close dialog band karta hai; yeh SQL ko cancel/undo nahi karta.
DATABASE BACKUP
- Backup before real SQL default se checked hai. Backup file choose/confirm karein; cancel ya backup failure par SQL run nahi hoga. Dry Run aur Verify Only backup skip karte hain.
- DB Export PostgreSQL custom-format `.dump` banata hai aur `pg_restore --list` se verify karta hai. DB Import existing target ka verified backup banakar dump se sirf public-schema data ko single transaction mein append karta hai; schema nahi badalta, existing rows delete nahi karta. Dump restore mein sequence counters error ke baad bhi advance ho sakte hain.
- Fresh Reset pehle verified external `.dump` banata hai, phir `RESET PUBLIC SCHEMA` exact type karwana padta hai. Yeh public ke saare objects/data ko DROP CASCADE karta hai aur migration history truncate karta hai; migrations ko dobara apply karna hoga. Auth/Storage schemas explicitly drop nahi hote, lekin dependencies CASCADE ho sakti hain. Schema `CREATE` privilege `PUBLIC` ko nahi diya jata.
- Database dump mein sensitive data hota hai; repository ke bahar secure/encrypted storage mein rakhein. `.dump` Supabase Storage ke actual files, Edge Function deployments, project secrets/settings ka backup nahi hai. Full-project recovery ke liye Supabase managed backup use karein. Import/export/reset ke liye `pg_dump`, `pg_restore`, `psql` clients chahiye.
RLS / POLICIES
- Har real SQL batch se pehle choice aata hai: Cancel run rokta hai; Run without RLS files ko as-written chalata hai (file ke apne RLS statements phir bhi apply hote hain); Run and enable RLS sirf batch ke dauran newly created public tables par RLS enable karta hai.
- Automatic choice policies create nahi karta. RLS ke baad anon/authenticated access tab tak block ho sakta hai jab tak sahi policies add aur test na hon. Existing tables par automatic change nahi hota. Dry Run aur Verify Only is prompt ko skip karte hain.
- RLS enable/policy wale .sql files ko selected SQL Folder me rakhein; table creation pehle aur RLS/policies baad me numbered/timestamp filenames se order karein.
- Verify Only aur Post-Verify sirf defined table grants check karte hain; woh RLS policies test nahi karte. Policies ko anon/authenticated JWT ke through app/API se test karein; postgres/owner connection RLS bypass kar sakta hai.
- SQL Master files ko direct psql se chalata hai; yeh Supabase migration history register nahi karta. Tracked migrations ke liye linked project ke saath Supabase CLI migration workflow use karein.

EDGE FUNCTIONS
1. Pick button sirf Functions Root folder choose karta hai. Repo button poora repository root choose karke supabase\functions path auto-set karta hai, agar woh folder maujood ho.
2. Fixed AttendancePro list me functions tick karein. Select All, Core 3 Only, aur Clear All selection manage karte hain.
3. Fixed order: manage-biometric-enrollment, verify-attendance, web-qr-punch, manage-qr-credentials, cleanup-attendance-verifications, delete-attendance-verification, create-razorpay-order, verify-razorpay-payment, razorpay-webhook, google-drive-oauth.
4. Use --use-api checkbox CLI ko API-based bundling mode use karne ke liye flag deta hai. Yeh deployment ko cancel nahi karta.
5. Dry Run checkbox sirf preview deta hai; is mode me deploy command nahi chalti. Dono checkboxes alag hain aur saath select ho sakte hain; Dry Run on ho to Use --use-api select hone par bhi deploy nahi hoga.
6. RUN ACTIVE TAB selected functions ko active project ref par deploy karta hai.

SECRETS
1. Project Ref verify karein. List Secrets names aur digests (hashes) dikhata hai, actual secret values nahi.
2. Pick .env se file choose karein, phir Load .env karein. Blank lines aur # se shuru hone wali comment lines ignore hoti hain.
3. Project root badalne par path naye project ke supabase\Secrets\.env.example par update hota hai, agar file maujood ho.
4. Set Face Secrets sirf Face URL, Face secret, minimum confidence aur allowed origins set karta hai.
5. Sync All .env Secrets file ke har valid, unique KEY=VALUE ko remote secret banata hai (SUPABASE_ACCESS_TOKEN aur duplicate keys blocked hain). Confirmation me key names dikhte hain, values nahi.
6. Sync se pehle file aur project check karein. Unrelated dev keys ya placeholders upload na karein; example.com Face URL block hota hai.
7. Sync Ref Edge Functions aur Secrets ke project refs ko match karne me madad karta hai. Secret values console/logs me print nahi hote.

SUPABASE CLI SESSION
1. Login ek alag PowerShell window kholta hai; browser sign-in us window me complete karein.
2. Link Project active project ref ko local root se link karta hai. Projects available projects list karta hai.
3. Token (Session Only) sirf current console process ke environment me rehta hai. Kaam ke baad Clear Token dabayein.

SAFETY
- Har remote operation se pehle Project Ref aur active Project Root dobara check karein.
- SQL changes irreversible ho sakte hain; pehle backup aur Dry Run/Verify Only ka use karein.
- Sync All .env Secrets ek hi file ke sab valid variables bhejta hai; values display ya log nahi hoti.
'@
    $manualForm.Controls.Add($manualText)

    $manualClose = New-Object System.Windows.Forms.Button
    $manualClose.Text = 'Close'
    $manualClose.Size = New-Object System.Drawing.Size(110, 32)
    $manualClose.Location = New-Object System.Drawing.Point(594, 520)
    $manualClose.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
    $manualClose.FlatStyle = 'Flat'
    $manualClose.BackColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
    $manualClose.ForeColor = [System.Drawing.Color]::FromArgb(51, 65, 85)
    $manualClose.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $manualForm.Controls.Add($manualClose)
    $manualForm.AcceptButton = $manualClose

    try {
        if ($Owner) { [void]$manualForm.ShowDialog($Owner) } else { [void]$manualForm.ShowDialog() }
    } finally {
        $manualForm.Dispose()
    }
}

function Show-SqlMasterRunner {
    $rootPath = $txtPath.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($rootPath)) { $rootPath = (Get-Location).Path }
    if (-not (Test-Path -LiteralPath $rootPath -PathType Container)) {
        [System.Windows.Forms.MessageBox]::Show($null, "Project folder does not exist:`r`n$rootPath", 'SQL Master - Project Path', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }

    $activeProfile = Get-ActiveProfile
    $profileSupabaseProjectRef = if ($activeProfile) { [string]$activeProfile.SupabaseProjectRef } else { [string]$global:DefaultProjectRef }
    $psqlCmd = Get-Command psql -ErrorAction SilentlyContinue
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = 'Modern Enterprises — Supabase SQL Master'
    $dlg.Size = New-Object System.Drawing.Size(708, 736)
    $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
    $dlg.Font = $fontMain
    $dlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi

    $setButtonActiveState = {
        param($btn, [bool]$isActive, $activeBack, $idleBack, $activeBorder, $idleBorder)
        $btn.FlatStyle = 'Flat'
        if ($isActive) {
            $btn.BackColor = $activeBack
            $btn.FlatAppearance.BorderColor = $activeBorder
            $btn.FlatAppearance.BorderSize = 2
        } else {
            $btn.BackColor = $idleBack
            $btn.FlatAppearance.BorderColor = $idleBorder
            $btn.FlatAppearance.BorderSize = 1
        }
    }

    $sharedButtonState = @{
        ActiveButton = $null
        Registered = New-Object System.Collections.Generic.List[object]
    }
    $setSharedButtonActive = {
        param($Button)
        if ($sharedButtonState.ActiveButton -and
            $sharedButtonState.ActiveButton -is [System.Windows.Forms.Button] -and
            $sharedButtonState.ActiveButton -ne $Button) {
            $previous = $sharedButtonState.ActiveButton
            $previous.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
            $previous.FlatAppearance.BorderSize = 1
            $previous.Font = $previous.Tag.IdleFont
            $previous.BackColor = $previous.Tag.IdleBack
        }
        $sharedButtonState.ActiveButton = $Button
        $Button.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(245, 158, 11)
        $Button.FlatAppearance.BorderSize = 2
        $Button.Font = New-Object System.Drawing.Font($Button.Font.FontFamily, $Button.Font.Size, [System.Drawing.FontStyle]::Bold)
        $lblActiveButton.Text = "Active: $($Button.Tag.Label)"
    }
    $registerSharedButton = {
        param($Button, [string]$Label)
        $idleBack = $Button.BackColor
        $idleFont = New-Object System.Drawing.Font($Button.Font.FontFamily, $Button.Font.Size, $Button.Font.Style)
        $Button.Tag = [PSCustomObject]@{
            Label = $Label
            IdleBack = $idleBack
            IdleFont = $idleFont
            OriginalText = $Button.Text
            Busy = $false
        }
        $Button.FlatStyle = 'Flat'
        $Button.FlatAppearance.BorderSize = 1
        $Button.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
        $Button.Cursor = 'Hand'
        $Button.Add_MouseEnter({
            if ($this.Enabled -and -not $this.Tag.Busy) {
                $this.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(14, 165, 233)
                $this.FlatAppearance.BorderSize = 2
            }
        })
        $Button.Add_MouseLeave({
            if (-not $this.Tag.Busy -and $sharedButtonState.ActiveButton -ne $this) {
                $this.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
                $this.FlatAppearance.BorderSize = 1
                $this.BackColor = $this.Tag.IdleBack
            }
        })
        $Button.Add_GotFocus({
            if (-not $this.Tag.Busy) { & $setSharedButtonActive $this }
        })
        $Button.Add_Click({
            if (-not $this.Tag.Busy) { & $setSharedButtonActive $this }
        })
        [void]$sharedButtonState.Registered.Add($Button)
    }
    $setSharedButtonBusy = {
        param($Button, [string]$BusyText = '⏳ RUNNING...')
        if (-not $Button.Tag) { & $registerSharedButton $Button ([string]$Button.Text) }
        $Button.Tag.Busy = $true
        $Button.Tag.OriginalText = $Button.Text
        $Button.Enabled = $false
        $Button.Text = $BusyText
        $Button.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(245, 158, 11)
        $Button.FlatAppearance.BorderSize = 2
        $Button.Font = New-Object System.Drawing.Font($Button.Font.FontFamily, $Button.Font.Size, [System.Drawing.FontStyle]::Bold)
        $lblActiveButton.Text = "Active: $($Button.Tag.Label) • Running"
    }
    $setSharedButtonIdle = {
        param($Button, [string]$IdleText = "")
        if ($Button.Tag) {
            $Button.Tag.Busy = $false
            $Button.Enabled = $true
            if (-not [string]::IsNullOrWhiteSpace($IdleText)) { $Button.Text = $IdleText }
            elseif (-not [string]::IsNullOrEmpty([string]$Button.Tag.OriginalText)) { $Button.Text = [string]$Button.Tag.OriginalText }
            $Button.BackColor = $Button.Tag.IdleBack
            $Button.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(245, 158, 11)
            $Button.FlatAppearance.BorderSize = 2
            $lblActiveButton.Text = "Active: $($Button.Tag.Label)"
        }
    }

    $lblActiveButton = New-Object System.Windows.Forms.Label
    $lblActiveButton.Location = New-Object System.Drawing.Point(500, 33)
    $lblActiveButton.Size = New-Object System.Drawing.Size(182, 16)
    $lblActiveButton.Text = "Active: None"
    $lblActiveButton.Font = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Bold)
    $lblActiveButton.ForeColor = [System.Drawing.Color]::FromArgb(253, 230, 138)
    $lblActiveButton.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight

    # --- Header Panel ---
    $hdr = New-Object System.Windows.Forms.Panel
    $hdr.Location = New-Object System.Drawing.Point(0, 0)
    $hdr.Size = New-Object System.Drawing.Size(708, 58)
    $hdr.BackColor = [System.Drawing.Color]::FromArgb(15, 23, 42)
    $dlg.Controls.Add($hdr)

    $accentStripe = New-Object System.Windows.Forms.Panel
    $accentStripe.Location = New-Object System.Drawing.Point(0, 0)
    $accentStripe.Size = New-Object System.Drawing.Size(5, 58)
    $accentStripe.BackColor = [System.Drawing.Color]::FromArgb(245, 158, 11)
    $hdr.Controls.Add($accentStripe)

    $hdrTitle = New-Object System.Windows.Forms.Label
    $hdrTitle.Location = New-Object System.Drawing.Point(18, 10)
    $hdrTitle.Size = New-Object System.Drawing.Size(470, 22)
    $hdrTitle.Text = "🗄 Modern Enterprises • SQL Master + Edge Functions + Secrets"
    $hdrTitle.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 10.5, [System.Drawing.FontStyle]::Bold)
    $hdrTitle.ForeColor = [System.Drawing.Color]::White
    $hdr.Controls.Add($hdrTitle)

    $hdrSub = New-Object System.Windows.Forms.Label
    $hdrSub.Location = New-Object System.Drawing.Point(18, 33)
    $hdrSub.Size = New-Object System.Drawing.Size(505, 16)
    $profileName = if ($activeProfile) { [string]$activeProfile.DisplayName } else { 'No Profile' }
    $refSummary = if ($profileSupabaseProjectRef) { $profileSupabaseProjectRef } else { 'Project Ref not set' }
    $hdrSub.Text = "Profile: $profileName  |  Supabase Ref: $refSummary"
    $hdrSub.Font = $fontSmall
    $hdrSub.ForeColor = [System.Drawing.Color]::FromArgb(148, 163, 184)
    $hdr.Controls.Add($hdrSub)
    $hdr.Controls.Add($lblActiveButton)

    $lblPsql = New-Object System.Windows.Forms.Label
    $lblPsql.Location = New-Object System.Drawing.Point(540, 16)
    $lblPsql.Size = New-Object System.Drawing.Size(142, 26)
    $lblPsql.Text = if ($psqlCmd) { "🟢 psql Ready" } else { "🔴 psql Missing" }
    $lblPsql.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 8, [System.Drawing.FontStyle]::Bold)
    $lblPsql.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblPsql.ForeColor = if ($psqlCmd) { [System.Drawing.Color]::FromArgb(74, 222, 128) } else { [System.Drawing.Color]::FromArgb(248, 113, 113) }
    $lblPsql.BackColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $hdr.Controls.Add($lblPsql)

    $supabaseSessionBar = New-Object System.Windows.Forms.Panel
    $supabaseSessionBar.Location = New-Object System.Drawing.Point(14, 64)
    $supabaseSessionBar.Size = New-Object System.Drawing.Size(666, 34)
    $supabaseSessionBar.BackColor = [System.Drawing.Color]::White
    $supabaseSessionBar.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dlg.Controls.Add($supabaseSessionBar)

    $btnSupabaseLogin = New-Object System.Windows.Forms.Button
    $btnSupabaseLogin.Text = "🔑 Login"
    $btnSupabaseLogin.Location = New-Object System.Drawing.Point(6, 4)
    $btnSupabaseLogin.Size = New-Object System.Drawing.Size(70, 24)
    $btnSupabaseLogin.Font = $fontSmall
    $btnSupabaseLogin.FlatStyle = 'Flat'
    $btnSupabaseLogin.Cursor = 'Hand'
    $supabaseSessionBar.Controls.Add($btnSupabaseLogin)

    $btnSupabaseLink = New-Object System.Windows.Forms.Button
    $btnSupabaseLink.Text = "🔗 Link Project"
    $btnSupabaseLink.Location = New-Object System.Drawing.Point(80, 4)
    $btnSupabaseLink.Size = New-Object System.Drawing.Size(96, 24)
    $btnSupabaseLink.Font = $fontSmall
    $btnSupabaseLink.FlatStyle = 'Flat'
    $btnSupabaseLink.Cursor = 'Hand'
    $supabaseSessionBar.Controls.Add($btnSupabaseLink)

    $btnSupabaseProjects = New-Object System.Windows.Forms.Button
    $btnSupabaseProjects.Text = "📋 Projects"
    $btnSupabaseProjects.Location = New-Object System.Drawing.Point(180, 4)
    $btnSupabaseProjects.Size = New-Object System.Drawing.Size(80, 24)
    $btnSupabaseProjects.Font = $fontSmall
    $btnSupabaseProjects.FlatStyle = 'Flat'
    $btnSupabaseProjects.Cursor = 'Hand'
    $supabaseSessionBar.Controls.Add($btnSupabaseProjects)

    $lblSupabaseToken = New-Object System.Windows.Forms.Label
    $lblSupabaseToken.Text = "Token (Session Only):"
    $lblSupabaseToken.Location = New-Object System.Drawing.Point(266, 5)
    $lblSupabaseToken.Size = New-Object System.Drawing.Size(112, 22)
    $lblSupabaseToken.Font = $fontSmall
    $lblSupabaseToken.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $supabaseSessionBar.Controls.Add($lblSupabaseToken)

    $txtSupabaseToken = New-Object System.Windows.Forms.TextBox
    $txtSupabaseToken.Location = New-Object System.Drawing.Point(382, 4)
    $txtSupabaseToken.Size = New-Object System.Drawing.Size(82, 24)
    $txtSupabaseToken.Font = $fontSmall
    $txtSupabaseToken.UseSystemPasswordChar = $true
    $supabaseSessionBar.Controls.Add($txtSupabaseToken)

    $btnSupabaseSetToken = New-Object System.Windows.Forms.Button
    $btnSupabaseSetToken.Text = "Set Session Token"
    $btnSupabaseSetToken.Location = New-Object System.Drawing.Point(468, 4)
    $btnSupabaseSetToken.Size = New-Object System.Drawing.Size(104, 24)
    $btnSupabaseSetToken.Font = $fontSmall
    $btnSupabaseSetToken.FlatStyle = 'Flat'
    $btnSupabaseSetToken.Cursor = 'Hand'
    $supabaseSessionBar.Controls.Add($btnSupabaseSetToken)

    $btnSupabaseClearToken = New-Object System.Windows.Forms.Button
    $btnSupabaseClearToken.Text = "Clear Token"
    $btnSupabaseClearToken.Location = New-Object System.Drawing.Point(576, 4)
    $btnSupabaseClearToken.Size = New-Object System.Drawing.Size(84, 24)
    $btnSupabaseClearToken.Font = $fontSmall
    $btnSupabaseClearToken.FlatStyle = 'Flat'
    $btnSupabaseClearToken.Cursor = 'Hand'
    $supabaseSessionBar.Controls.Add($btnSupabaseClearToken)

    $supabaseTokenToolTip = New-Object System.Windows.Forms.ToolTip
    $supabaseTokenToolTip.SetToolTip($txtSupabaseToken, 'Session only. Never written to config, profiles, history, logs, or Git.')

    # --- Tabs ---
    $tabs = New-Object System.Windows.Forms.TabControl
    $tabs.Location = New-Object System.Drawing.Point(14, 104)
    $tabs.Size = New-Object System.Drawing.Size(666, 392)
    $tabs.Font = $fontBold
    $dlg.Controls.Add($tabs)

    $tabSql = New-Object System.Windows.Forms.TabPage
    $tabSql.Text = "🗄 SQL Master"
    $tabSql.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
    $tabs.TabPages.Add($tabSql)

    $tabFn = New-Object System.Windows.Forms.TabPage
    $tabFn.Text = "⚡ Edge Functions"
    $tabFn.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
    $tabs.TabPages.Add($tabFn)

    $tabSec = New-Object System.Windows.Forms.TabPage
    $tabSec.Text = "🔐 Secrets"
    $tabSec.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
    $tabs.TabPages.Add($tabSec)

    # ================= TAB 1: SQL MASTER =================
    $cardPaths = New-Object System.Windows.Forms.Panel
    $cardPaths.Location = New-Object System.Drawing.Point(8, 10)
    $cardPaths.Size = New-Object System.Drawing.Size(642, 212)
    $cardPaths.BackColor = [System.Drawing.Color]::White
    $cardPaths.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $tabSql.Controls.Add($cardPaths)

    $addSqlRow = {
        param($label, $value, $y, $isPwd = $false)
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $label
        $l.Location = New-Object System.Drawing.Point(12, $y)
        $l.Size = New-Object System.Drawing.Size(118, 22)
        $l.Font = $fontBold
        $l.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
        $cardPaths.Controls.Add($l)

        $t = New-Object System.Windows.Forms.TextBox
        $t.Text = $value
        $t.Location = New-Object System.Drawing.Point(134, ($y - 2))
        $t.Size = New-Object System.Drawing.Size(421, 24)
        $t.Font = $fontSmall
        if ($isPwd) { $t.UseSystemPasswordChar = $true }
        $cardPaths.Controls.Add($t)
        return $t
    }

    $rootBox   = & $addSqlRow 'Project Root:'    $rootPath                16
    $folderBox = & $addSqlRow 'SQL Folder:'      'supabase\feature_sql'   54
    $fileBox   = & $addSqlRow 'Single SQL File:' ''                       92
    $dbBox     = & $addSqlRow 'Database URL:'    ''                       130 $true
    $dbBox.Size = New-Object System.Drawing.Size(332, 24)
    $dbUrlStorePath = ''
    $savedDbUrlLoadNotice = ''
    if ($activeProfile) {
        try {
            $dbUrlStorePath = Get-ProfileDatabaseUrlStorePath -ProfileId $activeProfile.ProfileId
            $dbBox.Text = Get-ProfileDatabaseUrl -ProfileId $activeProfile.ProfileId
            $legacyDbUrlPath = Join-Path (Join-Path ([System.Environment]::GetFolderPath([System.Environment+SpecialFolder]::LocalApplicationData)) 'AttendancePro') 'DevOpsMasterConsole\database-url.dpapi'
            if (-not (Test-Path -LiteralPath $dbUrlStorePath -PathType Leaf)) {
                $savedDbUrlLoadNotice = "No encrypted Database URL is saved for profile $($activeProfile.DisplayName). Verify any environment fallback or enter and save this profile's URL."
                if (Test-Path -LiteralPath $legacyDbUrlPath -PathType Leaf) {
                    $savedDbUrlLoadNotice += ' The old shared URL was not reused.'
                }
            }
        } catch {
            $savedDbUrlLoadNotice = 'Profile Database URL could not be decrypted. Enter and save it again for this profile.'
        }
    }

    $mkSqlMiniBtn = {
        param($text, $x, $y, $w, $onClick)
        $b = New-Object System.Windows.Forms.Button
        $b.Text = $text
        $b.Location = New-Object System.Drawing.Point($x, $y)
        $b.Size = New-Object System.Drawing.Size($w, 24)
        $b.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 7.8, [System.Drawing.FontStyle]::Bold)
        $b.BackColor = [System.Drawing.Color]::FromArgb(241, 245, 249)
        $b.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
        $b.FlatStyle = 'Flat'
        $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
        $b.Cursor = 'Hand'
        $b.Add_Click($onClick)
        $cardPaths.Controls.Add($b)
        & $registerSharedButton $b $text
        return $b
    }

    $null = & $mkSqlMiniBtn '📁 Browse' 562 13 70 {
        $fb = New-Object System.Windows.Forms.FolderBrowserDialog
        if (Test-Path $rootBox.Text.Trim()) { $fb.SelectedPath = $rootBox.Text.Trim() }
        try {
            if ($fb.ShowDialog($dlg) -eq [System.Windows.Forms.DialogResult]::OK) { $rootBox.Text = $fb.SelectedPath }
        } finally { $fb.Dispose() }
    }
    $null = & $mkSqlMiniBtn '📁 Folder' 562 51 70 {
        $fb = New-Object System.Windows.Forms.FolderBrowserDialog
        $base = $rootBox.Text.Trim()
        if (Test-Path $base) { $fb.SelectedPath = $base }
        try {
            if ($fb.ShowDialog($dlg) -eq [System.Windows.Forms.DialogResult]::OK) {
                $sel = $fb.SelectedPath
                if ($base -and $sel.StartsWith($base, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $folderBox.Text = $sel.Substring($base.Length).TrimStart('\')
                } else { $folderBox.Text = $sel }
            }
        } finally { $fb.Dispose() }
    }
    $null = & $mkSqlMiniBtn '📄 File' 562 89 70 {
        $of = New-Object System.Windows.Forms.OpenFileDialog
        $of.Filter = "SQL Files (*.sql)|*.sql|All Files (*.*)|*.*"
        $base = $rootBox.Text.Trim()
        if (Test-Path $base) { $of.InitialDirectory = $base }
        try {
            if ($of.ShowDialog($dlg) -eq [System.Windows.Forms.DialogResult]::OK) {
                $sel = $of.FileName
                if ($base -and $sel.StartsWith($base, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $fileBox.Text = $sel.Substring($base.Length).TrimStart('\')
                } else { $fileBox.Text = $sel }
            }
        } finally { $of.Dispose() }
    }
    $null = & $mkSqlMiniBtn '👁 Show' 474 127 60 {
        $dbBox.UseSystemPasswordChar = -not $dbBox.UseSystemPasswordChar
        $this.Text = if ($dbBox.UseSystemPasswordChar) { '👁 Show' } else { '🙈 Hide' }
    }
    $btnDbSave = & $mkSqlMiniBtn '💾 Save URL' 542 127 90 {}
    $dbSaveToolTip = New-Object System.Windows.Forms.ToolTip
    $dbSaveToolTip.SetToolTip($btnDbSave, 'Save encrypted for the active profile and Windows user; never stored in profiles.json or logs.')

    $envHint = New-Object System.Windows.Forms.Label
    $envHint.Text = 'Blank URL uses DATABASE_URL, then SUPABASE_DB_URL. Do not include [ ] around password; encode @ as %40, # as %23, and : as %3A.'
    $envHint.Location = New-Object System.Drawing.Point(134, 154)
    $envHint.Size = New-Object System.Drawing.Size(498, 30)
    $envHint.AutoSize = $false
    $envHint.Font = $fontSmall
    $envHint.ForeColor = [System.Drawing.Color]::FromArgb(100, 116, 139)
    $cardPaths.Controls.Add($envHint)

    $btnDbFormat = & $mkSqlMiniBtn '[1] Format' 134 186 154 {}
    $btnDbWhere  = & $mkSqlMiniBtn '[2] Where to Find' 296 186 154 {}
    $btnDbRules  = & $mkSqlMiniBtn '[3] Password Rules' 458 186 154 {}

    $cardOpts = New-Object System.Windows.Forms.Panel
    $cardOpts.Location = New-Object System.Drawing.Point(8, 222)
    $cardOpts.Size = New-Object System.Drawing.Size(642, 94)
    $cardOpts.BackColor = [System.Drawing.Color]::White
    $cardOpts.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $tabSql.Controls.Add($cardOpts)

    $verifyOnly = New-Object System.Windows.Forms.CheckBox
    $verifyOnly.Text = 'Verify Only (run permission query only)'
    $verifyOnly.Location = New-Object System.Drawing.Point(14, 12)
    $verifyOnly.Size = New-Object System.Drawing.Size(295, 22)
    $cardOpts.Controls.Add($verifyOnly)

    $skipVerify = New-Object System.Windows.Forms.CheckBox
    $skipVerify.Text = 'Skip Post-Verify'
    $skipVerify.Location = New-Object System.Drawing.Point(325, 12)
    $skipVerify.Size = New-Object System.Drawing.Size(220, 22)
    $cardOpts.Controls.Add($skipVerify)

    $dryRun = New-Object System.Windows.Forms.CheckBox
    $dryRun.Text = 'Dry Run (preview only, no SQL execution)'
    $dryRun.Location = New-Object System.Drawing.Point(14, 38)
    $dryRun.Size = New-Object System.Drawing.Size(295, 22)
    $cardOpts.Controls.Add($dryRun)

    $forceRun = New-Object System.Windows.Forms.CheckBox
    $forceRun.Text = 'Force (skip per-file confirmation)'
    $forceRun.Location = New-Object System.Drawing.Point(325, 38)
    $forceRun.Size = New-Object System.Drawing.Size(280, 22)
    $cardOpts.Controls.Add($forceRun)

    $backupBeforeSql = New-Object System.Windows.Forms.CheckBox
    $backupBeforeSql.Text = 'Backup before real SQL'
    $backupBeforeSql.Location = New-Object System.Drawing.Point(14, 64)
    $backupBeforeSql.Size = New-Object System.Drawing.Size(204, 22)
    $backupBeforeSql.Checked = $true
    $cardOpts.Controls.Add($backupBeforeSql)

    $btnDbExport = New-Object System.Windows.Forms.Button
    $btnDbExport.Text = 'DB Export'
    $btnDbExport.Location = New-Object System.Drawing.Point(222, 62)
    $btnDbExport.Size = New-Object System.Drawing.Size(98, 26)
    $btnDbExport.Font = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Bold)
    $btnDbExport.BackColor = [System.Drawing.Color]::FromArgb(14, 116, 144)
    $btnDbExport.ForeColor = [System.Drawing.Color]::White
    $btnDbExport.FlatStyle = 'Flat'
    $btnDbExport.FlatAppearance.BorderSize = 0
    $btnDbExport.Cursor = 'Hand'
    $cardOpts.Controls.Add($btnDbExport)

    $btnDbImport = New-Object System.Windows.Forms.Button
    $btnDbImport.Text = 'DB Import'
    $btnDbImport.Location = New-Object System.Drawing.Point(324, 62)
    $btnDbImport.Size = New-Object System.Drawing.Size(98, 26)
    $btnDbImport.Font = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Bold)
    $btnDbImport.BackColor = [System.Drawing.Color]::FromArgb(124, 58, 237)
    $btnDbImport.ForeColor = [System.Drawing.Color]::White
    $btnDbImport.FlatStyle = 'Flat'
    $btnDbImport.FlatAppearance.BorderSize = 0
    $btnDbImport.Cursor = 'Hand'
    $cardOpts.Controls.Add($btnDbImport)

    $btnFreshReset = New-Object System.Windows.Forms.Button
    $btnFreshReset.Text = 'Fresh Reset'
    $btnFreshReset.Location = New-Object System.Drawing.Point(426, 62)
    $btnFreshReset.Size = New-Object System.Drawing.Size(200, 26)
    $btnFreshReset.Font = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Bold)
    $btnFreshReset.BackColor = [System.Drawing.Color]::FromArgb(185, 28, 28)
    $btnFreshReset.ForeColor = [System.Drawing.Color]::White
    $btnFreshReset.FlatStyle = 'Flat'
    $btnFreshReset.FlatAppearance.BorderSize = 0
    $btnFreshReset.Cursor = 'Hand'
    $cardOpts.Controls.Add($btnFreshReset)

    $backupToolTip = New-Object System.Windows.Forms.ToolTip
    $backupToolTip.SetToolTip($backupBeforeSql, 'Default on. Makes and verifies a pg_dump archive before real SQL. Dry Run and Verify Only skip it.')
    $backupToolTip.SetToolTip($btnDbExport, 'Export a verified full-database custom-format .dump. Requires pg_dump and pg_restore.')
    $backupToolTip.SetToolTip($btnDbImport, 'Import public-schema data from a custom-format .dump. Target is backed up first; this does not restore the full Supabase project.')
    $backupToolTip.SetToolTip($btnFreshReset, 'Destructive: verifies an external full-database dump, then requires typing RESET PUBLIC SCHEMA before clearing public and migration history.')

    # --- SQL Progress Strip inside Tab 1 ---
    $cardSqlProg = New-Object System.Windows.Forms.Panel
    $cardSqlProg.Location = New-Object System.Drawing.Point(8, 322)
    $cardSqlProg.Size = New-Object System.Drawing.Size(642, 36)
    $cardSqlProg.BackColor = [System.Drawing.Color]::White
    $cardSqlProg.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $tabSql.Controls.Add($cardSqlProg)

    $lblSqlProg = New-Object System.Windows.Forms.Label
    $lblSqlProg.Location = New-Object System.Drawing.Point(10, 9)
    $lblSqlProg.Size = New-Object System.Drawing.Size(340, 18)
    $lblSqlProg.Text = "SQL Progress: Idle (0/0 done • 0 left)"
    $lblSqlProg.Font = $fontSmall
    $lblSqlProg.ForeColor = [System.Drawing.Color]::FromArgb(30, 41, 59)
    $cardSqlProg.Controls.Add($lblSqlProg)

    $sqlProgBar = New-Object System.Windows.Forms.ProgressBar
    $sqlProgBar.Location = New-Object System.Drawing.Point(356, 8)
    $sqlProgBar.Size = New-Object System.Drawing.Size(274, 19)
    $sqlProgBar.Minimum = 0
    $sqlProgBar.Maximum = 100
    $sqlProgBar.Value = 0
    $sqlProgBar.Style = 'Continuous'
    $cardSqlProg.Controls.Add($sqlProgBar)

    $setSqlProgress = {
        param([int]$Done, [int]$Total, [string]$Label)
        $pct = if ($Total -gt 0) { [int][Math]::Round(($Done / $Total) * 100) } else { 0 }
        if ($pct -lt 0) { $pct = 0 } elseif ($pct -gt 100) { $pct = 100 }
        $left = [Math]::Max(0, ($Total - $Done))
        $sqlProgBar.Value = $pct
        $lblSqlProg.Text = "SQL Progress: $Label ($Done/$Total done • $left left • $pct%)"
        [System.Windows.Forms.Application]::DoEvents()
    }

    # ================= TAB 2: EDGE FUNCTIONS (FIXED ORDER) =================
    $cardFn = New-Object System.Windows.Forms.Panel
    $cardFn.Location = New-Object System.Drawing.Point(8, 10)
    $cardFn.Size = New-Object System.Drawing.Size(642, 348)
    $cardFn.BackColor = [System.Drawing.Color]::White
    $cardFn.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $tabFn.Controls.Add($cardFn)

    $lblFnRoot = New-Object System.Windows.Forms.Label
    $lblFnRoot.Text = "Functions Root:"
    $lblFnRoot.Location = New-Object System.Drawing.Point(12, 14)
    $lblFnRoot.Size = New-Object System.Drawing.Size(110, 22)
    $lblFnRoot.Font = $fontBold
    $cardFn.Controls.Add($lblFnRoot)

    $defaultFnRoot = if (Test-Path "F:\destop\Attendance_row\supabase\functions") {
        "F:\destop\Attendance_row\supabase\functions"
    } else {
        Join-Path $rootPath "supabase\functions"
    }
    $txtFnRoot = New-Object System.Windows.Forms.TextBox
    $txtFnRoot.Text = $defaultFnRoot
    $txtFnRoot.Location = New-Object System.Drawing.Point(126, 12)
    $txtFnRoot.Size = New-Object System.Drawing.Size(350, 24)
    $txtFnRoot.Font = $fontSmall
    $cardFn.Controls.Add($txtFnRoot)

    $btnFnBrowse = New-Object System.Windows.Forms.Button
    $btnFnBrowse.Text = "📁 Pick"
    $btnFnBrowse.Location = New-Object System.Drawing.Point(484, 12)
    $btnFnBrowse.Size = New-Object System.Drawing.Size(68, 24)
    $btnFnBrowse.Font = $fontSmall
    $btnFnBrowse.FlatStyle = 'Flat'
    $btnFnBrowse.Cursor = 'Hand'
    $cardFn.Controls.Add($btnFnBrowse)

    $btnFnRepo = New-Object System.Windows.Forms.Button
    $btnFnRepo.Text = "📁 Repo"
    $btnFnRepo.Location = New-Object System.Drawing.Point(558, 12)
    $btnFnRepo.Size = New-Object System.Drawing.Size(72, 24)
    $btnFnRepo.Font = $fontSmall
    $btnFnRepo.FlatStyle = 'Flat'
    $btnFnRepo.Cursor = 'Hand'
    $cardFn.Controls.Add($btnFnRepo)

    $lblFnRef = New-Object System.Windows.Forms.Label
    $lblFnRef.Text = "Project Ref:"
    $lblFnRef.Location = New-Object System.Drawing.Point(12, 46)
    $lblFnRef.Size = New-Object System.Drawing.Size(110, 22)
    $lblFnRef.Font = $fontBold
    $cardFn.Controls.Add($lblFnRef)

    $txtFnRef = New-Object System.Windows.Forms.TextBox
    $txtFnRef.Text = $profileSupabaseProjectRef
    $txtFnRef.Location = New-Object System.Drawing.Point(126, 44)
    $txtFnRef.Size = New-Object System.Drawing.Size(220, 24)
    $txtFnRef.Font = $fontSmall
    $cardFn.Controls.Add($txtFnRef)

    $chkFnUseApi = New-Object System.Windows.Forms.CheckBox
    $chkFnUseApi.Text = "Use --use-api"
    $chkFnUseApi.Checked = $true
    $chkFnUseApi.Location = New-Object System.Drawing.Point(362, 45)
    $chkFnUseApi.Size = New-Object System.Drawing.Size(125, 22)
    $cardFn.Controls.Add($chkFnUseApi)
    $fnCheckboxToolTip = New-Object System.Windows.Forms.ToolTip
    $fnCheckboxToolTip.SetToolTip($chkFnUseApi, 'Passes --use-api to Supabase CLI for API-based bundling.')

    $chkFnDry = New-Object System.Windows.Forms.CheckBox
    $chkFnDry.Text = "Dry Run"
    $chkFnDry.Location = New-Object System.Drawing.Point(495, 45)
    $chkFnDry.Size = New-Object System.Drawing.Size(110, 22)
    $cardFn.Controls.Add($chkFnDry)
    $fnCheckboxToolTip.SetToolTip($chkFnDry, 'Preview only. No Supabase deploy command runs while this is checked.')

    $lblFnList = New-Object System.Windows.Forms.Label
    $lblFnList.Text = "AttendancePro Functions (auto-fetched; check to deploy):"
    $lblFnList.Location = New-Object System.Drawing.Point(12, 76)
    $lblFnList.Size = New-Object System.Drawing.Size(420, 20)
    $lblFnList.Font = $fontBold
    $cardFn.Controls.Add($lblFnList)

    $lblFnCount = New-Object System.Windows.Forms.Label
    $lblFnCount.Text = "Selected: 0 / 0 functions"
    $lblFnCount.Location = New-Object System.Drawing.Point(432, 76)
    $lblFnCount.Size = New-Object System.Drawing.Size(198, 20)
    $lblFnCount.Font = $fontSmall
    $lblFnCount.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
    $lblFnCount.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $cardFn.Controls.Add($lblFnCount)

    $btnFnAll = New-Object System.Windows.Forms.Button
    $btnFnAll.Text = "Select All"
    $btnFnAll.Location = New-Object System.Drawing.Point(12, 100)
    $btnFnAll.Size = New-Object System.Drawing.Size(198, 28)
    $btnFnAll.Font = $fontSmall
    $btnFnAll.FlatStyle = 'Flat'
    $btnFnAll.Cursor = 'Hand'
    $cardFn.Controls.Add($btnFnAll)

    $btnFnCore = New-Object System.Windows.Forms.Button
    $btnFnCore.Text = "Core 3 Only"
    $btnFnCore.Location = New-Object System.Drawing.Point(222, 100)
    $btnFnCore.Size = New-Object System.Drawing.Size(198, 28)
    $btnFnCore.Font = $fontSmall
    $btnFnCore.FlatStyle = 'Flat'
    $btnFnCore.Cursor = 'Hand'
    $cardFn.Controls.Add($btnFnCore)

    $btnFnClear = New-Object System.Windows.Forms.Button
    $btnFnClear.Text = "Clear All"
    $btnFnClear.Location = New-Object System.Drawing.Point(432, 100)
    $btnFnClear.Size = New-Object System.Drawing.Size(198, 28)
    $btnFnClear.Font = $fontSmall
    $btnFnClear.FlatStyle = 'Flat'
    $btnFnClear.Cursor = 'Hand'
    $cardFn.Controls.Add($btnFnClear)

    $chkFnList = New-Object System.Windows.Forms.CheckedListBox
    $chkFnList.Location = New-Object System.Drawing.Point(12, 136)
    $chkFnList.Size = New-Object System.Drawing.Size(618, 198)
    $chkFnList.CheckOnClick = $true
    $chkFnList.Font = $fontConsole
    $cardFn.Controls.Add($chkFnList)

    $updateFnCounter = {
        $lblFnCount.Text = "Selected: $($chkFnList.CheckedItems.Count) / $($chkFnList.Items.Count) functions"
    }
    $chkFnList.Add_ItemCheck({
        param($sender, $eventArgs)
        $selectedCount = $chkFnList.CheckedItems.Count
        if ($eventArgs.NewValue -eq [System.Windows.Forms.CheckState]::Checked -and
            $eventArgs.CurrentValue -ne [System.Windows.Forms.CheckState]::Checked) {
            $selectedCount++
        } elseif ($eventArgs.NewValue -ne [System.Windows.Forms.CheckState]::Checked -and
            $eventArgs.CurrentValue -eq [System.Windows.Forms.CheckState]::Checked) {
            $selectedCount--
        }
        $lblFnCount.Text = "Selected: $selectedCount / $($chkFnList.Items.Count) functions"
    })
    $populateFnList = {
        $previousChecked = @{}
        foreach ($item in $chkFnList.CheckedItems) { $previousChecked[[string]$item] = $true }
        $previousNames = New-Object System.Collections.Generic.HashSet[string] ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($item in $chkFnList.Items) { [void]$previousNames.Add([string]$item) }
        $hadPriorItems = $chkFnList.Items.Count -gt 0
        $requestedRoot = $txtFnRoot.Text.Trim()
        if ([System.IO.Path]::GetFileName($requestedRoot.TrimEnd([char[]]@('\','/'))) -ieq '_shared') {
            $requestedRoot = Split-Path -Parent $requestedRoot
            $txtFnRoot.Text = $requestedRoot
        }
        $chkFnList.Items.Clear()
        $autoFetchedFunctions = @(Get-AttendanceProEdgeFunctions -FunctionsRoot $requestedRoot)
        foreach ($f in $autoFetchedFunctions) {
            $isChecked = $false
            if (-not $hadPriorItems) {
                $isChecked = $true
            } elseif ($previousNames.Contains([string]$f)) {
                $isChecked = $previousChecked.ContainsKey([string]$f)
            } else {
                $isChecked = $true
            }
            [void]$chkFnList.Items.Add([string]$f, $isChecked)
        }
        $lblFnList.Text = "AttendancePro Functions (auto-fetched; check to deploy):"
        & $updateFnCounter
    }
    $btnFnBrowse.Add_Click({
        $fb = New-Object System.Windows.Forms.FolderBrowserDialog
        $fb.Description = 'Select Supabase Edge Functions root'
        if (Test-Path $txtFnRoot.Text.Trim()) { $fb.SelectedPath = $txtFnRoot.Text.Trim() }
        try {
            if ($fb.ShowDialog($dlg) -eq [System.Windows.Forms.DialogResult]::OK) {
                $selectedRoot = $fb.SelectedPath
                if ([System.IO.Path]::GetFileName($selectedRoot.TrimEnd([char[]]@('\','/'))) -ieq '_shared') {
                    $selectedRoot = Split-Path -Parent $selectedRoot
                }
                $txtFnRoot.Text = $selectedRoot
                $functionsParent = Split-Path -Parent $selectedRoot
                if ((Split-Path -Leaf $functionsParent) -ieq 'supabase') {
                    $rootBox.Text = Split-Path -Parent $functionsParent
                }
                & $populateFnList
            }
        } finally { $fb.Dispose() }
    })
    $btnFnRepo.Add_Click({
        $fb = New-Object System.Windows.Forms.FolderBrowserDialog
        $fb.Description = "Select the repository root folder"
        if (Test-Path $rootBox.Text.Trim()) { $fb.SelectedPath = $rootBox.Text.Trim() }
        try {
            if ($fb.ShowDialog($dlg) -eq [System.Windows.Forms.DialogResult]::OK) {
                $candidateFunctionsRoot = Join-Path $fb.SelectedPath "supabase\functions"
                if (Test-Path -LiteralPath $candidateFunctionsRoot -PathType Container) {
                    $txtFnRoot.Text = $candidateFunctionsRoot
                    $rootBox.Text = $fb.SelectedPath
                    & $populateFnList
                    $miniLog.AppendText("[INFO] Functions root switched to the selected repository.`r`n")
                } else {
                    [System.Windows.Forms.MessageBox]::Show(
                        $dlg,
                        "The selected repository does not contain supabase\functions:`r`n$candidateFunctionsRoot",
                        'Functions Folder Not Found',
                        [System.Windows.Forms.MessageBoxButtons]::OK,
                        [System.Windows.Forms.MessageBoxIcon]::Warning
                    ) | Out-Null
                }
            }
        } finally { $fb.Dispose() }
    })
    $btnFnAll.Add_Click({
        for ($i = 0; $i -lt $chkFnList.Items.Count; $i++) { $chkFnList.SetItemChecked($i, $true) }
        & $updateFnCounter
    })
    $btnFnCore.Add_Click({
        $core = @("manage-biometric-enrollment","verify-attendance","web-qr-punch")
        for ($i = 0; $i -lt $chkFnList.Items.Count; $i++) {
            $chkFnList.SetItemChecked($i, ($core -contains [string]$chkFnList.Items[$i]))
        }
        & $updateFnCounter
    })
    $btnFnClear.Add_Click({
        for ($i = 0; $i -lt $chkFnList.Items.Count; $i++) { $chkFnList.SetItemChecked($i, $false) }
        & $updateFnCounter
    })
    & $populateFnList

    $fnRefreshTimer = New-Object System.Windows.Forms.Timer
    $fnRefreshTimer.Interval = 450
    $fnRefreshTimer.Add_Tick({
        $fnRefreshTimer.Stop()
        & $populateFnList
    })
    $fnWatcher = $null
    $fnWatcherSubscriptions = New-Object System.Collections.Generic.List[object]
    $watchFunctionsRoot = {
        if ($fnWatcher) {
            $fnWatcher.EnableRaisingEvents = $false
            $fnWatcher.Dispose()
            $fnWatcher = $null
        }
        foreach ($subscription in $fnWatcherSubscriptions) {
            Unregister-Event -SubscriptionId $subscription.Id -ErrorAction SilentlyContinue
            Remove-Job -Id $subscription.Id -ErrorAction SilentlyContinue
        }
        $fnWatcherSubscriptions.Clear()
        $watchRoot = $txtFnRoot.Text.Trim()
        if ([System.IO.Path]::GetFileName($watchRoot.TrimEnd([char[]]@('\','/'))) -ieq '_shared') {
            $watchRoot = Split-Path -Parent $watchRoot
            $txtFnRoot.Text = $watchRoot
        }
        if ([string]::IsNullOrWhiteSpace($watchRoot) -or -not (Test-Path -LiteralPath $watchRoot -PathType Container)) { return }
        $fnWatcher = New-Object System.IO.FileSystemWatcher
        $fnWatcher.Path = $watchRoot
        $fnWatcher.Filter = '*'
        $fnWatcher.IncludeSubdirectories = $true
        $fnWatcher.NotifyFilter = [System.IO.NotifyFilters]::FileName -bor
            [System.IO.NotifyFilters]::DirectoryName -bor
            [System.IO.NotifyFilters]::LastWrite
        $fnWatcher.SynchronizingObject = $dlg
        $fnWatcher.EnableRaisingEvents = $true
        $watchHandler = {
            $fnRefreshTimer.Stop()
            $fnRefreshTimer.Start()
        }
        [void]$fnWatcherSubscriptions.Add((Register-ObjectEvent -InputObject $fnWatcher -EventName Created -Action $watchHandler))
        [void]$fnWatcherSubscriptions.Add((Register-ObjectEvent -InputObject $fnWatcher -EventName Deleted -Action $watchHandler))
        [void]$fnWatcherSubscriptions.Add((Register-ObjectEvent -InputObject $fnWatcher -EventName Renamed -Action $watchHandler))
    }
    & $watchFunctionsRoot
    $txtFnRoot.Add_TextChanged({
        $fnRefreshTimer.Stop()
        $fnRefreshTimer.Interval = 450
        $fnRefreshTimer.Start()
        & $watchFunctionsRoot
    })
    $dlg.Add_FormClosed({
        $fnRefreshTimer.Stop()
        $fnRefreshTimer.Dispose()
        foreach ($subscription in $fnWatcherSubscriptions) {
            Unregister-Event -SubscriptionId $subscription.Id -ErrorAction SilentlyContinue
            Remove-Job -Id $subscription.Id -ErrorAction SilentlyContinue
        }
        $fnWatcherSubscriptions.Clear()
        if ($fnWatcher) {
            $fnWatcher.EnableRaisingEvents = $false
            $fnWatcher.Dispose()
        }
    })

    # ================= TAB 3: SECRETS =================
    $cardSec = New-Object System.Windows.Forms.Panel
    $cardSec.Location = New-Object System.Drawing.Point(8, 10)
    $cardSec.Size = New-Object System.Drawing.Size(642, 348)
    $cardSec.BackColor = [System.Drawing.Color]::White
    $cardSec.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $tabSec.Controls.Add($cardSec)

    $secretsEnvPath = Join-Path $rootPath 'supabase\Secrets\.env.example'
    if (-not (Test-Path -LiteralPath $secretsEnvPath -PathType Leaf)) {
        $secretsEnvPath = 'F:\destop\Attendance_row\supabase\Secrets\.env.example'
    }
    $secretsEnvState = @{ Path = ''; Values = @{} }

    $addSecRow = {
        param($label, $value, $y, $isPwd = $false)
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $label
        $l.Location = New-Object System.Drawing.Point(14, $y)
        $l.Size = New-Object System.Drawing.Size(175, 22)
        $l.Font = $fontBold
        $cardSec.Controls.Add($l)

        $t = New-Object System.Windows.Forms.TextBox
        $t.Text = $value
        $t.Location = New-Object System.Drawing.Point(195, ($y - 2))
        $t.Size = New-Object System.Drawing.Size(426, 24)
        $t.Font = $fontSmall
        if ($isPwd) { $t.UseSystemPasswordChar = $true }
        $cardSec.Controls.Add($t)
        return $t
    }

    $secRefBox  = & $addSecRow "Project Ref:"               $profileSupabaseProjectRef 16
    $secUrlBox  = & $addSecRow "FACE_VERIFICATION_URL:"     ""                         50
    $secKeyBox  = & $addSecRow "FACE_VERIFICATION_SECRET:"  ""                         84 $true
    $secConfBox = & $addSecRow "MIN_CONFIDENCE (0-1):"      "0.80"                     118
    $secOrigBox = & $addSecRow "ALLOWED_APP_ORIGINS:"       ""                         152

    $lblSecretsEnvPath = New-Object System.Windows.Forms.Label
    $lblSecretsEnvPath.Text = "Secrets .env Path:"
    $lblSecretsEnvPath.Location = New-Object System.Drawing.Point(14, 188)
    $lblSecretsEnvPath.Size = New-Object System.Drawing.Size(175, 22)
    $lblSecretsEnvPath.Font = $fontBold
    $cardSec.Controls.Add($lblSecretsEnvPath)

    $secretsEnvPathBox = New-Object System.Windows.Forms.TextBox
    $secretsEnvPathBox.Text = $secretsEnvPath
    $secretsEnvPathBox.Location = New-Object System.Drawing.Point(195, 186)
    $secretsEnvPathBox.Size = New-Object System.Drawing.Size(236, 24)
    $secretsEnvPathBox.Font = $fontSmall
    $cardSec.Controls.Add($secretsEnvPathBox)

    $btnSecPickEnv = New-Object System.Windows.Forms.Button
    $btnSecPickEnv.Text = "Pick .env"
    $btnSecPickEnv.Location = New-Object System.Drawing.Point(439, 186)
    $btnSecPickEnv.Size = New-Object System.Drawing.Size(100, 24)
    $btnSecPickEnv.Font = $fontSmall
    $btnSecPickEnv.FlatStyle = 'Flat'
    $btnSecPickEnv.Cursor = 'Hand'
    $cardSec.Controls.Add($btnSecPickEnv)

    $btnSecLoadEnv = New-Object System.Windows.Forms.Button
    $btnSecLoadEnv.Text = "Load .env"
    $btnSecLoadEnv.Location = New-Object System.Drawing.Point(547, 186)
    $btnSecLoadEnv.Size = New-Object System.Drawing.Size(80, 24)
    $btnSecLoadEnv.Font = $fontSmall
    $btnSecLoadEnv.FlatStyle = 'Flat'
    $btnSecLoadEnv.Cursor = 'Hand'
    $cardSec.Controls.Add($btnSecLoadEnv)

    $secKeyBox.Size = New-Object System.Drawing.Size(336, 24)
    $btnSecKeyToggle = New-Object System.Windows.Forms.Button
    $btnSecKeyToggle.Text = "Show"
    $btnSecKeyToggle.Location = New-Object System.Drawing.Point(541, 82)
    $btnSecKeyToggle.Size = New-Object System.Drawing.Size(86, 24)
    $btnSecKeyToggle.Font = $fontSmall
    $btnSecKeyToggle.FlatStyle = 'Flat'
    $btnSecKeyToggle.Cursor = 'Hand'
    $cardSec.Controls.Add($btnSecKeyToggle)

    $secHint = New-Object System.Windows.Forms.Label
    $secHint.Text = "Set Face sends the four fields; Sync All .env uploads valid KEY=VALUE lines (blank/# comments ignored).`r`nDuplicate keys and example.com URLs are blocked; secret values are never logged."
    $secHint.Location = New-Object System.Drawing.Point(14, 214)
    $secHint.Size = New-Object System.Drawing.Size(610, 34)
    $secHint.AutoSize = $false
    $secHint.Font = $fontSmall
    $secHint.ForeColor = [System.Drawing.Color]::FromArgb(180, 83, 9)
    $cardSec.Controls.Add($secHint)

    $btnSecList = New-Object System.Windows.Forms.Button
    $btnSecList.Text = "List Secrets"
    $btnSecList.Location = New-Object System.Drawing.Point(52, 256)
    $btnSecList.Size = New-Object System.Drawing.Size(162, 36)
    $btnSecList.Font = $fontBold
    $btnSecList.FlatStyle = 'Flat'
    $btnSecList.Cursor = 'Hand'
    $cardSec.Controls.Add($btnSecList)

    $btnSecSet = New-Object System.Windows.Forms.Button
    $btnSecSet.Text = "Set Face Secrets"
    $btnSecSet.Location = New-Object System.Drawing.Point(226, 256)
    $btnSecSet.Size = New-Object System.Drawing.Size(192, 36)
    $btnSecSet.Font = $fontBold
    $btnSecSet.BackColor = [System.Drawing.Color]::FromArgb(22, 163, 74)
    $btnSecSet.ForeColor = [System.Drawing.Color]::White
    $btnSecSet.FlatStyle = 'Flat'
    $btnSecSet.FlatAppearance.BorderSize = 0
    $btnSecSet.Cursor = 'Hand'
    $cardSec.Controls.Add($btnSecSet)

    $btnSecSyncRef = New-Object System.Windows.Forms.Button
    $btnSecSyncRef.Text = "Sync Ref"
    $btnSecSyncRef.Location = New-Object System.Drawing.Point(430, 256)
    $btnSecSyncRef.Size = New-Object System.Drawing.Size(162, 36)
    $btnSecSyncRef.Font = $fontBold
    $btnSecSyncRef.FlatStyle = 'Flat'
    $btnSecSyncRef.Cursor = 'Hand'
    $cardSec.Controls.Add($btnSecSyncRef)

    $btnSecSyncEnv = New-Object System.Windows.Forms.Button
    $btnSecSyncEnv.Text = "Sync All .env Secrets"
    $btnSecSyncEnv.Location = New-Object System.Drawing.Point(52, 302)
    $btnSecSyncEnv.Size = New-Object System.Drawing.Size(540, 30)
    $btnSecSyncEnv.Font = $fontBold
    $btnSecSyncEnv.BackColor = [System.Drawing.Color]::FromArgb(37, 99, 235)
    $btnSecSyncEnv.ForeColor = [System.Drawing.Color]::White
    $btnSecSyncEnv.FlatStyle = 'Flat'
    $btnSecSyncEnv.FlatAppearance.BorderSize = 0
    $btnSecSyncEnv.Cursor = 'Hand'
    $btnSecSyncEnv.Enabled = $false
    $cardSec.Controls.Add($btnSecSyncEnv)

    $secretsEnvPathBox.Add_TextChanged({
        $secretsEnvState.Path = ''
        $secretsEnvState.Values = @{}
        $btnSecSyncEnv.Enabled = $false
    })

    # --- Mini Execution Status Console ---
    $miniLog = New-Object System.Windows.Forms.TextBox
    $miniLog.Size = New-Object System.Drawing.Size(666, 92)
    $miniLog.Location = New-Object System.Drawing.Point(14, 506)
    $miniLog.Multiline = $true
    $miniLog.ReadOnly = $true
    $miniLog.ScrollBars = 'Vertical'
    $miniLog.Font = New-Object System.Drawing.Font("Consolas", 8.5)
    $miniLog.BackColor = [System.Drawing.Color]::FromArgb(15, 23, 42)
    $miniLog.ForeColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
    $miniLog.Text = if ($psqlCmd) {
        "[READY] psql detected: $($psqlCmd.Source)`r`nTabs: SQL Master | Edge Functions (auto-fetched) | Secrets"
    } else {
        "[WARNING] psql not found in PATH. Edge Functions & Secrets tabs still work via npx supabase."
    }
    if ($savedDbUrlLoadNotice) {
        $miniLog.AppendText("[WARNING] $savedDbUrlLoadNotice`r`n")
    }
    $miniLog.Anchor = [System.Windows.Forms.AnchorStyles]::Bottom -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
    $dlg.Controls.Add($miniLog)

    # --- Bottom Action Buttons ---
    $runBtn = New-Object System.Windows.Forms.Button
    $runBtn.Text = '▶  RUN SQL MASTER'
    $runBtn.Size = New-Object System.Drawing.Size(236, 38)
    $runBtn.Location = New-Object System.Drawing.Point(14, 610)
    $runBtn.Anchor = [System.Windows.Forms.AnchorStyles]::Bottom -bor [System.Windows.Forms.AnchorStyles]::Left
    $runBtn.Font = New-Object System.Drawing.Font("Segoe UI Emoji", 9, [System.Drawing.FontStyle]::Bold)
    $runBtn.BackColor = [System.Drawing.Color]::FromArgb(37, 99, 235)
    $runBtn.ForeColor = [System.Drawing.Color]::White
    $runBtn.FlatStyle = 'Flat'
    $runBtn.FlatAppearance.BorderSize = 2
    $runBtn.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(245, 158, 11)
    $runBtn.Cursor = 'Hand'
    $dlg.Controls.Add($runBtn)

    $manualBtn = New-Object System.Windows.Forms.Button
    $manualBtn.Text = '📖 User Manual'
    $manualBtn.Size = New-Object System.Drawing.Size(148, 38)
    $manualBtn.Location = New-Object System.Drawing.Point(280, 610)
    $manualBtn.Anchor = [System.Windows.Forms.AnchorStyles]::Bottom
    $manualBtn.Font = $fontBold
    $manualBtn.BackColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
    $manualBtn.ForeColor = [System.Drawing.Color]::FromArgb(51, 65, 85)
    $manualBtn.FlatStyle = 'Flat'
    $manualBtn.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(148, 163, 184)
    $manualBtn.Cursor = 'Hand'
    $dlg.Controls.Add($manualBtn)
    $manualBtn.Add_Click({ Show-SqlMasterRunnerUserManual -Owner $dlg })

    $closeBtn = New-Object System.Windows.Forms.Button
    $closeBtn.Text = 'Close'
    $closeBtn.Size = New-Object System.Drawing.Size(120, 38)
    $closeBtn.Location = New-Object System.Drawing.Point(560, 610)
    $closeBtn.Anchor = [System.Windows.Forms.AnchorStyles]::Bottom -bor [System.Windows.Forms.AnchorStyles]::Right
    $closeBtn.Font = $fontBold
    $closeBtn.BackColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
    $closeBtn.ForeColor = [System.Drawing.Color]::FromArgb(51, 65, 85)
    $closeBtn.FlatStyle = 'Flat'
    $closeBtn.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(148, 163, 184)
    $closeBtn.DialogResult = 'Cancel'
    $closeBtn.Cursor = 'Hand'
    $dlg.Controls.Add($closeBtn)

    $syncTabActiveState = {
        if ($tabs.SelectedTab -eq $tabFn) {
            $runBtn.Text = '▶  DEPLOY EDGE FUNCTIONS'
            $runBtn.BackColor = [System.Drawing.Color]::FromArgb(15, 118, 110)
        } elseif ($tabs.SelectedTab -eq $tabSec) {
            $runBtn.Text = '▶  LIST SECRETS'
            $runBtn.BackColor = [System.Drawing.Color]::FromArgb(79, 70, 229)
        } else {
            $runBtn.Text = '▶  RUN SQL MASTER'
            $runBtn.BackColor = [System.Drawing.Color]::FromArgb(37, 99, 235)
        }
    }
    $tabs.Add_SelectedIndexChanged($syncTabActiveState)
    & $syncTabActiveState

    # Shared active, hover, focus, and running states across SQL Master.
    foreach ($tracked in @(
        @{ Button = $btnSupabaseLogin; Label = 'Login' },
        @{ Button = $btnSupabaseLink; Label = 'Link Project' },
        @{ Button = $btnSupabaseProjects; Label = 'Projects' },
        @{ Button = $btnSupabaseSetToken; Label = 'Set Session Token' },
        @{ Button = $btnSupabaseClearToken; Label = 'Clear Token' },
        @{ Button = $btnDbSave; Label = 'Save URL' },
        @{ Button = $btnDbExport; Label = 'DB Export' },
        @{ Button = $btnDbImport; Label = 'DB Import' },
        @{ Button = $btnFreshReset; Label = 'Fresh Reset' },
        @{ Button = $btnSecList; Label = 'List Secrets' },
        @{ Button = $btnSecSet; Label = 'Set Face Secrets' },
        @{ Button = $btnSecSyncRef; Label = 'Sync Ref' },
        @{ Button = $btnSecSyncEnv; Label = 'Sync All .env Secrets' },
        @{ Button = $btnFnBrowse; Label = 'Pick Functions Root' },
        @{ Button = $btnFnRepo; Label = 'Repository Functions Root' },
        @{ Button = $btnFnAll; Label = 'Select All Functions' },
        @{ Button = $btnFnCore; Label = 'Core 3 Functions' },
        @{ Button = $btnFnClear; Label = 'Clear Function Selection' },
        @{ Button = $runBtn; Label = 'Run SQL Master' },
        @{ Button = $manualBtn; Label = 'User Manual' },
        @{ Button = $closeBtn; Label = 'Close SQL Master' }
    )) {
        & $registerSharedButton $tracked.Button $tracked.Label
    }

    $appendMini = { param($s) $miniLog.AppendText($s); [System.Windows.Forms.Application]::DoEvents() }
    $getActiveSupabaseProjectRef = {
        if ($tabs.SelectedTab -eq $tabFn) { return $txtFnRef.Text.Trim() }
        if ($tabs.SelectedTab -eq $tabSec) { return $secRefBox.Text.Trim() }
        if ($activeProfile) { return [string]$activeProfile.SupabaseProjectRef }
        return [string]$profileSupabaseProjectRef
    }
    $startSupabaseInteractiveCommand = {
        param([string]$Command, [string]$WorkingDirectory)
        $hostNames = if ($PSVersionTable.PSEdition -eq 'Core') { @('pwsh.exe', 'powershell.exe') } else { @('powershell.exe', 'pwsh.exe') }
        $hostCommand = Get-Command $hostNames -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $hostCommand) { throw 'PowerShell executable not found.' }
        $argumentLine = '-NoExit -Command "' + $Command + '"'
        Start-Process -FilePath $hostCommand.Source -ArgumentList $argumentLine -WorkingDirectory $WorkingDirectory -ErrorAction Stop | Out-Null
    }
    $invokeSupabaseSessionCommand = {
        param([string[]]$Arguments, [string]$StatusLabel)
        $activeRoot = $rootBox.Text.Trim()
        if (-not (Test-Path -LiteralPath $activeRoot -PathType Container)) {
            throw "Active project root does not exist: $activeRoot"
        }
        $npxCommand = Get-Command 'npx.cmd', 'npx' -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $npxCommand) { throw 'npx not found in PATH.' }

        $redactValues = @()
        if (-not [string]::IsNullOrEmpty($env:SUPABASE_ACCESS_TOKEN)) {
            $redactValues += $env:SUPABASE_ACCESS_TOKEN
        }
        $miniLog.AppendText("[RUN] $StatusLabel`r`n")
        $exitCode = Invoke-ProcessWithEvents -FilePath $npxCommand.Source -Arguments $Arguments -Label '' -LogCategory 'INFO' -WorkingDirectory $activeRoot -OnLine $appendMini -RedactValues $redactValues
        if ($exitCode -ne 0) { throw "$StatusLabel failed (exit code $exitCode)." }
        $miniLog.AppendText("[DONE] $StatusLabel completed.`r`n")
    }

    $btnSupabaseLogin.Add_Click({
        $activeRoot = $rootBox.Text.Trim()
        if (-not (Test-Path -LiteralPath $activeRoot -PathType Container)) {
            [System.Windows.Forms.MessageBox]::Show("Active project root does not exist:`r`n$activeRoot", 'Supabase Login', 'OK', 'Warning') | Out-Null
            return
        }
        if (-not (Get-Command 'npx.cmd', 'npx' -ErrorAction SilentlyContinue)) {
            [System.Windows.Forms.MessageBox]::Show('npx not found in PATH.', 'Supabase Login', 'OK', 'Error') | Out-Null
            return
        }
        try {
            & $startSupabaseInteractiveCommand 'npx supabase login' $activeRoot
            $miniLog.AppendText("[INFO] Opened a separate PowerShell window for Supabase browser login.`r`n")
        } catch {
            $miniLog.AppendText("[ERROR] Could not start Supabase login: $($_.Exception.Message)`r`n")
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Supabase Login', 'OK', 'Error') | Out-Null
        }
    })

    $btnSupabaseLink.Add_Click({
        $activeRoot = $rootBox.Text.Trim()
        $projectRef = [string](& $getActiveSupabaseProjectRef)
        if (-not (Test-Path -LiteralPath $activeRoot -PathType Container)) {
            [System.Windows.Forms.MessageBox]::Show("Active project root does not exist:`r`n$activeRoot", 'Link Supabase Project', 'OK', 'Warning') | Out-Null
            return
        }
        if ([string]::IsNullOrWhiteSpace($projectRef) -or $projectRef -notmatch '^[A-Za-z0-9-]+$') {
            [System.Windows.Forms.MessageBox]::Show('The active tab has no valid Supabase Project Ref.', 'Link Supabase Project', 'OK', 'Warning') | Out-Null
            return
        }
        if (-not (Get-Command 'npx.cmd', 'npx' -ErrorAction SilentlyContinue)) {
            [System.Windows.Forms.MessageBox]::Show('npx not found in PATH.', 'Link Supabase Project', 'OK', 'Error') | Out-Null
            return
        }
        try {
            $linkCommand = "npx supabase link --project-ref $projectRef --yes"
            & $startSupabaseInteractiveCommand $linkCommand $activeRoot
            $miniLog.AppendText("[INFO] Launched Supabase project link for ref $projectRef in a separate PowerShell window.`r`n")
        } catch {
            $miniLog.AppendText("[ERROR] Could not start Supabase project link: $($_.Exception.Message)`r`n")
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Link Supabase Project', 'OK', 'Error') | Out-Null
        }
    })

    $btnSupabaseProjects.Add_Click({
        try {
            & $invokeSupabaseSessionCommand -Arguments @('supabase', 'projects', 'list') -StatusLabel 'Listing Supabase projects'
        } catch {
            $miniLog.AppendText("[ERROR] Could not list Supabase projects: $($_.Exception.Message)`r`n")
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Supabase Projects', 'OK', 'Error') | Out-Null
        }
    })

    $btnSupabaseSetToken.Add_Click({
        $sessionToken = $txtSupabaseToken.Text
        if ([string]::IsNullOrWhiteSpace($sessionToken)) {
            [System.Windows.Forms.MessageBox]::Show('Enter a Supabase access token before setting it.', 'Session Token Required', 'OK', 'Warning') | Out-Null
            return
        }
        $env:SUPABASE_ACCESS_TOKEN = $sessionToken
        $txtSupabaseToken.Clear()
        $miniLog.AppendText("[INFO] Supabase access token set for this console session only. Token value was not logged or persisted.`r`n")
    })

    $btnSupabaseClearToken.Add_Click({
        Remove-Item Env:SUPABASE_ACCESS_TOKEN -ErrorAction SilentlyContinue
        $txtSupabaseToken.Clear()
        $miniLog.AppendText("[INFO] Supabase access token cleared from this console session.`r`n")
    })

    $updateSecretsEnvPath = {
        param([string]$ProjectRoot)
        if ([string]::IsNullOrWhiteSpace($ProjectRoot)) { return }
        $candidateEnvPath = Join-Path $ProjectRoot 'supabase\Secrets\.env.example'
        if (Test-Path -LiteralPath $candidateEnvPath -PathType Leaf) {
            $secretsEnvPathBox.Text = $candidateEnvPath
        }
    }
    $rootBox.Add_TextChanged({
        & $updateSecretsEnvPath ($rootBox.Text.Trim())
    })

    $getSqlMasterDatabaseUrl = {
        $databaseUrl = $dbBox.Text.Trim()
        if (-not $databaseUrl) { $databaseUrl = $env:DATABASE_URL }
        if (-not $databaseUrl) { $databaseUrl = $env:SUPABASE_DB_URL }
        if (-not $databaseUrl) { throw 'Database URL missing. Enter it or set DATABASE_URL / SUPABASE_DB_URL.' }
        return $databaseUrl
    }
    $getSqlMasterOperationContext = {
        param([string]$LogPrefix)
        $project = (Resolve-Path -LiteralPath $rootBox.Text.Trim()).Path
        $logs = Join-Path $project 'logs\sql-master'
        New-Item -ItemType Directory -Path $logs -Force -ErrorAction Stop | Out-Null
        $logFile = Join-Path $logs ('{0}-{1}.log' -f $LogPrefix, (Get-Date -Format 'yyyyMMdd-HHmmss'))
        return [PSCustomObject]@{ Project = $project; LogFile = $logFile }
    }

    $btnDbSave.Add_Click({
        $databaseUrlToSave = $dbBox.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($databaseUrlToSave)) {
            [System.Windows.Forms.MessageBox]::Show(
                'Enter a Database URL in the field before saving it.',
                'Database URL Required',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
            return
        }

        try {
            if (-not $activeProfile -or [string]::IsNullOrWhiteSpace($dbUrlStorePath)) {
                throw 'Select an active profile before saving a Database URL.'
            }
            Save-ProfileDatabaseUrl -ProfileId $activeProfile.ProfileId -DatabaseUrl $databaseUrlToSave
            $miniLog.AppendText("[SUCCESS] Database URL saved encrypted for profile $($activeProfile.DisplayName).`r`n")
            [System.Windows.Forms.MessageBox]::Show(
                "Database URL saved encrypted for profile $($activeProfile.DisplayName) using this Windows account. It was not written to config.json, profiles.json, or logs.",
                'Database URL Saved',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Information
            ) | Out-Null
        } catch {
            $miniLog.AppendText("[ERROR] Could not securely save the Database URL: $($_.Exception.Message)`r`n")
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Secure Save Failed', 'OK', 'Error') | Out-Null
        }
    })

    $btnDbExport.Add_Click({
        & $setSharedButtonBusy $btnDbExport '⏳ EXPORTING...'
        $operationLog = ''
        try {
            $databaseUrl = & $getSqlMasterDatabaseUrl
            $context = & $getSqlMasterOperationContext 'database-export'
            $operationLog = $context.LogFile
            $miniLog.AppendText("[RUN] Creating a PostgreSQL database export. Database URL/password will not be logged.`r`n")
            $backupResult = Show-SqlMasterDatabaseBackup -Owner $dlg `
                -ConnectionString $databaseUrl `
                -ProjectRoot $context.Project `
                -ProfileName $profileName `
                -ProjectRef $profileSupabaseProjectRef `
                -LogFile $context.LogFile
            if ($null -eq $backupResult) {
                $miniLog.AppendText("[CANCELLED] Database export was not created.`r`n")
                return
            }
            $miniLog.AppendText("[SUCCESS] Database export created and verified: $($backupResult.Path) ($($backupResult.SizeBytes) bytes).`r`n")
        } catch {
            if ($operationLog) { Write-SqlMasterLog $_.Exception.Message $operationLog 'ERROR' }
            $miniLog.AppendText("[ERROR] Database export failed: $($_.Exception.Message)`r`n")
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Database Export Error', 'OK', 'Error') | Out-Null
        } finally {
            & $setSharedButtonIdle $btnDbExport
        }
    })

    $btnDbImport.Add_Click({
        & $setSharedButtonBusy $btnDbImport '⏳ IMPORTING...'
        $operationLog = ''
        try {
            $databaseUrl = & $getSqlMasterDatabaseUrl
            $context = & $getSqlMasterOperationContext 'database-import'
            $operationLog = $context.LogFile
            $miniLog.AppendText("[RUN] Preparing a guarded public-data import from a database dump.`r`n")
            $importResult = Show-SqlMasterDatabaseImport -Owner $dlg `
                -ConnectionString $databaseUrl `
                -ProjectRoot $context.Project `
                -ProfileName $profileName `
                -ProjectRef $profileSupabaseProjectRef `
                -LogFile $context.LogFile
            if ($null -eq $importResult) {
                $miniLog.AppendText("[CANCELLED] Database import was not run.`r`n")
                return
            }
            $miniLog.AppendText("[SUCCESS] Public database data imported from $($importResult.ArchivePath). Target backup: $($importResult.TargetBackupPath)`r`n")
        } catch {
            if ($operationLog) { Write-SqlMasterLog $_.Exception.Message $operationLog 'ERROR' }
            $miniLog.AppendText("[ERROR] Database import failed: $($_.Exception.Message)`r`n")
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Database Import Error', 'OK', 'Error') | Out-Null
        } finally {
            & $setSharedButtonIdle $btnDbImport
        }
    })

    $btnFreshReset.Add_Click({
        & $setSharedButtonBusy $btnFreshReset '⏳ RESETTING...'
        $operationLog = ''
        try {
            $databaseUrl = & $getSqlMasterDatabaseUrl
            $context = & $getSqlMasterOperationContext 'fresh-reset'
            $operationLog = $context.LogFile
            $connectionInfo = Get-PostgresBackupConnectionInfo -ConnectionString $databaseUrl
            $miniLog.AppendText("[RUN] Fresh Reset requires an external verified database backup. Database URL/password will not be logged.`r`n")
            $backupResult = Show-SqlMasterDatabaseBackup -Owner $dlg `
                -ConnectionString $databaseUrl `
                -ProjectRoot $context.Project `
                -ProfileName $profileName `
                -ProjectRef $profileSupabaseProjectRef `
                -LogFile $context.LogFile `
                -ShowSuccessDialog $false
            if ($null -eq $backupResult) {
                $miniLog.AppendText("[CANCELLED] Fresh Reset stopped; no schema changes were made.`r`n")
                return
            }
            $miniLog.AppendText("[SUCCESS] Verified pre-reset backup: $($backupResult.Path)`r`n")
            if (-not (Confirm-SqlMasterPublicSchemaReset -Owner $dlg `
                -BackupPath $backupResult.Path `
                -ConnectionInfo $connectionInfo `
                -ProfileName $profileName `
                -ProjectRef $profileSupabaseProjectRef)) {
                $miniLog.AppendText("[CANCELLED] Fresh Reset stopped after backup; no schema changes were made.`r`n")
                return
            }

            $miniLog.AppendText("[RUN] Dropping public schema objects and clearing migration history in one transaction.`r`n")
            $resetResult = Invoke-PostgresPublicSchemaReset -ConnectionString $databaseUrl -LogFile $context.LogFile
            $miniLog.AppendText("[SUCCESS] Fresh Reset complete for $($resetResult.Host):$($resetResult.Port)/$($resetResult.DatabaseName). Reapply the timestamped migrations before using the project.`r`n")
            [System.Windows.Forms.MessageBox]::Show(
                "Fresh Reset completed for $($resetResult.Host):$($resetResult.Port)/$($resetResult.DatabaseName).`r`n`r`nVerified backup: $($backupResult.Path)`r`n`r`nReapply all timestamped migrations before using this project. Reinstall operator-only SQL helpers separately.",
                'Fresh Reset Complete',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
        } catch {
            if ($operationLog) { Write-SqlMasterLog $_.Exception.Message $operationLog 'ERROR' }
            $miniLog.AppendText("[ERROR] Fresh Reset failed: $($_.Exception.Message)`r`n")
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Fresh Reset Error', 'OK', 'Error') | Out-Null
        } finally {
            & $setSharedButtonIdle $btnFreshReset
        }
    })

    $btnSecKeyToggle.Add_Click({
        $secKeyBox.UseSystemPasswordChar = -not $secKeyBox.UseSystemPasswordChar
        $btnSecKeyToggle.Text = if ($secKeyBox.UseSystemPasswordChar) { 'Show' } else { 'Hide' }
    })

    $btnSecPickEnv.Add_Click({
        $envDialog = New-Object System.Windows.Forms.OpenFileDialog
        $envDialog.Title = 'Select Secrets .env file'
        $envDialog.Filter = '.env files|*.env*;*.example|All Files|*.*'
        $envDialog.CheckFileExists = $true
        $currentEnvPath = $secretsEnvPathBox.Text.Trim()
        if (Test-Path -LiteralPath $currentEnvPath -PathType Leaf) {
            $envDialog.InitialDirectory = Split-Path -Parent $currentEnvPath
            $envDialog.FileName = Split-Path -Leaf $currentEnvPath
        } elseif (Test-Path -LiteralPath $rootBox.Text.Trim() -PathType Container) {
            $envDialog.InitialDirectory = $rootBox.Text.Trim()
        }
        try {
            if ($envDialog.ShowDialog($dlg) -eq [System.Windows.Forms.DialogResult]::OK) {
                $secretsEnvPathBox.Text = $envDialog.FileName
            }
        } finally { $envDialog.Dispose() }
    })

    $btnSecLoadEnv.Add_Click({
        $selectedEnvPath = $secretsEnvPathBox.Text.Trim()
        if (-not (Test-Path -LiteralPath $selectedEnvPath -PathType Leaf)) {
            $message = "Secrets .env file not found:`r`n$selectedEnvPath"
            $miniLog.AppendText("[ERROR] Secrets .env file not found.`r`n")
            [System.Windows.Forms.MessageBox]::Show($message, 'Load .env Error', 'OK', 'Warning') | Out-Null
            return
        }
        try {
            $parsedEnv = Read-SupabaseEnvFile -Path $selectedEnvPath
            $secretsEnvState.Values = $parsedEnv
            $secretsEnvState.Path = [System.IO.Path]::GetFullPath($selectedEnvPath)
            $btnSecSyncEnv.Enabled = ($parsedEnv.Count -gt 0 -and -not $parsedEnv.ContainsKey('SUPABASE_ACCESS_TOKEN'))

            $secUrlBox.Clear()
            $secKeyBox.Clear()
            $secConfBox.Clear()
            $secOrigBox.Clear()
            if ($parsedEnv.ContainsKey('FACE_VERIFICATION_URL')) { $secUrlBox.Text = $parsedEnv['FACE_VERIFICATION_URL'] }
            if ($parsedEnv.ContainsKey('FACE_VERIFICATION_SECRET')) { $secKeyBox.Text = $parsedEnv['FACE_VERIFICATION_SECRET'] }
            if ($parsedEnv.ContainsKey('FACE_VERIFICATION_MIN_CONFIDENCE')) { $secConfBox.Text = $parsedEnv['FACE_VERIFICATION_MIN_CONFIDENCE'] }
            if ($parsedEnv.ContainsKey('ALLOWED_APP_ORIGINS')) { $secOrigBox.Text = $parsedEnv['ALLOWED_APP_ORIGINS'] }
            $secKeyBox.UseSystemPasswordChar = $true
            $btnSecKeyToggle.Text = 'Show'

            if ($parsedEnv.Count -gt 0) {
                $miniLog.AppendText("[INFO] Loaded $($parsedEnv.Count) .env variables. All are staged for sync; values are hidden and were not logged.`r`n")
                if ($parsedEnv.ContainsKey('SUPABASE_ACCESS_TOKEN')) {
                    $miniLog.AppendText("[WARNING] .env sync is disabled because SUPABASE_ACCESS_TOKEN is session-only.`r`n")
                }
            } else {
                $miniLog.AppendText("[INFO] No valid KEY=VALUE entries found in the selected .env file.`r`n")
            }
        } catch {
            $secretsEnvState.Values = @{}
            $secretsEnvState.Path = ''
            $btnSecSyncEnv.Enabled = $false
            $miniLog.AppendText("[ERROR] Could not load the selected .env file: $($_.Exception.Message)`r`n")
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Load .env Error', 'OK', 'Error') | Out-Null
        }
    })

    $btnSecSyncEnv.Add_Click({
        $btnSecSyncEnv.Enabled = $false
        try {
            $selectedEnvPath = $secretsEnvPathBox.Text.Trim()
            if ([string]::IsNullOrWhiteSpace($selectedEnvPath) -or
                -not (Test-Path -LiteralPath $selectedEnvPath -PathType Leaf)) {
                throw "Select a valid .env file and load it before syncing."
            }
            $resolvedEnvPath = [System.IO.Path]::GetFullPath($selectedEnvPath)
            if ($resolvedEnvPath -ine $secretsEnvState.Path -or $secretsEnvState.Values.Count -eq 0) {
                throw "Load the currently selected .env file before syncing."
            }
            $envValues = Read-SupabaseEnvFile -Path $resolvedEnvPath
            if ($envValues.Count -eq 0) { throw "No valid KEY=VALUE entries found in the selected .env file." }
            if ($envValues.ContainsKey('SUPABASE_ACCESS_TOKEN')) {
                throw "SUPABASE_ACCESS_TOKEN is session-only and cannot be synced from a .env file."
            }

            $projectRef = $secRefBox.Text.Trim()
            if ([string]::IsNullOrWhiteSpace($projectRef)) { throw "Project Ref cannot be empty." }
            $keyNames = @($envValues.Keys | Sort-Object)
            $confirmationText = @"
Upload all $($envValues.Count) variables from the selected .env file to Supabase project $projectRef?

Keys: $($keyNames -join ', ')

This sends every listed value as a remote secret. Values will not be shown or logged. Make sure the file and project are correct.
"@
            $confirm = [System.Windows.Forms.MessageBox]::Show(
                $confirmationText,
                'Sync All .env Secrets',
                [System.Windows.Forms.MessageBoxButtons]::YesNo,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            )
            if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { return }

            $miniLog.Text = "[RUN] Syncing $($envValues.Count) .env variables to $projectRef...`r`n"
            Invoke-SupabaseSecretsSync -ProjectRef $projectRef -Mode SetAll `
                -EnvFilePath $resolvedEnvPath `
                -WorkingDirectory $rootBox.Text.Trim() `
                -OnLine $appendMini
            $miniLog.AppendText("[SUCCESS] Synced $($envValues.Count) .env variables to $projectRef. Values were not logged.`r`n")
            [System.Windows.Forms.MessageBox]::Show(
                "Synced $($envValues.Count) environment variables to $projectRef.",
                'Secrets Updated',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Information
            ) | Out-Null
        } catch {
            $miniLog.AppendText("[ERROR] $($_.Exception.Message)`r`n")
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Secrets Error', 'OK', 'Error') | Out-Null
        } finally {
            $btnSecSyncEnv.Enabled = ($secretsEnvState.Path -ne '' -and $secretsEnvState.Values.Count -gt 0)
        }
    })

    $btnSecSyncRef.Add_Click({
        $fnRef = $txtFnRef.Text.Trim()
        $secretsRef = $secRefBox.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($fnRef) -or [string]::IsNullOrWhiteSpace($secretsRef)) {
            [System.Windows.Forms.MessageBox]::Show(
                'Both Project Ref fields must contain a value before they can be synchronized.',
                'Project Ref Required',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            ) | Out-Null
            return
        }
        $selectedRef = ''
        if ($fnRef -eq $secretsRef) {
            $selectedRef = $fnRef
            $miniLog.AppendText("[INFO] Edge Functions and Secrets Project Refs are already synchronized.`r`n")
        } else {
            $syncChoice = [System.Windows.Forms.MessageBox]::Show(
                "Choose which Project Ref to use in both tabs:`r`n`r`nYes = Edge Functions ($fnRef)`r`nNo = Secrets ($secretsRef)`r`nCancel = leave both unchanged",
                'Synchronize Project Ref',
                [System.Windows.Forms.MessageBoxButtons]::YesNoCancel,
                [System.Windows.Forms.MessageBoxIcon]::Question
            )
            if ($syncChoice -eq [System.Windows.Forms.DialogResult]::Yes) {
                $secRefBox.Text = $fnRef
                $selectedRef = $fnRef
                $miniLog.AppendText("[INFO] Synchronized Secrets Project Ref from Edge Functions.`r`n")
            } elseif ($syncChoice -eq [System.Windows.Forms.DialogResult]::No) {
                $txtFnRef.Text = $secretsRef
                $selectedRef = $secretsRef
                $miniLog.AppendText("[INFO] Synchronized Edge Functions Project Ref from Secrets.`r`n")
            } else {
                return
            }
        }
        if ($activeProfile) {
            $activeProfile.SupabaseProjectRef = $selectedRef
            try {
                Save-Profiles
                $hdrSub.Text = "Profile: $($activeProfile.DisplayName)  |  Supabase Ref: $selectedRef"
                $miniLog.AppendText("[INFO] Supabase Project Ref saved to the active profile.`r`n")
            } catch {
                $miniLog.AppendText("[ERROR] Could not save Supabase Project Ref to profile: $($_.Exception.Message)`r`n")
                [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Profile Save Error', 'OK', 'Error') | Out-Null
            }
        }
    })

    $directConnectionFormat = 'postgresql://postgres:PASSWORD@db.digjmgbhlqfnenkplgoo.supabase.co:5432/postgres'
    $poolerConnectionFormat = 'postgresql://postgres.digjmgbhlqfnenkplgoo:PASSWORD@aws-0-[REGION].pooler.supabase.com:6543/postgres'
    $databaseSettingsUrl = 'https://supabase.com/dashboard/project/digjmgbhlqfnenkplgoo/settings/database'

    $btnDbFormat.Add_Click({
        $formatText = @"
Direct Connection (:5432/postgres):
$directConnectionFormat

Pooler (:6543/postgres):
$poolerConnectionFormat

Replace PASSWORD with the database password (URL-encode special characters). Replace [REGION] with the region shown in the Supabase connection settings.
"@
        $miniLog.AppendText("[HELP] PostgreSQL URI formats:`r`n$formatText`r`n")
        [System.Windows.Forms.MessageBox]::Show($formatText, 'Database URL Formats', 'OK', 'Information') | Out-Null
    })

    $btnDbWhere.Add_Click({
        $whereText = @"
1. Open the Supabase Dashboard.
2. Select project digjmgbhlqfnenkplgoo.
3. Go to Project Settings -> Database.
4. Open Connection string -> URI tab.
5. Copy the connection string. On Windows, recommend the Session/Transaction Pooler for IPv4 connectivity, especially when Direct Connection is unavailable.

Open the project's Database settings page now?
"@
        $openSettings = [System.Windows.Forms.MessageBox]::Show($whereText, 'Where to Find the Database URL', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Information)
        if ($openSettings -eq [System.Windows.Forms.DialogResult]::Yes) {
            try {
                Start-Process $databaseSettingsUrl
                $miniLog.AppendText("[HELP] Opened Supabase Database settings in the default browser.`r`n")
            } catch {
                $miniLog.AppendText("[ERROR] Could not open Supabase Database settings: $($_.Exception.Message)`r`n")
                [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Open Database Settings', 'OK', 'Error') | Out-Null
            }
        } else {
            $miniLog.AppendText("[HELP] Supabase Dashboard -> Project digjmgbhlqfnenkplgoo -> Project Settings -> Database -> Connection string -> URI tab.`r`n")
        }
    })

    $btnDbRules.Add_Click({
        $rulesText = @"
URL-encode special characters in the database password:
@ -> %40
# -> %23
: -> %3A

Do not include [ ] brackets around the actual password.
Leave Database URL blank to use DATABASE_URL, then SUPABASE_DB_URL.
Edge Functions and Secrets tabs do not require a Database URL.
"@
        $miniLog.AppendText("[HELP] $($rulesText -replace "`r?`n", "`r`n[HELP] ")`r`n")
        [System.Windows.Forms.MessageBox]::Show($rulesText, 'Database Password Rules', 'OK', 'Information') | Out-Null
    })

    $btnSecList.Add_Click({
        & $setSharedButtonBusy $btnSecList '⏳ RUNNING...'
        try {
            $miniLog.Text = "[RUN] Listing secrets...`r`n"
            Invoke-SupabaseSecretsSync -ProjectRef $secRefBox.Text.Trim() -Mode List -WorkingDirectory $rootBox.Text.Trim() -OnLine $appendMini
            $miniLog.AppendText("[DONE]`r`n")
        } catch {
            $miniLog.AppendText("[ERROR] $($_.Exception.Message)`r`n")
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Secrets Error', 'OK', 'Error') | Out-Null
        } finally { & $setSharedButtonIdle $btnSecList }
    })

    $btnSecSet.Add_Click({
        & $setSharedButtonBusy $btnSecSet '⏳ RUNNING...'
        try {
            $miniLog.Text = "[RUN] Updating face verification secrets...`r`n"
            Invoke-SupabaseSecretsSync -ProjectRef $secRefBox.Text.Trim() -Mode SetFace `
                -FaceVerificationUrl $secUrlBox.Text.Trim() `
                -FaceVerificationSecret $secKeyBox.Text.Trim() `
                -MinConfidence $secConfBox.Text.Trim() `
                -AllowedOrigins $secOrigBox.Text.Trim() `
                -WorkingDirectory $rootBox.Text.Trim() `
                -OnLine $appendMini
            $secKeyBox.Text = ""
            [System.Windows.Forms.MessageBox]::Show("Secrets updated on $($secRefBox.Text.Trim()).", 'Secrets', 'OK', 'Information') | Out-Null
        } catch {
            $miniLog.AppendText("[ERROR] $($_.Exception.Message)`r`n")
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Secrets Error', 'OK', 'Error') | Out-Null
        } finally { & $setSharedButtonIdle $btnSecSet }
    })

    $runBtn.Add_Click({
        & $setSharedButtonBusy $runBtn '⏳ RUNNING...'

        $logDirRel = 'logs\sql-master'
        $sqlLog = ''
        $applyRlsToNewTables = $false
        $publicTablesBeforeRun = @()
        $rlsConnectionString = ''
        $rlsLogFile = ''
        $sqlBatchFinished = $false
        $sqlWorkStarted = $false
        $sqlBatchStoppedByUser = $false
        $miniLog.Text = "[INFO] Starting $($tabs.SelectedTab.Text)...`r`n"
        [System.Windows.Forms.Application]::DoEvents()
        try {
            $project = (Resolve-Path -LiteralPath $rootBox.Text.Trim()).Path
            $logs = Join-Path $project $logDirRel
            New-Item -ItemType Directory -Path $logs -Force | Out-Null
            $sqlLog = Join-Path $logs ('devops-master-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

            if ($tabs.SelectedTab -eq $tabFn) {
                $selected = @()
                foreach ($item in $chkFnList.CheckedItems) { $selected += [string]$item }
                if ($selected.Count -eq 0) { throw "Select at least one Edge Function to deploy." }
                $deployed = Invoke-EdgeFunctionsDynamic -RepoRoot $project `
                    -FunctionsRoot $txtFnRoot.Text.Trim() `
                    -ProjectRef $txtFnRef.Text.Trim() `
                    -UseApi ([bool]$chkFnUseApi.Checked) `
                    -DryRun ([bool]$chkFnDry.Checked) `
                    -SelectedFunctions $selected `
                    -LogFile $sqlLog `
                    -OnLine $appendMini
                $miniLog.AppendText("[SUCCESS] Processed $($deployed.Count) functions. Log: $sqlLog`r`n")
                [System.Windows.Forms.MessageBox]::Show("Edge Functions finished ($($deployed.Count)).`r`n`r`nLog:`r`n$sqlLog", 'Edge Functions', 'OK', 'Information') | Out-Null
                return
            }

            if ($tabs.SelectedTab -eq $tabSec) {
                Invoke-SupabaseSecretsSync -ProjectRef $secRefBox.Text.Trim() -Mode List -WorkingDirectory $rootBox.Text.Trim() -LogFile $sqlLog -OnLine $appendMini
                $miniLog.AppendText("[SUCCESS] Secret list logged: $sqlLog`r`n")
                return
            }

            $db = $dbBox.Text.Trim()
            if (-not $db) { $db = $env:DATABASE_URL }
            if (-not $db) { $db = $env:SUPABASE_DB_URL }
            $isDry = [bool]$dryRun.Checked
            $sqlForceMode = [bool]$forceRun.Checked
            if (-not $isDry -and [string]::IsNullOrWhiteSpace($db)) { throw 'Database URL missing. Enter it or set DATABASE_URL / SUPABASE_DB_URL.' }
            if (-not $isDry -and -not (Get-Command psql -ErrorAction SilentlyContinue)) { throw 'psql not found in PATH. Install PostgreSQL command-line tools first.' }

            & $setSqlProgress 0 1 "Preparing SQL"

            if (-not $verifyOnly.Checked -and -not $isDry) {
                $rlsChoice = Show-SqlRlsChoiceDialog -Owner $dlg
                if ($rlsChoice -eq 'Cancel') {
                    Write-SqlMasterLog 'SQL batch cancelled at the RLS choice dialog.' $sqlLog 'INFO'
                    $miniLog.AppendText("[CANCELLED] SQL batch not started.`r`n")
                    return
                }
                if ($rlsChoice -eq 'EnableNewTables') {
                    $publicTablesBeforeRun = @(Get-PublicTableIdentifiers -ConnectionString $db)
                    $applyRlsToNewTables = $true
                    $rlsConnectionString = $db
                    $rlsLogFile = $sqlLog
                    Write-SqlMasterLog 'RLS selected; public tables will be compared after the SQL batch.' $sqlLog 'INFO'
                    $miniLog.AppendText("[INFO] RLS will be enabled only on newly created public tables; no policies will be generated.`r`n")
                } else {
                    Write-SqlMasterLog 'Run without automatic RLS selected; SQL files will run as written.' $sqlLog 'INFO'
                    $miniLog.AppendText("[INFO] SQL will run as written; explicit RLS statements in the files still apply.`r`n")
                }
            }

            if ($verifyOnly.Checked) {
                & $setSqlProgress 0 1 "VerifyOnly"
                if ($isDry) {
                    Write-SqlMasterLog 'DRY-RUN: VerifyOnly query prepared; not executed.' $sqlLog 'INFO'
                    $miniLog.AppendText("[DRY-RUN] VerifyOnly query prepared.`r`n")
                } else {
                    $tmpSql = Join-Path ([System.IO.Path]::GetTempPath()) ('ap_verify_{0}.sql' -f [guid]::NewGuid().ToString('N'))
                    try {
                        [System.IO.File]::WriteAllText($tmpSql, $global:SqlVerifyQuery, (New-Object System.Text.UTF8Encoding($false)))
                        [void](Invoke-SqlMasterPsql $tmpSql $db 'VerifyOnly' $sqlLog $false $true)
                        $miniLog.AppendText("[SUCCESS] VerifyOnly completed.`r`n")
                    } finally { Remove-Item -LiteralPath $tmpSql -Force -ErrorAction SilentlyContinue }
                }
                & $setSqlProgress 1 1 "VerifyOnly Done"
            } else {
                $single = $fileBox.Text.Trim()
                if ($single) {
                    $target = if ([System.IO.Path]::IsPathRooted($single)) { $single } else { Join-Path $project $single }
                    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) { throw "SQL file not found: $target" }
                    if (-not $isDry) {
                        if ($backupBeforeSql.Checked) {
                            $preSqlBackup = Show-SqlMasterDatabaseBackup -Owner $dlg `
                                -ConnectionString $db `
                                -ProjectRoot $project `
                                -ProfileName $profileName `
                                -ProjectRef $profileSupabaseProjectRef `
                                -LogFile $sqlLog `
                                -ShowSuccessDialog $false
                            if ($null -eq $preSqlBackup) {
                                Write-SqlMasterLog 'SQL file was not run because its pre-SQL backup was cancelled.' $sqlLog 'WARNING'
                                $miniLog.AppendText("[CANCELLED] Backup cancelled; SQL file was not run.`r`n")
                                return
                            }
                            $miniLog.AppendText("[SUCCESS] Pre-SQL database backup verified: $($preSqlBackup.Path)`r`n")
                        } else {
                            Write-SqlMasterLog 'Pre-SQL database backup was skipped by user choice.' $sqlLog 'WARNING'
                            $miniLog.AppendText("[WARNING] Pre-SQL database backup was skipped.`r`n")
                        }
                    }
                    $totalSingleUnits = if (-not $skipVerify.Checked -and -not $isDry) { 2 } else { 1 }
                    & $setSqlProgress 0 $totalSingleUnits (Split-Path -Leaf $target)
                    try {
                        $singleRan = Invoke-SqlMasterPsql $target $db (Split-Path -Leaf $target) $sqlLog $isDry ([bool]$forceRun.Checked)
                    } catch {
                        $sqlWorkStarted = $true
                        throw
                    }
                    if (-not $singleRan) {
                        Write-SqlMasterLog 'Single SQL file skipped by user.' $sqlLog 'INFO'
                        $miniLog.AppendText("[SKIPPED] $([System.IO.Path]::GetFileName($target))`r`n")
                        return
                    }
                    $sqlWorkStarted = $true
                    & $setSqlProgress 1 $totalSingleUnits "Executed"
                    $miniLog.AppendText("[DONE] $(Split-Path -Leaf $target)`r`n")
                } else {
                    $dir = Join-Path $project $folderBox.Text.Trim()
                    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
                        $dir = Join-Path $project 'supabase\migrations'
                        Write-SqlMasterLog "Feature SQL folder missing; fallback to $dir" $sqlLog 'INFO'
                        $miniLog.AppendText("[INFO] Fallback to supabase\migrations`r`n")
                    }
                    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { throw "SQL folder not found: $dir" }
                    $sqlFiles = @(Get-SqlFileExecutionOrder -Files @(Get-ChildItem -LiteralPath $dir -Filter '*.sql' -File))
                    if ($sqlFiles.Count -eq 0) { throw "No .sql files found in $dir" }
                    if (-not $isDry -and -not $forceRun.Checked) {
                        $batchChoice = Show-SqlBatchConfirmationDialog -Owner $dlg -FileCount $sqlFiles.Count
                        if ($batchChoice -eq 'Cancel') {
                            Write-SqlMasterLog 'SQL folder batch cancelled at batch confirmation.' $sqlLog 'INFO'
                            $miniLog.AppendText("[CANCELLED] SQL files were not started.`r`n")
                            return
                        }
                        if ($batchChoice -eq 'ConfirmAll') {
                            $sqlForceMode = $true
                            Write-SqlMasterLog "User approved all $($sqlFiles.Count) SQL files in one confirmation." $sqlLog 'INFO'
                            $miniLog.AppendText("[INFO] Confirmed all $($sqlFiles.Count) SQL files; no per-file prompts.`r`n")
                        } else {
                            Write-SqlMasterLog 'User chose confirmation before each SQL file.' $sqlLog 'INFO'
                            $miniLog.AppendText("[INFO] Confirmation will be requested before each SQL file.`r`n")
                        }
                    }
                    if (-not $isDry) {
                        if ($backupBeforeSql.Checked) {
                            $preSqlBackup = Show-SqlMasterDatabaseBackup -Owner $dlg `
                                -ConnectionString $db `
                                -ProjectRoot $project `
                                -ProfileName $profileName `
                                -ProjectRef $profileSupabaseProjectRef `
                                -LogFile $sqlLog `
                                -ShowSuccessDialog $false
                            if ($null -eq $preSqlBackup) {
                                Write-SqlMasterLog 'SQL folder batch was not run because its pre-SQL backup was cancelled.' $sqlLog 'WARNING'
                                $miniLog.AppendText("[CANCELLED] Backup cancelled; SQL files were not run.`r`n")
                                return
                            }
                            $miniLog.AppendText("[SUCCESS] Pre-SQL database backup verified: $($preSqlBackup.Path)`r`n")
                        } else {
                            Write-SqlMasterLog 'Pre-SQL database backup was skipped by user choice.' $sqlLog 'WARNING'
                            $miniLog.AppendText("[WARNING] Pre-SQL database backup was skipped.`r`n")
                        }
                    }
                    $postUnit = if (-not $skipVerify.Checked -and -not $isDry) { 1 } else { 0 }
                    $totalBatchUnits = $sqlFiles.Count + $postUnit
                    $doneBatchUnits = 0
                    & $setSqlProgress 0 $totalBatchUnits "Starting batch"
                    foreach ($sql in $sqlFiles) {
                        & $setSqlProgress $doneBatchUnits $totalBatchUnits $sql.Name
                        $miniLog.AppendText("[RUN] $($sql.Name)...`r`n")
                        [System.Windows.Forms.Application]::DoEvents()
                        try {
                            $ran = Invoke-SqlMasterPsql $sql.FullName $db $sql.Name $sqlLog $isDry $sqlForceMode
                        } catch {
                            $sqlWorkStarted = $true
                            throw
                        }
                        if ($ran) { $sqlWorkStarted = $true }
                        if (-not $ran -and -not $isDry) {
                            Write-SqlMasterLog 'Stopped because user skipped a file.' $sqlLog 'INFO'
                            $miniLog.AppendText("[SKIPPED] Stopped by user.`r`n")
                            $sqlBatchStoppedByUser = $true
                            break
                        }
                        $doneBatchUnits++
                        & $setSqlProgress $doneBatchUnits $totalBatchUnits "Done: $($sql.Name)"
                    }
                }
                if (-not $skipVerify.Checked -and -not $isDry) {
                    $tmpPost = Join-Path ([System.IO.Path]::GetTempPath()) ('ap_verify_post_{0}.sql' -f [guid]::NewGuid().ToString('N'))
                    try {
                        [System.IO.File]::WriteAllText($tmpPost, $global:SqlVerifyQuery, (New-Object System.Text.UTF8Encoding($false)))
                        [void](Invoke-SqlMasterPsql $tmpPost $db 'PostVerify' $sqlLog $false $true)
                        $miniLog.AppendText("[SUCCESS] PostVerify completed.`r`n")
                    } finally { Remove-Item -LiteralPath $tmpPost -Force -ErrorAction SilentlyContinue }
                    $sqlProgBar.Value = 100
                    $lblSqlProg.Text = "SQL Progress: PostVerify Complete (100%)"
                }
            }
            $sqlBatchFinished = -not $sqlBatchStoppedByUser
        } catch {
            if ($sqlLog) { try { Write-SqlMasterLog $_.Exception.Message $sqlLog 'ERROR' } catch {} }
            $miniLog.AppendText("[ERROR] $($_.Exception.Message)`r`n")
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'SQL Master Error', 'OK', 'Error') | Out-Null
        } finally {
            if ($applyRlsToNewTables -and $sqlWorkStarted) {
                try {
                    $rlsCount = Enable-RlsForNewPublicTables -ConnectionString $rlsConnectionString -TablesBeforeRun $publicTablesBeforeRun -LogFile $rlsLogFile
                    if ($rlsCount -gt 0) {
                        $miniLog.AppendText("[SUCCESS] RLS enabled on $rlsCount newly created public table(s). Add/test policies separately.`r`n")
                    } else {
                        $miniLog.AppendText("[INFO] RLS step complete; no new public tables were found.`r`n")
                    }
                } catch {
                    $rlsError = "Automatic RLS step failed: $($_.Exception.Message)"
                    Write-SqlMasterLog $rlsError $rlsLogFile 'ERROR'
                    $miniLog.AppendText("[ERROR] $rlsError`r`n")
                    $sqlBatchFinished = $false
                    [System.Windows.Forms.MessageBox]::Show($rlsError, 'RLS Error', 'OK', 'Error') | Out-Null
                }
            }
            & $setSharedButtonIdle $runBtn
            & $syncTabActiveState
        }
        if ($sqlBatchFinished) {
            Write-SqlMasterLog "SQL Master completed. Log: $sqlLog" $sqlLog 'SUCCESS'
            $miniLog.AppendText("[SUCCESS] Log saved: $sqlLog`r`n")
            [System.Windows.Forms.MessageBox]::Show("SQL Master completed.`r`n`r`nLog:`r`n$sqlLog", 'SQL Master', 'OK', 'Information') | Out-Null
        }
    })

    [void]$dlg.ShowDialog($form)
    $dlg.Dispose()
}
# ==============================================================================
# SECTION 12: CORE TASK EXECUTION ENGINE
# ==============================================================================

function Test-NoPreStagedChanges {
    & git diff --cached --quiet
    $code=$LASTEXITCODE
    if ($code -eq 1) {
        Append-Log "[BLOCKED] The index already contains staged changes. Commit or unstage them manually before this workflow; the console will not reset your index.`r`n" "ERROR"
        return $false
    }
    if ($code -ne 0) {
        Append-Log "[ERROR] Could not inspect staged changes (exit code $code).`r`n" "ERROR"
        return $false
    }
    return $true
}

function Test-NoTrackedChanges {
    & git diff --quiet
    $workCode=$LASTEXITCODE
    & git diff --cached --quiet
    $indexCode=$LASTEXITCODE
    if ($workCode -eq 1 -or $indexCode -eq 1) {
        Append-Log "[BLOCKED] Tracked files or staged changes exist. Commit/stash them before this destructive workflow.`r`n" "ERROR"
        return $false
    }
    if ($workCode -ne 0 -or $indexCode -ne 0) {
        Append-Log "[ERROR] Could not verify tracked working-tree state.`r`n" "ERROR"
        return $false
    }
    return $true
}

function New-WorkingTreeBackup {
    param([string]$Reason="operation")
    $sourceRoot=(Get-Location).Path
    $parentDir=Split-Path -Parent $sourceRoot
    $repoFolder=Split-Path -Leaf $sourceRoot
    $snapshot=Join-Path $parentDir ("{0}_workingtree_{1}" -f $repoFolder,(Get-Date -Format "yyyyMMdd_HHmmss"))
    try {
        New-Item -ItemType Directory -Path $snapshot -Force -ErrorAction Stop | Out-Null
        foreach ($item in (Get-ChildItem -LiteralPath $sourceRoot -Force -ErrorAction Stop | Where-Object { $_.Name -notin @(".git","node_modules",".next","dist","build") })) {
            Copy-Item -LiteralPath $item.FullName -Destination $snapshot -Recurse -Force -ErrorAction Stop
        }
        Append-Log "[SUCCESS] Working-tree snapshot created before $Reason`: $snapshot`r`n" "SUCCESS"
        return $true
    } catch {
        Append-Log "[ERROR] Working-tree snapshot failed; $Reason blocked: $_`r`n" "ERROR"
        return $false
    }
}

function Test-CleanWorkingTree {
    $status=@(& git status --porcelain 2>$null)
    if ($LASTEXITCODE -ne 0) { Append-Log "[ERROR] Could not inspect working tree state.`r`n" "ERROR"; return $false }
    if ($status.Count -gt 0) {
        Append-Log "[BLOCKED] Working tree has staged, modified or untracked files. Save/commit/stash them manually before this operation.`r`n$($status -join "`r`n")`r`n" "ERROR"
        return $false
    }
    return $true
}

function Test-GitInProgressState {
    $gitDir = ".git"
    $hasMerge  = Test-Path (Join-Path $gitDir "MERGE_HEAD")
    $hasRebase = (Test-Path (Join-Path $gitDir "rebase-merge")) -or (Test-Path (Join-Path $gitDir "rebase-apply"))
    return ($hasMerge -or $hasRebase)
}

function Invoke-CustomSafeCommand {
    param([string]$cmdText)
    if (Test-DangerousCommand -CommandText $cmdText) {
        Append-Log "[ERROR] Dangerous command blocked.`r`n" "ERROR"
        [System.Windows.Forms.MessageBox]::Show("Dangerous command blocked.", "Security Protection", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Stop)
        return 126
    }

    $confirm = [System.Windows.Forms.MessageBox]::Show("Execute this exact custom command?`r`n`r`n$cmdText`r`n`r`nCustom commands can modify or delete data. Review it carefully.", "Confirm Custom Command", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { Append-Log "[CANCELLED] Custom command was not executed.`r`n" "WARNING"; return 130 }
    Append-Log "[INFO] Executing Custom Command (explicitly confirmed): $cmdText`r`n" "INFO"
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $hostExe = (Get-Process -Id $PID).Path
        if (-not $hostExe) { $hostExe = "powershell.exe" }
        $psi.FileName = $hostExe
        $encodedCommand = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($cmdText))
        $psi.Arguments = "-NoProfile -NonInteractive -EncodedCommand $encodedCommand"
        $psi.WorkingDirectory = (Get-Location).Path
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError  = $true
        $psi.CreateNoWindow = $true

        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        [void]$proc.Start()

        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()

        while (-not $proc.HasExited) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 40
        }
        $proc.WaitForExit()
        [System.Windows.Forms.Application]::DoEvents()

        $outText = $stdoutTask.GetAwaiter().GetResult()
        $errText = $stderrTask.GetAwaiter().GetResult()
        if (-not [string]::IsNullOrWhiteSpace($outText)) { Append-Log $outText "INFO" }
        if (-not [string]::IsNullOrWhiteSpace($errText)) {
            $lvl = if ($proc.ExitCode -ne 0) { "ERROR" } else { "INFO" }
            Append-Log $errText $lvl
        }
        return [int]$proc.ExitCode
    } catch {
        Append-Log "[ERROR] Command Error: $_`r`n" "ERROR"
        return 1
    }
}

$btnRun.Add_Click({
    $targetPath = $txtPath.Text.Trim()
    $gitUrl     = $txtGitUrl.Text.Trim()
    $subTask    = [string]$cmbSubTask.SelectedItem
    $userInput  = Get-UserInputClean
    $taskStatus = "SUCCESS"

    if ($cmbCategory.SelectedItem -like "*Help Manual*") {
        [System.Windows.Forms.MessageBox]::Show("This category is for documentation only.", "Information", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
        return
    }

    Save-AppConfig

    if ($subTask -like "*Clone Fresh Repository*") {
        $txtLogs.Clear()
        $cloneDestination = if ($userInput) { $userInput } else { $targetPath }
        $parentPath = Split-Path -Parent $cloneDestination
        if (-not [string]::IsNullOrEmpty($parentPath) -and -not (Test-Path $parentPath)) {
            New-Item -ItemType Directory -Path $parentPath -Force | Out-Null
        }
        $btnRun.Enabled = $false
        $btnRun.BackColor = [System.Drawing.Color]::Gray
        Set-ProgressState -Percent 15 -Status "Initializing Clone"
        try {
            Set-ProgressState -Percent 45 -Status "Cloning repository"
            $exitClone = Invoke-GitArgs -Arguments @("clone", $gitUrl, $cloneDestination) -Label "Cloning $gitUrl into $cloneDestination..."
            if ($exitClone -eq 0 -and (Test-Path $cloneDestination)) {
                $txtPath.Text = $cloneDestination
                Save-AppConfig
                Update-ProjectDashboard
                Set-ProgressState -Percent 100 -Status "Clone Complete"
                Append-Log "`r`n[SUCCESS] Cloned successfully.`r`n" "SUCCESS"
                Add-CommandHistory -TaskName $subTask -Status "SUCCESS"
            } else {
                Set-ProgressState -Percent 100 -Status "Clone Failed"
                Append-Log "`r`n[ERROR] Clone failed (Exit Code: $exitClone).`r`n" "ERROR"
                Add-CommandHistory -TaskName $subTask -Status "FAILED"
            }
        } finally {
            $btnRun.Enabled = $true
            $btnRun.BackColor = [System.Drawing.Color]::FromArgb(37, 99, 235)
        }
        return
    }

    if (-not (Test-Path $targetPath)) {
        $txtLogs.Clear()
        Append-Log "[ERROR] Path '$targetPath' does not exist!`r`n" "ERROR"
        Add-CommandHistory -TaskName $subTask -Status "FAILED"
        return
    }

    Ensure-GitSafeDirectory -RepoPath $targetPath
    Set-Location $targetPath
    $txtLogs.Clear()
    Set-ProgressState -Percent 5 -Status "Starting task"

    $requiresPushGuard = ($subTask -like "*Quick Push*" -or $subTask -like "*Push Feature Branch*" -or $subTask -like "*Merge Feature*" -or $subTask -like "*Clean Orphan Reset*" -or $subTask -like "*Delete GitHub Files*" -or $subTask -like "*Create and Push New Version Tag*" -or $subTask -like "*Delete Feature Branch*" -or $subTask -like "*Delete Version Tag*")
    if ($requiresPushGuard) {
        $allowFeature = ($subTask -like "*Push Feature Branch*" -or $subTask -like "*Merge Feature*" -or $subTask -like "*Delete Feature Branch*" -or $subTask -like "*Delete Version Tag*" -or $subTask -like "*Delete GitHub Files*")
        if (-not (Test-ProfilePushPreflight -TargetPath $targetPath -ExpectedBranch $global:PreferredBranch -AllowFeatureBranch:$allowFeature)) {
            Add-CommandHistory -TaskName $subTask -Status "BLOCKED"
            return
        }
    }
    Append-Log "[INFO] Path: $targetPath`r`n[GITHUB] Repo: $gitUrl`r`n" "INFO"
    Append-Log "[INFO] Action: $subTask`r`n---------------------------------------------------`r`n" "INFO"

    $btnRun.Enabled = $false
    $btnRun.BackColor = [System.Drawing.Color]::Gray

    try {
        if ($subTask -notlike "*Run Custom Manual Command*" -and
            $subTask -notlike "*Issue/PR Comments*" -and
            (Test-Path ".git") -and (Test-GitInProgressState)) {
            Append-Log "[BLOCKED] An unfinished merge/rebase exists. This console will not abort or alter it automatically. Resolve it manually, then retry.`r`n" "ERROR"
            $taskStatus = "BLOCKED"
            return
        }

        switch -Wildcard ($subTask) {
            "*Run Custom Manual Command*" {
                if (-not $userInput) {
                    Append-Log "[ERROR] Parameter box is empty!`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                Set-ProgressState -Percent 40 -Status "Running custom command"
                $code = Invoke-CustomSafeCommand -cmdText $userInput
                Set-ProgressState -Percent 100 -Status "Finished"
                if ($code -eq 130) { $taskStatus="CANCELLED" }
                elseif ($code -eq 126) { $taskStatus="BLOCKED" }
                elseif ($code -ne 0) {
                    Append-Log "`r`n[ERROR] Command exited with code $code.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                }
            }
            "*Switch to Existing Branch*" {
                $targetBranch = if ($userInput) { $userInput } else { "main" }
                Set-ProgressState -Percent 35 -Status "Fetching origin"
                if ((Invoke-GitArgs -Arguments @("fetch", "origin") -Label "Fetching remote branches...") -ne 0) {
                    Append-Log "`r`n[ERROR] git fetch failed.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                Set-ProgressState -Percent 75 -Status "Switching branch"
                $cCode = Invoke-GitArgs -Arguments @("checkout", $targetBranch) -Label "Switching to '$targetBranch'..."
                Set-ProgressState -Percent 100 -Status "Done"
                if ($cCode -ne 0) {
                    Append-Log "`r`n[ERROR] Branch switch failed (Exit Code: $cCode).`r`n" "ERROR"
                    $taskStatus = "FAILED"
                }
            }
            "*List All Available Branches*" {
                Set-ProgressState -Percent 40 -Status "Fetching branches"
                if ((Invoke-GitArgs -Arguments @("fetch", "origin") -Label "Fetching remote branches...") -ne 0) { $taskStatus="FAILED"; return }
                Set-ProgressState -Percent 85 -Status "Listing branches"
                if ((Invoke-GitArgs -Arguments @("branch", "-a")) -ne 0) { $taskStatus="FAILED"; return }
                Set-ProgressState -Percent 100 -Status "Done"
            }
            "*Verify & Update Git Identity*" {
                Set-ProgressState -Percent 50 -Status "Checking Git identity"
                Append-Log "Global User Name : $(& git config --global user.name)`r`n" "SUCCESS"
                Append-Log "Global User Email: $(& git config --global user.email)`r`n" "SUCCESS"
                if (Test-Path ".git") {
                    Append-Log "Local User Name  : $(& git config user.name)`r`n" "GIT"
                    Append-Log "Local User Email : $(& git config user.email)`r`n" "GIT"
                    [void](Invoke-GitArgs -Arguments @("remote", "-v"))
                }
                Set-ProgressState -Percent 100 -Status "Done"
            }
            "*Connect Local Folder*" {
                if (-not (Get-GitHubRepoSlug $gitUrl)) { Append-Log "[ERROR] Invalid GitHub repository URL.`r`n" "ERROR"; $taskStatus="FAILED"; return }
                Set-ProgressState -Percent 25 -Status "Initializing Git"
                if (-not (Test-Path ".git")) {
                    if ((Invoke-GitArgs -Arguments @("init") -Label "Initializing git repository...") -ne 0) { $taskStatus="FAILED"; return }
                }
                Ensure-GitSafeDirectory -RepoPath (Get-Location).Path
                $existingOriginRaw = (& git remote get-url origin 2>&1 | Out-String).Trim()
                $existingOrigin = if ($LASTEXITCODE -eq 0 -and $existingOriginRaw -match '^(https?://|git@|ssh://)') { $existingOriginRaw } else { "" }
                if ($existingOrigin -and (Get-GitHubRepoSlug $existingOrigin) -ine (Get-GitHubRepoSlug $gitUrl)) {
                    $remoteConfirm = [System.Windows.Forms.MessageBox]::Show("Replace existing origin?`r`nFROM: $existingOrigin`r`nTO: $gitUrl","Confirm Remote Change",[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Warning)
                    if ($remoteConfirm -ne [System.Windows.Forms.DialogResult]::Yes) { $taskStatus="CANCELLED"; return }
                }
                Set-ProgressState -Percent 60 -Status "Configuring remote"
                if ($existingOrigin) { $remoteCode=Invoke-GitArgs -Arguments @("remote","set-url","origin",$gitUrl) -Label "Updating origin remote..." }
                else { $remoteCode=Invoke-GitArgs -Arguments @("remote","add","origin",$gitUrl) -Label "Adding origin remote..." }
                if ($remoteCode -ne 0) { $taskStatus="FAILED"; return }
                Set-ProgressState -Percent 90 -Status "Setting preferred branch"
                if ((Invoke-GitArgs -Arguments @("branch","-M",$global:PreferredBranch) -Label "Setting preferred branch...") -ne 0) { $taskStatus="FAILED"; return }
                Set-ProgressState -Percent 100 -Status "Connected"
            }
            "*Quick Push*" {
                $msg = if ($userInput) { $userInput } else { "feat: project update" }
                $branch = (& git branch --show-current 2>$null | Out-String).Trim()
                if (-not $branch) {
                    Append-Log "[ERROR] Switch to a named branch before pushing.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                if (-not (Test-NoPreStagedChanges)) { $taskStatus="BLOCKED"; return }
                Set-ProgressState -Percent 20 -Status "Staging changes"
                if ((Invoke-GitArgs -Arguments @("add", "-A") -Label "Staging local changes...") -ne 0) { $taskStatus = "FAILED"; return }

                $sensitiveFiles = @(Get-StagedSensitiveFiles)
                if ($sensitiveFiles.Count -gt 0) {
                    & git reset 2>$null | Out-Null
                    Append-Log "[ERROR] Secret/sensitive files blocked from commit: $($sensitiveFiles -join ', ')`r`n" "ERROR"
                    [System.Windows.Forms.MessageBox]::Show("Sensitive file(s) detected and unstaged:`r`n$($sensitiveFiles -join "`r`n")`r`n`r`nAdd them to .gitignore before pushing.", "Secret Leak Protection", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Stop)
                    $taskStatus = "BLOCKED"
                    return
                }

                Set-ProgressState -Percent 40 -Status "Committing changes"
                if ((Invoke-GitArgs -Arguments @("commit", "-m", $msg) -Label "Creating local commit...") -ne 0) {
                    Append-Log "[ERROR] Commit failed or there were no staged changes. No push was attempted.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                $syncCode = Sync-And-PushBranch -branch $branch -StartPercent 55 -EndPercent 95
                if ($syncCode -eq 130) { $taskStatus="CANCELLED"; return }
                if ($syncCode -ne 0) {
                    Append-Log "[ERROR] The local commit is preserved. Resolve any rebase/auth issue, then push again.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                Set-ProgressState -Percent 100 -Status "Push Complete"
            }
            "*Clean Orphan Reset & Force Push*" {
                if (-not (Test-Path ".git")) {
                    [void](Invoke-GitArgs -Arguments @("init") -Label "Initializing git repository...")
                }
                Ensure-GitSafeDirectory -RepoPath (Get-Location).Path
                if (-not (Test-NoTrackedChanges)) { $taskStatus="BLOCKED"; return }
                if ($gitUrl) {
                    $existingOriginRaw = (& git remote get-url origin 2>&1 | Out-String).Trim()
                    $existingOrigin = if ($LASTEXITCODE -eq 0 -and $existingOriginRaw -match '^(https?://|git@|ssh://)') { $existingOriginRaw } else { "" }
                    if ($existingOrigin) {
                        & git remote set-url origin $gitUrl 2>$null
                    } else {
                        & git remote add origin $gitUrl 2>$null
                    }
                }
                $commitMsg = if ($userInput) { $userInput } else { "Replace all files with clean codebase" }

                Set-ProgressState -Percent 10 -Status "Creating safety backup"
                if (-not (New-AutomaticGitBackup -Reason "clean orphan reset")) {
                    $taskStatus = "FAILED"
                    return
                }
                if (-not (New-WorkingTreeBackup -Reason "clean orphan reset")) {
                    $taskStatus = "FAILED"
                    return
                }

                Set-ProgressState -Percent 25 -Status "Checking git status"
                [void](Invoke-GitArgs -Arguments @("status", "-s") -Label "Checking working tree status...")

                $confirmReset = [System.Windows.Forms.MessageBox]::Show(
                    ("WARNING: This will create a fresh orphan branch, replace local '$global:PreferredBranch', and FORCE PUSH (git push -f origin $global:PreferredBranch) to:`r`n$gitUrl`r`n`r`nDo you want to continue?"),
                    "Confirm Clean Orphan Reset & Force Push",
                    [System.Windows.Forms.MessageBoxButtons]::YesNo,
                    [System.Windows.Forms.MessageBoxIcon]::Warning
                )
                if ($confirmReset -ne [System.Windows.Forms.DialogResult]::Yes) {
                    Append-Log "[WARNING] Clean orphan reset cancelled by user.`r`n" "WARNING"
                    $taskStatus = "CANCELLED"
                    return
                }

                $currentBranch = (& git branch --show-current 2>$null | Out-String).Trim()
                Set-ProgressState -Percent 40 -Status "Preparing orphan branch clean-main"
                if ($currentBranch -eq "clean-main") {
                    Append-Log "[GIT] Already on orphan branch 'clean-main'; continuing directly...`r`n" "GIT"
                } else {
                    & git branch -D clean-main 2>$null | Out-Null
                    if ((Invoke-GitArgs -Arguments @("checkout", "--orphan", "clean-main") -Label "Creating orphan branch clean-main...") -ne 0) {
                        $taskStatus = "FAILED"
                        return
                    }
                }

                Set-ProgressState -Percent 55 -Status "Staging all clean files"
                if ((Invoke-GitArgs -Arguments @("add", "-A") -Label "Staging current files according to .gitignore...") -ne 0) {
                    $taskStatus = "FAILED"
                    return
                }

                $sensitiveFiles = @(Get-StagedSensitiveFiles)
                if ($sensitiveFiles.Count -gt 0) {
                    & git reset 2>$null | Out-Null
                    Append-Log "[ERROR] Secret/sensitive files blocked: $($sensitiveFiles -join ', ')`r`n" "ERROR"
                    [System.Windows.Forms.MessageBox]::Show("Sensitive file(s) detected in staging:`r`n$($sensitiveFiles -join "`r`n")`r`n`r`nOperation stopped so secrets are not pushed to GitHub.", "Secret Leak Protection", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Stop)
                    $taskStatus = "BLOCKED"
                    return
                }

                Set-ProgressState -Percent 70 -Status "Creating fresh commit"
                if ((Invoke-GitArgs -Arguments @("commit", "-m", $commitMsg) -Label "Creating clean commit...") -ne 0) {
                    Append-Log "[ERROR] Commit failed. No force push was attempted.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }

                Set-ProgressState -Percent 82 -Status "Replacing local main branch"
                & git show-ref --verify --quiet "refs/heads/$global:PreferredBranch"
                if ($LASTEXITCODE -eq 0) {
                    if ((Invoke-GitArgs -Arguments @("branch", "-D", $global:PreferredBranch) -Label "Replacing local preferred branch...") -ne 0) { $taskStatus="FAILED"; return }
                }
                if ((Invoke-GitArgs -Arguments @("branch", "-m", $global:PreferredBranch) -Label "Renaming orphan branch to preferred branch...") -ne 0) {
                    $taskStatus = "FAILED"
                    return
                }

                Set-ProgressState -Percent 95 -Status "Force pushing to origin/$global:PreferredBranch"
                if ((Invoke-GitArgs -Arguments @("push", "-f", "-u", "origin", $global:PreferredBranch) -Label "Force pushing clean preferred branch...") -ne 0) {
                    Append-Log "[ERROR] Force push failed. Check remote URL or GitHub permissions.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }

                Set-ProgressState -Percent 100 -Status "Clean Orphan Force Push Complete"
                Append-Log "[SUCCESS] Clean preferred branch '$global:PreferredBranch' force-pushed to GitHub successfully.`r`n" "SUCCESS"
            }
            "*Step 1: Create & Switch*" {
                $branch = if ($userInput) { $userInput } else { "feature-testing" }
                Set-ProgressState -Percent 50 -Status "Creating branch $branch"
                if ((Invoke-GitArgs -Arguments @("checkout", "-b", $branch) -Label "Creating branch '$branch'...") -ne 0) {
                    Append-Log "`r`n[ERROR] Failed to create branch.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                } else {
                    Set-ProgressState -Percent 100 -Status "Branch Created"
                }
            }
            "*Step 2: Push Feature Branch*" {
                $branch = (& git branch --show-current 2>$null | Out-String).Trim()
                if (-not $branch) { Append-Log "[ERROR] No active branch.`r`n" "ERROR"; $taskStatus = "FAILED"; return }
                $msg = if ($userInput) { $userInput } else { "feat: testing new features" }
                if (-not (Test-NoPreStagedChanges)) { $taskStatus="BLOCKED"; return }
                Set-ProgressState -Percent 20 -Status "Staging feature changes"
                if ((Invoke-GitArgs -Arguments @("add", "-A") -Label "Staging feature branch changes...") -ne 0) { $taskStatus = "FAILED"; return }

                $sensitiveFiles = @(Get-StagedSensitiveFiles)
                if ($sensitiveFiles.Count -gt 0) {
                    & git reset 2>$null | Out-Null
                    Append-Log "[ERROR] Secret/sensitive files blocked: $($sensitiveFiles -join ', ')`r`n" "ERROR"
                    $taskStatus = "BLOCKED"
                    return
                }

                Set-ProgressState -Percent 40 -Status "Committing feature changes"
                if ((Invoke-GitArgs -Arguments @("commit", "-m", $msg) -Label "Creating feature branch commit...") -ne 0) {
                    Append-Log "[ERROR] Commit failed or there were no staged changes. No push was attempted.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                $syncCode = Sync-And-PushBranch -branch $branch -StartPercent 55 -EndPercent 95
                if ($syncCode -eq 130) { $taskStatus="CANCELLED"; return }
                if ($syncCode -ne 0) {
                    Append-Log "[ERROR] Feature branch commit is preserved. Resolve any rebase/auth issue, then push again.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                Set-ProgressState -Percent 100 -Status "Feature Pushed"
            }
            "*Step 3: Merge Feature*" {
                $targetBranch = if ($userInput) { $userInput } else { "feature-testing" }
                Set-ProgressState -Percent 20 -Status "Switching to main"
                if ((Invoke-GitArgs -Arguments @("checkout", $global:PreferredBranch) -Label "Switching to preferred branch...") -ne 0) { Append-Log "`r`n[ERROR] Checkout main failed.`r`n" "ERROR"; $taskStatus = "FAILED"; return }
                Set-ProgressState -Percent 45 -Status "Syncing main with origin"
                if ((Invoke-GitArgs -Arguments @("pull", "--rebase", "origin", $global:PreferredBranch) -Label "Syncing main with GitHub before merge...") -ne 0) {
                    Append-Log "[ERROR] Main branch could not be synchronized. Resolve the issue before merging.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                Set-ProgressState -Percent 70 -Status "Merging $targetBranch"
                if ((Invoke-GitArgs -Arguments @("merge", $targetBranch) -Label "Merging '$targetBranch' into main...") -ne 0) { Append-Log "`r`n[ERROR] Merge failed/conflict.`r`n" "ERROR"; $taskStatus = "FAILED"; return }
                Set-ProgressState -Percent 90 -Status "Pushing main"
                if ((Invoke-GitArgs -Arguments @("push", "origin", $global:PreferredBranch) -Label "Pushing merged preferred branch...") -ne 0) {
                    Append-Log "[ERROR] Push failed. Sync main with origin and retry.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                Set-ProgressState -Percent 100 -Status "Merge & Push Complete"
            }
            "*Step 4: Delete Feature Branch*" {
                $targetBranch = if ($userInput) { $userInput } else { "feature-testing" }
                if ($targetBranch -ieq $global:PreferredBranch -or $targetBranch -eq "main" -or $targetBranch -eq "master") {
                    Append-Log "[ERROR] Protected branch cannot be deleted.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                if (-not (Test-CleanWorkingTree)) { $taskStatus="BLOCKED"; return }
                $branchConfirm = [System.Windows.Forms.MessageBox]::Show("Delete branch '$targetBranch' locally and from origin?`r`nThis cannot be undone on the remote.", "Confirm Branch Deletion", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
                if ($branchConfirm -ne [System.Windows.Forms.DialogResult]::Yes) { $taskStatus = "CANCELLED"; Append-Log "[CANCELLED] Branch deletion cancelled.`r`n" "WARNING"; return }
                Set-ProgressState -Percent 20 -Status "Creating automatic Git backup"
                if (-not (New-AutomaticGitBackup -Reason "branch deletion")) {
                    $taskStatus = "FAILED"
                    return
                }
                Set-ProgressState -Percent 45 -Status "Switching to preferred branch"
                if ((Invoke-GitArgs -Arguments @("checkout", $global:PreferredBranch) -Label "Switching to preferred branch...") -ne 0) { $taskStatus="FAILED"; return }
                Set-ProgressState -Percent 70 -Status "Deleting local branch"
                if ((Invoke-GitArgs -Arguments @("branch", "-d", $targetBranch) -Label "Deleting local branch '$targetBranch'...") -ne 0) {
                    $taskStatus = "FAILED"
                    return
                }
                Set-ProgressState -Percent 90 -Status "Deleting remote branch"
                if ((Invoke-GitArgs -Arguments @("push", "origin", "--delete", $targetBranch) -Label "Deleting remote branch '$targetBranch'...") -ne 0) {
                    $taskStatus = "FAILED"
                }
                Set-ProgressState -Percent 100 -Status "Branch Deletion Complete"
            }
            "*Create and Push New Version Tag*" {
                $tag = if ($userInput) { $userInput } else { "v1.0.0" }
                Set-ProgressState -Percent 40 -Status "Creating tag $tag"
                if ((Invoke-GitArgs -Arguments @("tag", "-a", $tag, "-m", "Release $tag") -Label "Creating tag $tag...") -eq 0) {
                    Set-ProgressState -Percent 80 -Status "Pushing tag $tag"
                    if ((Invoke-GitArgs -Arguments @("push", "origin", $global:PreferredBranch, "refs/tags/$tag") -Label "Pushing tag $tag...") -ne 0) { $taskStatus = "FAILED" }
                } else {
                    $taskStatus = "FAILED"
                }
                Set-ProgressState -Percent 100 -Status "Tag Operation Complete"
            }
            "*Delete Version Tag*" {
                $tag = if ($userInput) { $userInput } else { "v1.0.0" }
                $tagConfirm = [System.Windows.Forms.MessageBox]::Show("Delete local tag '$tag' and remote tag origin/$tag?", "Confirm Tag Deletion", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
                if ($tagConfirm -ne [System.Windows.Forms.DialogResult]::Yes) { $taskStatus = "CANCELLED"; Append-Log "[CANCELLED] Tag deletion cancelled.`r`n" "WARNING"; return }
                Set-ProgressState -Percent 20 -Status "Creating automatic Git backup"
                if (-not (New-AutomaticGitBackup -Reason "tag deletion")) {
                    $taskStatus = "FAILED"
                    return
                }
                Set-ProgressState -Percent 55 -Status "Deleting local tag"
                if ((Invoke-GitArgs -Arguments @("tag", "-d", $tag) -Label "Deleting local tag '$tag'...") -ne 0) { $taskStatus = "FAILED"; return }
                Set-ProgressState -Percent 85 -Status "Deleting remote tag"
                if ((Invoke-GitArgs -Arguments @("push", "origin", "--delete", $tag) -Label "Deleting remote tag '$tag'...") -ne 0) { $taskStatus = "FAILED" }
                Set-ProgressState -Percent 100 -Status "Tag Deletion Complete"
            }
            "*Rollback Code*" {
                $ver = if ($userInput) { $userInput } else { "v1.0.0" }
                if (-not (Test-CleanWorkingTree)) { $taskStatus="BLOCKED"; return }
                Set-ProgressState -Percent 20 -Status "Creating automatic Git backup"
                if (-not (New-AutomaticGitBackup -Reason "rollback")) {
                    $taskStatus = "FAILED"
                    return
                }
                Set-ProgressState -Percent 50 -Status "Fetching tags"
                if ((Invoke-GitArgs -Arguments @("fetch", "--tags") -Label "Fetching tags...") -ne 0) { $taskStatus="FAILED"; return }
                Set-ProgressState -Percent 85 -Status "Checking out $ver"
                if ((Invoke-GitArgs -Arguments @("checkout", $ver) -Label "Checking out tag/commit '$ver'...") -ne 0) {
                    Append-Log "`r`n[ERROR] Rollback failed.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                }
                Set-ProgressState -Percent 100 -Status "Rollback Complete"
            }
            "*Return Back to Latest Main Branch*" {
                Set-ProgressState -Percent 60 -Status "Switching to main"
                if ((Invoke-GitArgs -Arguments @("checkout", $global:PreferredBranch) -Label "Switching back to preferred branch...") -ne 0) {
                    Append-Log "`r`n[ERROR] Checkout main failed.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                }
                Set-ProgressState -Percent 100 -Status "Done"
            }
            "*Clean Build Check*" {
                Set-ProgressState -Percent 20 -Status "Cleaning generated build folders"
                try {
                    if (Test-Path ".next") { Remove-Item -LiteralPath ".next" -Recurse -Force -ErrorAction Stop }
                    if (Test-Path "dist") { Remove-Item -LiteralPath "dist" -Recurse -Force -ErrorAction Stop }
                } catch {
                    Append-Log "[ERROR] Could not clean generated build folders: $_`r`n" "ERROR"
                    $taskStatus="FAILED"
                    return
                }
                Set-ProgressState -Percent 50 -Status "Running npm run build"
                $npmBin = (Get-Command "npm.cmd","npm" -ErrorAction SilentlyContinue | Select-Object -First 1).Source
                if (-not $npmBin) { Append-Log "[ERROR] npm not found in PATH.`r`n" "ERROR"; $taskStatus = "FAILED"; return }
                if ((Invoke-ProcessWithEvents -FilePath $npmBin -Arguments @("run", "build") -Label "Running npm run build..." -LogCategory "BUILD") -ne 0) {
                    Append-Log "`r`n[ERROR] Build failed.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                }
                Set-ProgressState -Percent 100 -Status "Build Check Complete"
            }
            "*Start Local Dev Server*" {
                Set-ProgressState -Percent 50 -Status "Launching dev server"
                if (-not (Get-Command "npm.cmd","npm" -ErrorAction SilentlyContinue)) { Append-Log "[ERROR] npm not found in PATH.`r`n" "ERROR"; $taskStatus="FAILED"; return }
                $devCommand = 'cd /d "' + $targetPath + '" && npm run dev'
                Start-Process -FilePath $env:ComSpec -ArgumentList @("/k",$devCommand)
                Append-Log "[BUILD] Started dev server in a new Command Prompt window.`r`n" "BUILD"
                Set-ProgressState -Percent 100 -Status "Server Launched"
            }
            "*Pull Latest Updates*" {
                Set-ProgressState -Percent 45 -Status "Pulling latest updates"
                if ((Invoke-GitArgs -Arguments @("pull", "--rebase", "origin", $global:PreferredBranch) -Label "Pulling latest updates...") -ne 0) {
                    Append-Log "`r`n[ERROR] Pull/Rebase failed.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                }
                Set-ProgressState -Percent 100 -Status "Pull Complete"
            }
            "*View Full Git Log*" {
                Set-ProgressState -Percent 30 -Status "Reading status"
                if ((Invoke-GitArgs -Arguments @("status", "-s")) -ne 0) { $taskStatus="FAILED"; return }
                Set-ProgressState -Percent 65 -Status "Reading commit graph"
                if ((Invoke-GitArgs -Arguments @("log", "-n", "5", "--oneline", "--graph", "--decorate")) -ne 0) { $taskStatus="FAILED"; return }
                Set-ProgressState -Percent 90 -Status "Reading tags"
                if ((Invoke-GitArgs -Arguments @("tag", "--sort=-creatordate")) -ne 0) { $taskStatus="FAILED"; return }
                Set-ProgressState -Percent 100 -Status "Done"
            }
            "*Reinstall Node Modules*" {
                Set-ProgressState -Percent 30 -Status "Running npm install"
                $npmBin = (Get-Command "npm.cmd","npm" -ErrorAction SilentlyContinue | Select-Object -First 1).Source
                if (-not $npmBin) { Append-Log "[ERROR] npm not found in PATH.`r`n" "ERROR"; $taskStatus = "FAILED"; return }
                if ((Invoke-ProcessWithEvents -FilePath $npmBin -Arguments @("install") -Label "Running npm install..." -LogCategory "BUILD") -ne 0) {
                    Append-Log "`r`n[ERROR] npm install failed.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                }
                Set-ProgressState -Percent 100 -Status "Install Complete"
            }
            "*Delete GitHub Files*" {
                $filePaths = @(Get-UserInputLines | Select-Object -Unique)
                if ($filePaths.Count -eq 0) {
                    Append-Log "[ERROR] Enter one tracked repository-relative file path per line.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }

                Set-ProgressState -Percent 15 -Status "Validating repository & files"
                $repoRoot = (& git rev-parse --show-toplevel 2>$null | Out-String).Trim()
                if ($LASTEXITCODE -ne 0 -or -not $repoRoot) {
                    Append-Log "[ERROR] The selected folder is not inside a Git repository.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                Set-Location $repoRoot

                $repoSlug = Get-GitHubRepoSlug -url $gitUrl
                if (-not $repoSlug) {
                    Append-Log "[ERROR] Enter a valid github.com repository URL.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                $originUrl = (& git remote get-url origin 2>$null | Out-String).Trim()
                $originExitCode = $LASTEXITCODE
                if ($originExitCode -ne 0 -or (Get-GitHubRepoSlug -url $originUrl) -ine $repoSlug) {
                    Append-Log "[ERROR] The configured origin does not match the GitHub repository URL above.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }

                & git diff --cached --quiet
                if ($LASTEXITCODE -eq 1) {
                    Append-Log "[ERROR] Commit or unstage existing staged changes first.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                } elseif ($LASTEXITCODE -ne 0) {
                    Append-Log "[ERROR] Could not check the repository's staged changes.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }

                $validatedPaths = @()
                foreach ($path in $filePaths) {
                    $relativePath = $path.Replace('\', '/')
                    if ([System.IO.Path]::IsPathRooted($path) -or
                        $relativePath -match '(^|/)\.\.?(/|$)' -or
                        $relativePath -match '(^|/)\.git(/|$)') {
                        Append-Log "[ERROR] Unsafe repository-relative path: $path`r`n" "ERROR"
                        $taskStatus = "FAILED"
                        return
                    }

                    $trackedPaths = @(& git ls-files -- ":(literal)$relativePath" 2>$null)
                    if ($LASTEXITCODE -ne 0 -or $trackedPaths.Count -ne 1 -or $trackedPaths[0] -ine $relativePath) {
                        Append-Log "[ERROR] File is not an exact tracked file in this repository: $path`r`n" "ERROR"
                        $taskStatus = "FAILED"
                        return
                    }
                    $validatedPaths += $relativePath
                }

                $branch = (& git branch --show-current 2>$null | Out-String).Trim()
                if ($LASTEXITCODE -ne 0 -or -not $branch) {
                    Append-Log "[ERROR] Switch to a named branch before deleting files.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }

                $confirmMessage = "The following tracked files will be deleted, committed, and pushed to origin/${branch}:`r`n`r`n$($validatedPaths -join "`r`n")`r`n`r`nProceed?"
                $confirm = [System.Windows.Forms.MessageBox]::Show(
                    $confirmMessage,
                    "Confirm GitHub File Deletion",
                    [System.Windows.Forms.MessageBoxButtons]::YesNo,
                    [System.Windows.Forms.MessageBoxIcon]::Warning
                )
                if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) {
                    Append-Log "[WARNING] File deletion cancelled by user.`r`n" "WARNING"
                    $taskStatus = "CANCELLED"
                    return
                }
                if (-not (New-AutomaticGitBackup -Reason "tracked file deletion")) {
                    Append-Log "[BLOCKED] Backup failed; no files were deleted.`r`n" "ERROR"
                    $taskStatus="BLOCKED"
                    return
                }

                Set-ProgressState -Percent 40 -Status "Removing tracked files"
                foreach ($path in $validatedPaths) {
                    if ((Invoke-GitArgs -Arguments @("rm", "--", ":(literal)$path") -Label "Removing $path...") -ne 0) {
                        Append-Log "[ERROR] Stopped: Git could not remove '$path'. No commit or push was attempted.`r`n" "ERROR"
                        $taskStatus = "FAILED"
                        return
                    }
                }
                Set-ProgressState -Percent 65 -Status "Committing file deletions"
                if ((Invoke-GitArgs -Arguments @("commit", "-m", "chore: delete selected files") -Label "Committing selected file deletions...") -ne 0) {
                    Append-Log "[ERROR] Commit failed. The staged deletions remain local; no push was attempted.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                $syncCode = Sync-And-PushBranch -branch $branch -StartPercent 75 -EndPercent 95
                if ($syncCode -eq 130) { $taskStatus="CANCELLED"; return }
                if ($syncCode -ne 0) {
                    Append-Log "[ERROR] Push failed. The commit remains local.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                Set-ProgressState -Percent 100 -Status "File Deletion Complete"
                Append-Log "[SUCCESS] Selected files were deleted, committed, and pushed successfully.`r`n" "SUCCESS"
            }
            "*List Issue/PR Comments*" {
                $issueNumbers = @(Get-UserInputLines)
                if ($issueNumbers.Count -ne 1 -or $issueNumbers[0] -notmatch '^[1-9]\d*$') {
                    Append-Log "[ERROR] Enter exactly one positive issue or pull-request number.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                $repoSlug = Get-GitHubRepoSlug -url $gitUrl
                if (-not $repoSlug) {
                    Append-Log "[ERROR] Enter a valid github.com repository URL.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                Set-ProgressState -Percent 30 -Status "Checking GitHub CLI auth"
                if ((Invoke-GhChecked -Arguments @("auth", "status") -Label "Checking GitHub CLI authentication...") -ne 0) {
                    Append-Log "[ERROR] Authenticate with 'gh auth login' and retry.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }

                Set-ProgressState -Percent 70 -Status "Fetching comments"
                $commentQuery = '.[] | "\(.id)\t@\(.user.login)\t\(.created_at)\t\(.body | gsub("[\r\n]"; " ") | .[0:120])"'
                $apiPath = "repos/$repoSlug/issues/$($issueNumbers[0])/comments"
                if ((Invoke-GhChecked -Arguments @("api", $apiPath, "--paginate", "--jq", $commentQuery) -Label "Listing conversation comments (issue/PR $($issueNumbers[0]))...") -ne 0) {
                    Append-Log "[ERROR] Could not list comments. Check repository access and the issue/PR number.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                }
                Set-ProgressState -Percent 100 -Status "Done"
            }
            "*Delete Issue/PR Comments*" {
                $commentIds = @(Get-UserInputLines | Select-Object -Unique)
                if ($commentIds.Count -eq 0 -or @($commentIds | Where-Object { $_ -notmatch '^[1-9]\d*$' }).Count -gt 0) {
                    Append-Log "[ERROR] Enter one or more positive numeric comment IDs, one per line.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                $repoSlug = Get-GitHubRepoSlug -url $gitUrl
                if (-not $repoSlug) {
                    Append-Log "[ERROR] Enter a valid github.com repository URL.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }
                Set-ProgressState -Percent 20 -Status "Checking GitHub CLI auth"
                if ((Invoke-GhChecked -Arguments @("auth", "status") -Label "Checking GitHub CLI authentication...") -ne 0) {
                    Append-Log "[ERROR] Authenticate with 'gh auth login' and retry.`r`n" "ERROR"
                    $taskStatus = "FAILED"
                    return
                }

                Set-ProgressState -Percent 40 -Status "Verifying comment IDs"
                foreach ($commentId in $commentIds) {
                    $commentPath = "repos/$repoSlug/issues/comments/$commentId"
                    $commentOutput = (& gh api $commentPath --jq '.id' 2>&1 | Out-String).Trim()
                    $lookupExitCode = $LASTEXITCODE
                    if (-not [string]::IsNullOrWhiteSpace($commentOutput)) { Append-Log "$commentOutput`r`n" "GITHUB" }
                    if ($lookupExitCode -ne 0 -or $commentOutput -ne $commentId) {
                        Append-Log "[ERROR] Comment ID $commentId was not found or is not accessible in $repoSlug. Nothing was deleted.`r`n" "ERROR"
                        $taskStatus = "FAILED"
                        return
                    }
                }

                $confirmMessage = "Permanently delete these issue/PR conversation comment IDs from $repoSlug?`r`n`r`n$($commentIds -join ', ')`r`n`r`nThis cannot be undone."
                $confirm = [System.Windows.Forms.MessageBox]::Show(
                    $confirmMessage,
                    "Confirm GitHub Comment Deletion",
                    [System.Windows.Forms.MessageBoxButtons]::YesNo,
                    [System.Windows.Forms.MessageBoxIcon]::Warning
                )
                if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) {
                    Append-Log "[WARNING] Comment deletion cancelled by user.`r`n" "WARNING"
                    $taskStatus = "CANCELLED"
                    return
                }

                $idx = 0
                foreach ($commentId in $commentIds) {
                    $idx++
                    $pct = 45 + [int](($idx / $commentIds.Count) * 50)
                    Set-ProgressState -Percent $pct -Status "Deleting comment $commentId"
                    $commentPath = "repos/$repoSlug/issues/comments/$commentId"
                    if ((Invoke-GhChecked -Arguments @("api", $commentPath, "-X", "DELETE") -Label "Deleting comment ID $commentId...") -ne 0) {
                        Append-Log "[ERROR] Stopped after failure.`r`n" "ERROR"
                        $taskStatus = "FAILED"
                        return
                    }
                }
                Set-ProgressState -Percent 100 -Status "Comment Deletion Complete"
                Append-Log "[SUCCESS] Selected issue/PR conversation comments deleted successfully.`r`n" "SUCCESS"
            }
        }
    }
    catch {
        Append-Log "[ERROR] EXCEPTION: $_`r`n" "ERROR"
        $taskStatus = "FAILED"
    }
    finally {
        Add-CommandHistory -TaskName $subTask -Status $taskStatus
        Update-ProjectDashboard
        Update-GitHubAuthBadge
        $finalLogType = if ($taskStatus -eq "SUCCESS") { "SUCCESS" } elseif ($taskStatus -eq "WARNING") { "WARNING" } elseif ($taskStatus -eq "CANCELLED") { "WARNING" } else { "ERROR" }
        Append-Log "`r`n---------------------------------------------------`r`n[$taskStatus] Task Execution Finished.`r`n" $finalLogType
        $btnRun.Enabled = $true
        $btnRun.BackColor = [System.Drawing.Color]::FromArgb(37, 99, 235)
    }
})

# ==============================================================================
# SECTION 14: V10 PROFILE STORE, MANAGER, AUTH GUARDS & ATOMIC PERSISTENCE
# ==============================================================================
function Add-CommandHistory {
    param([string]$TaskName,[string]$Status)
    $items=@()
    if(Test-Path $global:HistoryFilePath) {
        try {
            $raw=Get-Content -LiteralPath $global:HistoryFilePath -Raw -ErrorAction Stop
            if(-not [string]::IsNullOrWhiteSpace($raw)) {
                $parsed=ConvertFrom-Json -InputObject $raw -ErrorAction Stop
                $items=@($parsed)
            }
        } catch {
            $corrupt="$($global:HistoryFilePath).corrupt_$(Get-Date -Format 'yyyyMMdd_HHmmss_fff').bak"
            try { Move-Item -LiteralPath $global:HistoryFilePath -Destination $corrupt -Force -ErrorAction Stop }
            catch { Append-Log "[ERROR] history.json is corrupt and could not be preserved: $_`r`n" "ERROR"; return }
            Append-Log "[WARNING] Corrupt history preserved as $corrupt. A new history file will be started.`r`n" "WARNING"
            $items=@()
        }
    }
    $active=Get-ActiveProfile
    $entry=[PSCustomObject]@{
        Date=(Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        ProfileId=$global:ActiveProfileId
        ProfileName=$(if($active){$active.DisplayName}else{""})
        Task=$TaskName
        Status=$Status
    }
    $items=@($entry)+$items
    if($items.Count -gt 250){$items=@($items | Select-Object -First 250)}
    try { Write-JsonAtomic -Path $global:HistoryFilePath -Data @($items) }
    catch { Append-Log "[ERROR] Execution history could not be saved: $_`r`n" "ERROR" }
}

function Write-JsonAtomic {
    param([string]$Path, [object]$Data)
    $directory = Split-Path -Parent $Path
    if (-not (Test-Path $directory)) { New-Item -ItemType Directory -Path $directory -Force | Out-Null }
    $json = ConvertTo-Json -InputObject $Data -Depth 10
    $tmp = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    $utf8 = New-Object System.Text.UTF8Encoding -ArgumentList $false
    [System.IO.File]::WriteAllText($tmp, $json, $utf8)
    if (Test-Path $Path) {
        $backup = "$Path.bak"
        try { Copy-Item -LiteralPath $Path -Destination $backup -Force } catch {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            throw "Backup failed for $Path. Original file was not overwritten. $_"
        }
    }
    try {
        if (Test-Path $Path) { [System.IO.File]::Replace($tmp, $Path, $null) }
        else { Move-Item -LiteralPath $tmp -Destination $Path -Force }
    } catch {
        try {
            if (Test-Path $tmp) {
                Move-Item -LiteralPath $tmp -Destination $Path -Force -ErrorAction Stop
            }
        } catch {
            if (Test-Path $tmp) { Move-Item -LiteralPath $tmp -Destination "$Path.new" -Force -ErrorAction SilentlyContinue }
            throw "Atomic replacement failed. Original file was retained; candidate may be at $Path.new. $_"
        }
    }
}

function New-ProfileObject {
    param(
        [string]$DisplayName, [string]$GitHubAccountUsername,
        [string]$GitCommitUsername, [string]$GitCommitEmail,
        [string]$RepositoryUrl, [string]$ProjectDirectory,
        [string]$PreferredBranch = "main",
        [string]$SupabaseProjectRef = ""
    )
    [PSCustomObject]@{
        ProfileId = [guid]::NewGuid().ToString()
        DisplayName = $DisplayName.Trim()
        GitHubAccountUsername = $GitHubAccountUsername.Trim()
        GitCommitUsername = $GitCommitUsername.Trim()
        GitCommitEmail = $GitCommitEmail.Trim()
        RepositoryUrl = $RepositoryUrl.Trim()
        ProjectDirectory = $ProjectDirectory.Trim()
        PreferredBranch = $(if ($PreferredBranch.Trim()) { $PreferredBranch.Trim() } else { "main" })
        SupabaseProjectRef = $SupabaseProjectRef.Trim()
        LastSelectedDate = (Get-Date).ToString("o")
        LastUsedDate = $null
    }
}

function Initialize-ProfileStore {
    $global:Profiles = @()
    if (Test-Path $global:ProfilesFilePath) {
        try {
            $raw = Get-Content -LiteralPath $global:ProfilesFilePath -Raw -ErrorAction Stop
            if ([string]::IsNullOrWhiteSpace($raw)) { throw "profiles.json is empty." }
            $loaded = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
            foreach ($p in @($loaded)) {
                if (-not $p.ProfileId -or -not $p.DisplayName) { throw "A profile is missing ProfileId or DisplayName." }
                $global:Profiles += [PSCustomObject]@{
                    ProfileId = [string]$p.ProfileId
                    DisplayName = [string]$p.DisplayName
                    GitHubAccountUsername = [string]$p.GitHubAccountUsername
                    GitCommitUsername = [string]$p.GitCommitUsername
                    GitCommitEmail = [string]$p.GitCommitEmail
                    RepositoryUrl = [string]$p.RepositoryUrl
                    ProjectDirectory = [string]$p.ProjectDirectory
                    PreferredBranch = $(if ($p.PreferredBranch) { [string]$p.PreferredBranch } else { "main" })
                    SupabaseProjectRef = $(if ($p.SupabaseProjectRef) { [string]$p.SupabaseProjectRef } elseif ([string]$p.DisplayName -eq "AttendancePro") { [string]$global:DefaultProjectRef } else { "" })
                    LastSelectedDate = [string]$p.LastSelectedDate
                    LastUsedDate = [string]$p.LastUsedDate
                }
            }
        } catch {
            $corrupt = "$($global:ProfilesFilePath).corrupt_$(Get-Date -Format 'yyyyMMdd_HHmmss_fff').bak"
            try { Move-Item -LiteralPath $global:ProfilesFilePath -Destination $corrupt -Force } catch {}
            [System.Windows.Forms.MessageBox]::Show("profiles.json could not be read and was preserved as:`r`n$corrupt`r`n`r`nDetails: $_", "Profile Store Recovery", "OK", "Error") | Out-Null
            $global:Profiles = @()
        }
    }
    if ($global:Profiles.Count -eq 0) {
        $global:Profiles = @(
            [PSCustomObject]@{
                ProfileId = "c98f07b1-e546-4f46-88cb-9ac3d67cb0a2"
                DisplayName = "AttendancePro"
                GitHubAccountUsername = "modernenterprises92"
                GitCommitUsername = "modernenterprises92"
                GitCommitEmail = "modernenterprises92@gmail.com"
                RepositoryUrl = "https://github.com/modernenterprises92/AttendancePro.git"
                ProjectDirectory = "F:\destop\Attendance Pro Enterprise"
                PreferredBranch = "main"
                SupabaseProjectRef = $global:DefaultProjectRef
                LastSelectedDate = "2026-12-21T01:51:33.0656523+05:30"
                LastUsedDate = "2026-12-21T01:51:33.0813107+05:30"
            },
            [PSCustomObject]@{
                ProfileId = "fe11fdb6-3199-45fe-b52c-9598bd405fc5"
                DisplayName = "WinToolsPro"
                GitHubAccountUsername = "wazahul"
                GitCommitUsername = "wazahul"
                GitCommitEmail = "wazahul@gmail.com"
                RepositoryUrl = "https://github.com/wazahul/winToolsTest.git"
                ProjectDirectory = "F:\destop\WinToolsPro_v3.4.4_Audit_Patch_NewAcount"
                PreferredBranch = "main"
                SupabaseProjectRef = ""
                LastSelectedDate = "2026-12-21T00:56:05.2385717+05:30"
                LastUsedDate = ""
            }
        )
        Save-Profiles
    }
}

function Save-Profiles {
    Write-JsonAtomic -Path $global:ProfilesFilePath -Data @($global:Profiles)
}

function Get-ActiveProfile {
    if (-not $global:ActiveProfileId) { return $null }
    return ($global:Profiles | Where-Object { $_.ProfileId -eq $global:ActiveProfileId } | Select-Object -First 1)
}

function Refresh-ProfileDropdown {
    $global:IsInitializing = $true
    try {
        $cmbPreset.Items.Clear()
        foreach ($p in $global:Profiles) {
            [void]$cmbPreset.Items.Add(("{0}  |  {1}  |  {2}" -f $p.DisplayName,$p.GitHubAccountUsername,$p.ProjectDirectory))
        }
        $idx = -1
        for ($i=0; $i -lt $global:Profiles.Count; $i++) {
            if ($global:Profiles[$i].ProfileId -eq $global:ActiveProfileId) { $idx = $i; break }
        }
        if ($idx -ge 0) { $cmbPreset.SelectedIndex = $idx }
        elseif ($cmbPreset.Items.Count -gt 0) { $cmbPreset.SelectedIndex = 0 }
    } finally { $global:IsInitializing = $false }
}

function Save-AppConfig {
    if ($global:IsInitializing) { return }
    try {
        $cfg = [PSCustomObject]@{
            LastActiveProfileId = $global:ActiveProfileId
            LastSelectedProfileId = $global:ActiveProfileId
            ProjectPath = $txtPath.Text.Trim()
            GitUsername = $txtGitName.Text.Trim()
            GitEmail = $txtGitEmail.Text.Trim()
            GitUrl = $txtGitUrl.Text.Trim()
            PreferredBranch = $global:PreferredBranch
            WindowVersion = "10.0"
        }
        Write-JsonAtomic -Path $global:ConfigFilePath -Data $cfg
    } catch {
        Append-Log "[ERROR] Could not save config.json: $_`r`n" "ERROR"
    }
}

function Load-AppConfig {
    $cfg = $null
    if (Test-Path $global:ConfigFilePath) {
        try {
            $raw = Get-Content -LiteralPath $global:ConfigFilePath -Raw -ErrorAction Stop
            if (-not [string]::IsNullOrWhiteSpace($raw)) { $cfg = ConvertFrom-Json -InputObject $raw -ErrorAction Stop }
        } catch {
            $backup = "$($global:ConfigFilePath).corrupt_$(Get-Date -Format 'yyyyMMdd_HHmmss_fff').bak"
            try { Move-Item -LiteralPath $global:ConfigFilePath -Destination $backup -Force } catch {}
            [System.Windows.Forms.MessageBox]::Show("config.json was invalid and has been preserved as:`r`n$backup`r`n`r`n$_", "Configuration Recovery", "OK", "Warning") | Out-Null
        }
    }
    if ($cfg -and $cfg.LastActiveProfileId) { $global:ActiveProfileId = [string]$cfg.LastActiveProfileId }
    if (-not $global:ActiveProfileId -and $cfg -and ($cfg.ProjectPath -or $cfg.GitUrl)) {
        $legacy = $global:Profiles | Where-Object {
            ($cfg.ProjectPath -and $_.ProjectDirectory -ieq [string]$cfg.ProjectPath) -or
            ($cfg.GitUrl -and $_.RepositoryUrl -ieq [string]$cfg.GitUrl)
        } | Select-Object -First 1
        if (-not $legacy) {
            $owner = ""
            $legacySlug = Get-GitHubRepoSlug ([string]$cfg.GitUrl)
            if ($legacySlug) { $owner = ($legacySlug -split '/')[0] }
            $legacy = New-ProfileObject -DisplayName "Migrated v9.6 Profile" -GitHubAccountUsername $owner -GitCommitUsername ([string]$cfg.GitUsername) -GitCommitEmail ([string]$cfg.GitEmail) -RepositoryUrl ([string]$cfg.GitUrl) -ProjectDirectory ([string]$cfg.ProjectPath) -PreferredBranch $(if ($cfg.PreferredBranch) {[string]$cfg.PreferredBranch} else {"main"})
            $baseName="Migrated v9.6 Profile"; $n=1
            while (@($global:Profiles | Where-Object {$_.DisplayName -ieq $legacy.DisplayName}).Count -gt 0) {$n++;$legacy.DisplayName="$baseName $n"}
            $global:Profiles += $legacy
            Save-Profiles
        }
        $global:ActiveProfileId = $legacy.ProfileId
    }
    if (-not $global:ActiveProfileId -and $global:Profiles.Count -gt 0) { $global:ActiveProfileId = $global:Profiles[0].ProfileId }
    Refresh-ProfileDropdown
    Load-SelectedProfile -SkipSafety
}

function Save-ActiveProfileFromFields {
    if ($global:IsInitializing) { return }
    $p = Get-ActiveProfile
    if (-not $p) { return }
    $p.ProjectDirectory = $txtPath.Text.Trim()
    $p.GitCommitUsername = $txtGitName.Text.Trim()
    $p.GitCommitEmail = $txtGitEmail.Text.Trim()
    $p.RepositoryUrl = $txtGitUrl.Text.Trim()
    $p.LastUsedDate = (Get-Date).ToString("o")
    if ($global:PreferredBranch) { $p.PreferredBranch = $global:PreferredBranch }
    try { Save-Profiles } catch { Append-Log "[ERROR] Profile auto-save failed: $_`r`n" "ERROR" }
}

function Start-ProfileAutoSave {
    if ($global:IsInitializing -or -not $global:ActiveProfileId) { return }
    if ($global:ProfileSaveTimer) {
        $global:ProfileSaveTimer.Stop()
        $global:ProfileSaveTimer.Start()
    }
}

function Load-SelectedProfile {
    param([switch]$SkipSafety)
    if ($cmbPreset.SelectedIndex -lt 0 -or $cmbPreset.SelectedIndex -ge $global:Profiles.Count) { return }
    $next = $global:Profiles[$cmbPreset.SelectedIndex]
    $currentPath = $txtPath.Text.Trim()
    if (-not $SkipSafety -and -not $global:IsInitializing -and $currentPath -and (Test-Path (Join-Path $currentPath ".git"))) {
        Ensure-GitSafeDirectory -RepoPath $currentPath
        $state = @(& git -C $currentPath status --porcelain 2>$null)
        $merge = (Test-Path (Join-Path $currentPath ".git\MERGE_HEAD")) -or (Test-Path (Join-Path $currentPath ".git\rebase-merge")) -or (Test-Path (Join-Path $currentPath ".git\rebase-apply"))
        if ($state.Count -gt 0 -or $merge) {
            $msg = "The current repository has pending changes or an unfinished merge/rebase.`r`n`r`nSwitching profiles will NOT alter files, commits, branches, merges or remotes. Continue with configuration-only switch?"
            if ([System.Windows.Forms.MessageBox]::Show($msg,"Repository Has Pending Work","YesNo","Warning") -ne [System.Windows.Forms.DialogResult]::Yes) {
                Refresh-ProfileDropdown
                return
            }
        }
    }
    $global:IsInitializing = $true
    try {
        $global:ActiveProfileId = $next.ProfileId
        $txtPath.Text = $next.ProjectDirectory
        $txtGitName.Text = $next.GitCommitUsername
        $txtGitEmail.Text = $next.GitCommitEmail
        $txtGitUrl.Text = $next.RepositoryUrl
        $global:PreferredBranch = if ($next.PreferredBranch) { $next.PreferredBranch } else { "main" }
        $next.LastSelectedDate = (Get-Date).ToString("o")
        $next.LastUsedDate = (Get-Date).ToString("o")
    } finally { $global:IsInitializing = $false }
    Save-Profiles
    Save-AppConfig
    Update-ProjectDashboard
    Update-CommandPreview
    Update-GitHubAuthBadge
    if (-not (Test-Path $txtPath.Text.Trim())) {
        Append-Log "[WARNING] Active profile directory does not exist: $($txtPath.Text). Browse to select the correct folder.`r`n" "WARNING"
    }
    Append-Log "[INFO] Active profile loaded: $($next.DisplayName) | Preferred branch: $global:PreferredBranch`r`n" "INFO"
}

function Show-ProfileManager {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = "Profile Manager   v10.0"
    $dlg.Size = New-Object System.Drawing.Size(720,620)
    $dlg.MinimumSize = $dlg.Size
    $dlg.StartPosition = "CenterParent"
    $dlg.FormBorderStyle = "FixedDialog"
    $dlg.MaximizeBox = $false
    $dlg.BackColor = [System.Drawing.Color]::FromArgb(241,245,249)

    $list = New-Object System.Windows.Forms.ListBox
    $list.Location = New-Object System.Drawing.Point(12,12)
    $list.Size = New-Object System.Drawing.Size(245,560)
    $list.Font = $fontMain
    $dlg.Controls.Add($list)

    $labels = @("Profile Display Name","GitHub Account Username","Git Commit Username","Git Commit Email","GitHub Repository URL","Local Project Directory","Preferred Branch","Supabase Project Ref")
    $fields = @()
    for ($i=0; $i -lt $labels.Count; $i++) {
        $lab = New-Object System.Windows.Forms.Label
        $lab.Location = New-Object System.Drawing.Point(270,(14 + $i*44))
        $lab.Size = New-Object System.Drawing.Size(420,18)
        $lab.Text = $labels[$i]
        $lab.Font = $fontBold
        $dlg.Controls.Add($lab)
        $tb = New-Object System.Windows.Forms.TextBox
        $tb.Location = New-Object System.Drawing.Point(270,(33 + $i*44))
        $tb.Size = New-Object System.Drawing.Size(420,24)
        $tb.Font = $fontMain
        $dlg.Controls.Add($tb)
        $fields += $tb
    }
    $nameBox=$fields[0]; $accountBox=$fields[1]; $commitBox=$fields[2]; $emailBox=$fields[3]; $repoBox=$fields[4]; $pathBox=$fields[5]; $branchBox=$fields[6]; $projectRefBox=$fields[7]

    $global:PMList = $list
    $global:PMNameBox = $nameBox; $global:PMAccountBox = $accountBox
    $global:PMCommitBox = $commitBox; $global:PMEmailBox = $emailBox
    $global:PMRepoBox = $repoBox; $global:PMPathBox = $pathBox
    $global:PMBranchBox = $branchBox; $global:PMProjectRefBox = $projectRefBox
    $profileProjectRefToolTip = New-Object System.Windows.Forms.ToolTip
    $profileProjectRefToolTip.SetToolTip($projectRefBox, 'This non-secret Project Ref is saved in the selected profile. Database URL is stored separately with DPAPI from SQL Master.')
    $global:ProfileManagerSelectedId = $null
    $global:ProfileManagerRefreshList = {
        $global:PMList.Items.Clear()
        foreach ($profileItem in $global:Profiles) { [void]$global:PMList.Items.Add(("{0}  [{1}]" -f $profileItem.DisplayName,$profileItem.GitHubAccountUsername)) }
        $foundIndex = -1
        for ($i=0;$i -lt $global:Profiles.Count;$i++) { if ($global:Profiles[$i].ProfileId -eq $global:ProfileManagerSelectedId) {$foundIndex=$i;break} }
        if ($foundIndex -ge 0) { $global:PMList.SelectedIndex=$foundIndex }
    }
    $loadFields = {
        if ($global:PMList.SelectedIndex -lt 0 -or $global:PMList.SelectedIndex -ge $global:Profiles.Count) { return }
        $profileItem=$global:Profiles[$global:PMList.SelectedIndex]
        $global:ProfileManagerSelectedId=$profileItem.ProfileId
        $global:PMNameBox.Text=$profileItem.DisplayName; $global:PMAccountBox.Text=$profileItem.GitHubAccountUsername
        $global:PMCommitBox.Text=$profileItem.GitCommitUsername; $global:PMEmailBox.Text=$profileItem.GitCommitEmail
        $global:PMRepoBox.Text=$profileItem.RepositoryUrl; $global:PMPathBox.Text=$profileItem.ProjectDirectory
        $global:PMBranchBox.Text=$profileItem.PreferredBranch
        $global:PMProjectRefBox.Text=$profileItem.SupabaseProjectRef
    }
    $list.Add_SelectedIndexChanged($loadFields)
    & $global:ProfileManagerRefreshList
    $active=Get-ActiveProfile
    if ($active) { $global:ProfileManagerSelectedId=$active.ProfileId; & $global:ProfileManagerRefreshList }

    $global:PMDialogSaveTimer = New-Object System.Windows.Forms.Timer
    $global:PMDialogSaveTimer.Interval = 900
    $global:PMDialogSaveTimer.Add_Tick({
        if ($global:PMDialogSaveTimer) { $global:PMDialogSaveTimer.Stop() }
        if (-not $global:ProfileManagerSelectedId) { return }
        $profileToSave=$global:Profiles | Where-Object {$_.ProfileId -eq $global:ProfileManagerSelectedId} | Select-Object -First 1
        if (-not $profileToSave) { return }
        $candidateName=$global:PMNameBox.Text.Trim()
        if (-not $candidateName -or @($global:Profiles | Where-Object {$_.ProfileId -ne $profileToSave.ProfileId -and $_.DisplayName -ieq $candidateName}).Count -gt 0) {
            Append-Log "[WARNING] Profile autosave skipped because the display name is blank or duplicated.`r`n" "WARNING"
            return
        }
        $profileToSave.DisplayName=$candidateName
        $profileToSave.GitHubAccountUsername=$global:PMAccountBox.Text.Trim()
        $profileToSave.GitCommitUsername=$global:PMCommitBox.Text.Trim()
        $profileToSave.GitCommitEmail=$global:PMEmailBox.Text.Trim()
        $profileToSave.RepositoryUrl=$global:PMRepoBox.Text.Trim()
        $profileToSave.ProjectDirectory=$global:PMPathBox.Text.Trim()
        $profileToSave.PreferredBranch=if ($global:PMBranchBox.Text.Trim()) {$global:PMBranchBox.Text.Trim()} else {"main"}
        $profileToSave.SupabaseProjectRef=$global:PMProjectRefBox.Text.Trim()
        $profileToSave.LastUsedDate=(Get-Date).ToString("o")
        try {
            Save-Profiles
            Refresh-ProfileDropdown
            if ($global:ActiveProfileId -eq $profileToSave.ProfileId) {
                $global:IsInitializing=$true
                try {
                    $txtPath.Text=$profileToSave.ProjectDirectory
                    $txtGitName.Text=$profileToSave.GitCommitUsername
                    $txtGitEmail.Text=$profileToSave.GitCommitEmail
                    $txtGitUrl.Text=$profileToSave.RepositoryUrl
                    $global:PreferredBranch=$profileToSave.PreferredBranch
                } finally {$global:IsInitializing=$false}
                Update-ProjectDashboard
                Update-CommandPreview
                Update-GitHubAuthBadge
            }
        } catch { Append-Log "[ERROR] Profile dialog autosave failed: $_`r`n" "ERROR" }
    })
    foreach ($fieldControl in $fields) {
        $fieldControl.Add_TextChanged({
            if ($global:PMDialogSaveTimer) { $global:PMDialogSaveTimer.Stop(); $global:PMDialogSaveTimer.Start() }
        })
    }
    $dlg.Add_FormClosed({ if ($global:PMDialogSaveTimer) { $global:PMDialogSaveTimer.Stop(); $global:PMDialogSaveTimer.Dispose(); $global:PMDialogSaveTimer=$null } })

    $mkButton = {
        param($caption,$x,$y,$width,$action)
        $b=New-Object System.Windows.Forms.Button
        $b.Text=$caption; $b.Location=New-Object System.Drawing.Point($x,$y); $b.Size=New-Object System.Drawing.Size($width,30)
        $b.Font=$fontBold; $b.FlatStyle=[System.Windows.Forms.FlatStyle]::Flat
        $b.BackColor=[System.Drawing.Color]::FromArgb(226,232,240)
        $b.Add_Click($action); $dlg.Controls.Add($b)
    }
    $saveSelected = {
        if (-not $global:ProfileManagerSelectedId) { [System.Windows.Forms.MessageBox]::Show("Select a profile first.") | Out-Null; return }
        $p=$global:Profiles | Where-Object {$_.ProfileId -eq $global:ProfileManagerSelectedId} | Select-Object -First 1
        if (-not $p) { return }
        $newName=$global:PMNameBox.Text.Trim()
        if (-not $newName) { [System.Windows.Forms.MessageBox]::Show("Profile name is required.") | Out-Null; return }
        if (@($global:Profiles | Where-Object {$_.ProfileId -ne $p.ProfileId -and $_.DisplayName -ieq $newName}).Count -gt 0) {
            [System.Windows.Forms.MessageBox]::Show("Another profile already uses this display name.") | Out-Null; return
        }
        $p.DisplayName=$newName; $p.GitHubAccountUsername=$global:PMAccountBox.Text.Trim()
        $p.GitCommitUsername=$global:PMCommitBox.Text.Trim(); $p.GitCommitEmail=$global:PMEmailBox.Text.Trim()
        $p.RepositoryUrl=$global:PMRepoBox.Text.Trim(); $p.ProjectDirectory=$global:PMPathBox.Text.Trim()
        $p.PreferredBranch=if ($global:PMBranchBox.Text.Trim()) {$global:PMBranchBox.Text.Trim()} else {"main"}
        $p.SupabaseProjectRef=$global:PMProjectRefBox.Text.Trim()
        Save-Profiles
        if ($global:ActiveProfileId -eq $p.ProfileId) {
            $global:IsInitializing=$true
            try {$txtPath.Text=$p.ProjectDirectory;$txtGitName.Text=$p.GitCommitUsername;$txtGitEmail.Text=$p.GitCommitEmail;$txtGitUrl.Text=$p.RepositoryUrl;$global:PreferredBranch=$p.PreferredBranch}
            finally {$global:IsInitializing=$false}
            Update-ProjectDashboard; Update-CommandPreview
        }
        Refresh-ProfileDropdown; & $global:ProfileManagerRefreshList
        Append-Log "[SUCCESS] Profile saved: $($p.DisplayName)`r`n" "SUCCESS"
    }
    & $mkButton "Add New" 585 450 105 {
        $newName="New Profile"
        $n=1
        while (@($global:Profiles | Where-Object {$_.DisplayName -ieq $newName}).Count -gt 0) {$n++;$newName="New Profile $n"}
        $p=New-ProfileObject -DisplayName $newName -GitHubAccountUsername "" -GitCommitUsername "" -GitCommitEmail "" -RepositoryUrl "" -ProjectDirectory "" -PreferredBranch "main"
        $global:Profiles += $p; Save-Profiles; $global:ProfileManagerSelectedId=$p.ProfileId; & $global:ProfileManagerRefreshList
    }
    & $mkButton "Save Profile" 270 370 115 $saveSelected
    & $mkButton "Save As New" 390 370 120 {
        $base=$global:PMNameBox.Text.Trim(); if (-not $base) {$base="New Profile"}
        $newName=$base; $n=1
        while (@($global:Profiles | Where-Object {$_.DisplayName -ieq $newName}).Count -gt 0) {$n++;$newName="$base ($n)"}
        $p=New-ProfileObject -DisplayName $newName -GitHubAccountUsername $global:PMAccountBox.Text -GitCommitUsername $global:PMCommitBox.Text -GitCommitEmail $global:PMEmailBox.Text -RepositoryUrl $global:PMRepoBox.Text -ProjectDirectory $global:PMPathBox.Text -PreferredBranch $global:PMBranchBox.Text -SupabaseProjectRef $global:PMProjectRefBox.Text
        $global:Profiles += $p; Save-Profiles; $global:ProfileManagerSelectedId=$p.ProfileId; & $global:ProfileManagerRefreshList
    }
    & $mkButton "Rename" 515 370 90 {
        if (-not $global:ProfileManagerSelectedId) {return}
        $p=$global:Profiles | Where-Object {$_.ProfileId -eq $global:ProfileManagerSelectedId} | Select-Object -First 1
        $new=$global:PMNameBox.Text.Trim()
        if (-not $new -or @($global:Profiles | Where-Object {$_.ProfileId -ne $p.ProfileId -and $_.DisplayName -ieq $new}).Count -gt 0) {
            [System.Windows.Forms.MessageBox]::Show("Enter a unique profile name.") | Out-Null; return
        }
        $p.DisplayName=$new; Save-Profiles; Refresh-ProfileDropdown; & $global:ProfileManagerRefreshList
    }
    & $mkButton "Delete" 270 410 85 {
        if (-not $global:ProfileManagerSelectedId) {return}
        $p=$global:Profiles | Where-Object {$_.ProfileId -eq $global:ProfileManagerSelectedId} | Select-Object -First 1
        if ([System.Windows.Forms.MessageBox]::Show("Delete saved profile '$($p.DisplayName)' only?`r`nProject files, Git repositories and GitHub repositories will NOT be deleted.","Delete Profile","YesNo","Warning") -ne [System.Windows.Forms.DialogResult]::Yes) {return}
        $wasActive = ($global:ActiveProfileId -eq $global:ProfileManagerSelectedId)
        $global:Profiles=@($global:Profiles | Where-Object {$_.ProfileId -ne $global:ProfileManagerSelectedId})
        if ($wasActive) {$global:ActiveProfileId=$null}
        $global:ProfileManagerSelectedId=$null; Save-Profiles; Save-AppConfig; Refresh-ProfileDropdown; & $global:ProfileManagerRefreshList
        if ($wasActive -and $global:Profiles.Count -gt 0) {
            $global:ActiveProfileId=$global:Profiles[0].ProfileId
            Refresh-ProfileDropdown
            Load-SelectedProfile -SkipSafety
        }
    }
    & $mkButton "Set Active" 365 410 95 {
        if (-not $global:ProfileManagerSelectedId) {return}
        $idx=-1
        for($i=0;$i -lt $global:Profiles.Count;$i++){if($global:Profiles[$i].ProfileId -eq $global:ProfileManagerSelectedId){$idx=$i;break}}
        if($idx -ge 0){
            if($cmbPreset.SelectedIndex -eq $idx) { Load-SelectedProfile }
            else { $cmbPreset.SelectedIndex=$idx }
            Save-AppConfig
        }
    }
    & $mkButton "Refresh" 470 410 105 {
        try {Initialize-ProfileStore; Refresh-ProfileDropdown; & $global:ProfileManagerRefreshList}
        catch {[System.Windows.Forms.MessageBox]::Show("Refresh failed: $_") | Out-Null}
    }
    & $mkButton "Switch GH Account" 270 450 150 {
        if (-not $global:ProfileManagerSelectedId) {return}
        $p=$global:Profiles | Where-Object {$_.ProfileId -eq $global:ProfileManagerSelectedId} | Select-Object -First 1
        if (-not $p.GitHubAccountUsername) {[System.Windows.Forms.MessageBox]::Show("Set GitHub Account Username first.")|Out-Null;return}
        if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {[System.Windows.Forms.MessageBox]::Show("GitHub CLI (gh) is not installed.")|Out-Null;return}
        if ([System.Windows.Forms.MessageBox]::Show("Switch GitHub CLI authentication to '$($p.GitHubAccountUsername)'?`r`nThis uses the existing GitHub CLI login and does not store credentials.","Confirm GitHub Account Switch","YesNo","Warning") -ne [System.Windows.Forms.DialogResult]::Yes) {return}
        $switchCode=Invoke-GhChecked -Arguments @("auth","switch","--user",$p.GitHubAccountUsername) -Label "Switching GitHub CLI account..."
        if($switchCode -eq 0){Update-GitHubAuthBadge;Append-Log "[SUCCESS] GitHub CLI account switched explicitly.`r`n" "SUCCESS"}
        else {Append-Log "[ERROR] GitHub CLI account switch failed.`r`n" "ERROR"}
    }
    & $mkButton "Install / Login Help" 430 450 145 {
        if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { [void](Install-GitHubCli) }
        else { Start-GitHubCliLoginHelp }
    }
    $pmSupabaseInfo = New-Object System.Windows.Forms.Label
    $pmSupabaseInfo.Location = New-Object System.Drawing.Point(270, 490)
    $pmSupabaseInfo.Size = New-Object System.Drawing.Size(420, 52)
    $pmSupabaseInfo.Text = 'Supabase Project Ref profile ke saath save hota hai. Database URL ko SQL Master > Save URL se save karein; woh active profile ke liye DPAPI-encrypted rahega, profiles.json me nahi.'
    $pmSupabaseInfo.Font = $fontSmall
    $pmSupabaseInfo.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
    $pmSupabaseInfo.AutoSize = $false
    $dlg.Controls.Add($pmSupabaseInfo)
    $dlg.AcceptButton=$null
    try { [void]$dlg.ShowDialog($form) }
    finally {
        $global:PMList=$null; $global:PMNameBox=$null; $global:PMAccountBox=$null
        $global:PMCommitBox=$null; $global:PMEmailBox=$null; $global:PMRepoBox=$null
        $global:PMPathBox=$null; $global:PMBranchBox=$null; $global:PMProjectRefBox=$null
        $profileProjectRefToolTip.Dispose()
        $global:ProfileManagerRefreshList=$null; $global:ProfileManagerSelectedId=$null
    }
}

function Refresh-GhCommandPath {
    try {
        $machinePath=[Environment]::GetEnvironmentVariable("Path","Machine")
        $userPath=[Environment]::GetEnvironmentVariable("Path","User")
        $env:Path="$machinePath;$userPath"
    } catch { }
    return (Get-Command gh -ErrorAction SilentlyContinue)
}

function Install-GitHubCli {
    $existing=Refresh-GhCommandPath
    if ($existing) {
        [System.Windows.Forms.MessageBox]::Show("GitHub CLI is already installed.`r`n`r`n$(& gh --version | Select-Object -First 1)","GitHub CLI","OK","Information") | Out-Null
        return $true
    }

    $winget=Get-Command winget -ErrorAction SilentlyContinue
    if (-not $winget) {
        $choice=[System.Windows.Forms.MessageBox]::Show("Windows Package Manager (winget) was not found.`r`n`r`nOpen the official GitHub CLI installation page to install it manually?","GitHub CLI Setup","YesNo","Warning")
        if ($choice -eq [System.Windows.Forms.DialogResult]::Yes) {
            Start-Process "https://cli.github.com/"
        }
        Append-Log "[BLOCKED] winget is unavailable; opened/ offered official manual installation page.`r`n" "ERROR"
        return $false
    }

    $confirm=[System.Windows.Forms.MessageBox]::Show("GitHub CLI (gh) is missing.`r`n`r`nInstall it using:`r`nwinget install --id GitHub.cli -e --accept-package-agreements --accept-source-agreements`r`n`r`nContinue?","Install GitHub CLI","YesNo","Question")
    if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { return $false }

    try {
        Append-Log "[INFO] Installing GitHub CLI using winget...`r`n" "INFO"
        $proc=Start-Process -FilePath $winget.Source -ArgumentList @("install","--id","GitHub.cli","-e","--accept-package-agreements","--accept-source-agreements") -Wait -PassThru
        $null=Refresh-GhCommandPath
        if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
            $candidatePaths=@(
                (Join-Path $env:ProgramFiles "GitHub CLI\gh.exe"),
                (Join-Path $env:LOCALAPPDATA "Programs\GitHub CLI\gh.exe"),
                (Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\gh.exe")
            )
            foreach ($candidate in $candidatePaths) {
                if (Test-Path $candidate) { $env:Path += ";$(Split-Path -Parent $candidate)"; break }
            }
        }
        if (Get-Command gh -ErrorAction SilentlyContinue) {
            Append-Log "[SUCCESS] GitHub CLI installed/detected. $(& gh --version | Select-Object -First 1)`r`n" "SUCCESS"
            Update-GitHubAuthBadge
            [System.Windows.Forms.MessageBox]::Show("GitHub CLI is installed.`r`n`r`nNext, click 'Login / Help' and complete gh auth login.","Installation Complete","OK","Information") | Out-Null
            return $true
        }
        Append-Log "[ERROR] winget finished with exit code $($proc.ExitCode), but gh was not detected. Restart the console and check PATH.`r`n" "ERROR"
        [System.Windows.Forms.MessageBox]::Show("Installation could not be verified in this session.`r`nClose and reopen the DevOps Console, then run gh --version.","GitHub CLI Setup","OK","Warning") | Out-Null
        return $false
    } catch {
        Append-Log "[ERROR] GitHub CLI installation failed: $_`r`n" "ERROR"
        [System.Windows.Forms.MessageBox]::Show("GitHub CLI installation failed:`r`n$_","GitHub CLI Setup","OK","Error") | Out-Null
        return $false
    }
}

function Start-GitHubCliLoginHelp {
    $gh=Refresh-GhCommandPath
    if (-not $gh) {
        $install= [System.Windows.Forms.MessageBox]::Show("GitHub CLI is not installed.`r`nInstall it now?","GitHub CLI Login","YesNo","Question")
        if ($install -eq [System.Windows.Forms.DialogResult]::Yes) { [void](Install-GitHubCli) }
        $gh=Refresh-GhCommandPath
    }
    if (-not $gh) { return }

    $instructions="GitHub CLI commands:`r`n`r`n1. gh --version`r`n2. gh auth login`r`n   Choose GitHub.com > HTTPS > Login with a web browser.`r`n3. gh auth status`r`n4. gh auth list`r`n5. gh auth switch --user YOUR_GITHUB_USERNAME`r`n`r`nA separate PowerShell window will open for interactive login. Complete browser authorization there."
    [System.Windows.Forms.MessageBox]::Show($instructions,"GitHub CLI Help","OK","Information") | Out-Null
    try {
        $psExe=Join-Path $PSHOME "powershell.exe"
        if ($PSVersionTable.PSEdition -eq "Core") { $psExe=Join-Path $PSHOME "pwsh.exe" }
        if (-not (Test-Path $psExe)) { $psExe="powershell.exe" }
        Start-Process -FilePath $psExe -ArgumentList @("-NoExit","-Command","gh auth login") | Out-Null
        Append-Log "[INFO] Opened separate PowerShell window for interactive 'gh auth login'.`r`n" "INFO"
    } catch { Append-Log "[ERROR] Could not open GitHub CLI login window: $_`r`n" "ERROR" }
}

function Get-GhAuthenticatedAccount {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { return "" }
    $result = (& gh api user --jq .login 2>&1 | Out-String).Trim()
    $code = $LASTEXITCODE
    if ($code -ne 0) { return "" }
    return $result
}

function Test-ProfilePushPreflight {
    param([string]$TargetPath,[string]$ExpectedBranch,[bool]$AllowFeatureBranch=$false)
    if (-not (Test-Path (Join-Path $TargetPath ".git"))) {
        Append-Log "[BLOCKED] Selected project is not a Git repository.`r`n" "ERROR"; return $false
    }
    Ensure-GitSafeDirectory -RepoPath $TargetPath
    $expectedSlug=Get-GitHubRepoSlug $txtGitUrl.Text.Trim()
    $origin=(& git -C $TargetPath remote get-url origin 2>$null | Out-String).Trim()
    if (-not $expectedSlug -or (Get-GitHubRepoSlug $origin) -ine $expectedSlug) {
        Append-Log "[BLOCKED] Origin does not match the active profile repository. No push attempted.`r`nExpected: $($txtGitUrl.Text)`r`nActual: $origin`r`n" "ERROR"; return $false
    }
    $branch=(& git -C $TargetPath branch --show-current 2>$null | Out-String).Trim()
    if (-not $branch) {Append-Log "[BLOCKED] Detached HEAD or unborn branch. Switch to a named branch first.`r`n" "ERROR";return $false}
    if (-not $AllowFeatureBranch -and $ExpectedBranch -and $branch -ine $ExpectedBranch) {
        Append-Log "[BLOCKED] Current branch '$branch' does not match profile preferred branch '$ExpectedBranch'. No push attempted.`r`n" "ERROR";return $false
    }
    $profile=Get-ActiveProfile
    $localName=(& git -C $TargetPath config --local user.name 2>$null | Out-String).Trim()
    $localEmail=(& git -C $TargetPath config --local user.email 2>$null | Out-String).Trim()
    if (-not $profile -or $localName -cne $profile.GitCommitUsername -or $localEmail -cne $profile.GitCommitEmail) {
        Append-Log "[BLOCKED] Repository-local Git identity does not match the active profile. Click 'Apply Local Git' before committing/pushing.`r`nLocal: $localName <$localEmail>`r`nProfile: $($profile.GitCommitUsername) <$($profile.GitCommitEmail)>`r`n" "ERROR";return $false
    }
    $account=Get-GhAuthenticatedAccount
    if (-not $account) {Append-Log "[BLOCKED] GitHub CLI authentication unavailable. Run 'gh auth login' explicitly.`r`n" "ERROR";return $false}
    if (-not $profile.GitHubAccountUsername) {
        Append-Log "[BLOCKED] Set the GitHub Account Username in the active profile before remote operations.`r`n" "ERROR";return $false
    }
    if ($account -ine $profile.GitHubAccountUsername) {
        Append-Log "[BLOCKED] Authenticated GitHub account '$account' does not match profile account '$($profile.GitHubAccountUsername)'. Use Profiles > Switch GH Account, then retry.`r`n" "ERROR";return $false
    }
    $access = (& gh api "repos/$expectedSlug" --jq '.permissions.push // false' 2>&1 | Out-String).Trim()
    $accessCode = $LASTEXITCODE
    if ($accessCode -ne 0) {
        Append-Log "[BLOCKED] Authenticated account '$account' cannot access repository '$expectedSlug'. Verify repository membership and GitHub CLI scope.`r`n" "ERROR";return $false
    }
    if ($access -notmatch '^(true|True)$') {
        Append-Log "[BLOCKED] GitHub API did not confirm push permission for '$account' on '$expectedSlug'. No push attempted.`r`n" "ERROR";return $false
    }
    $global:LastGhAccount=$account
    Append-Log "[INFO] Push preflight passed: account=$account; origin=$origin; branch=$branch`r`n" "INFO"
    return $true
}

$btnManageProfiles.Add_Click({ Show-ProfileManager })
$global:ProfileSaveTimer = New-Object System.Windows.Forms.Timer
$global:ProfileSaveTimer.Interval = 900
$global:ProfileSaveTimer.Add_Tick({
    $global:ProfileSaveTimer.Stop()
    Save-ActiveProfileFromFields
    Save-AppConfig
})
$txtPath.Add_TextChanged({ Start-ProfileAutoSave })
$txtGitName.Add_TextChanged({ Start-ProfileAutoSave })
$txtGitEmail.Add_TextChanged({ Start-ProfileAutoSave })
$txtGitUrl.Add_TextChanged({ Start-ProfileAutoSave })

# ==============================================================================
# SECTION 13: STARTUP INITIALIZATION & LAUNCH APPLICATION FORM
# ==============================================================================
Initialize-ProfileStore
Load-AppConfig
$global:IsInitializing = $false
if ($global:ProfileSaveTimer) { $global:ProfileSaveTimer.Stop() }
$cmbCategory.SelectedIndex = 0
Update-DependencyBar
Update-GitHubAuthBadge
Update-ProjectDashboard
Update-CommandPreview
[void]$form.ShowDialog()