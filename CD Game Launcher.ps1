# CD Game Launcher
# Mounts a CD image, puts it on the drive letter the game expects, and starts the game.
#   (no arguments)   opens the window
#   -Play <id>       mounts the disc, plays that game, then ejects the disc (used by the shortcuts)
# Games are kept in games.json beside this script. Paths there may be relative to this folder.
param([string]$Play)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

$AppName = 'CD Game Launcher'
$ConfigPath = Join-Path $PSScriptRoot 'games.json'
$Mountable = '.iso', '.img'

function Show-Error([string]$text) {
    [void][Windows.Forms.MessageBox]::Show($text, $AppName, 'OK', 'Warning')
}

# ---------- Saved games ----------
function Read-Games {
    if (-not (Test-Path -LiteralPath $ConfigPath)) { return }
    $data = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($g in $data) { if ($g) { $g } }
}
function Save-Games($games) {
    ConvertTo-Json -InputObject @($games) | Set-Content -LiteralPath $ConfigPath -Encoding UTF8
}
function Resolve-GamePath([string]$path) {
    [IO.Path]::GetFullPath([IO.Path]::Combine($PSScriptRoot, $path))
}

# ---------- Discs and drive letters ----------
function Get-LinkTarget([string]$letter) {
    foreach ($line in (subst)) {
        if ($line -match '^([A-Z]):\\: => (.+)$' -and $Matches[1] -eq $letter) { return $Matches[2] }
    }
}
function Test-CdLink([string]$target) {
    # True for a link to a CD drive, or to a drive that is no longer there.
    if ($target -notmatch '^([A-Z]):\\?$') { return $false }
    (New-Object IO.DriveInfo $Matches[1]).DriveType -in 'CDRom', 'NoRootDirectory'
}
function Mount-Disc([string]$iso) {
    if (-not (Test-Path -LiteralPath $iso)) { throw "The disc image was not found at:`n$iso" }
    if ([IO.Path]::GetExtension($iso) -notin $Mountable) {
        throw "Windows can only open .iso and .img discs.`n`nConvert this one to .iso first:`n$iso"
    }
    try {
        if (-not (Get-DiskImage -ImagePath $iso).Attached) { Mount-DiskImage -ImagePath $iso | Out-Null }
    }
    catch { throw "Windows could not open this disc image:`n$iso`n`n$($_.Exception.Message)" }
    for ($i = 0; $i -lt 40; $i++) {
        $letter = (Get-DiskImage -ImagePath $iso | Get-Volume -ErrorAction SilentlyContinue).DriveLetter
        if ($letter) { return "$letter" }
        Start-Sleep -Milliseconds 250
    }
    throw 'Windows opened the disc but did not give it a drive letter.'
}
function Set-DiscLetter([string]$cd, [string]$want) {
    if (-not $want -or $want -eq $cd) { return }
    $target = Get-LinkTarget $want
    if ($target -eq "${cd}:\") { return }
    # Replace a link left by another game, but never touch a real drive or someone else's link.
    if ($target -and (Test-CdLink $target)) { subst "${want}:" /d | Out-Null }
    if ([IO.DriveInfo]::GetDrives().Name -contains "${want}:\") {
        throw "This game needs its CD on drive ${want}:, but something else is using that letter.`n`nEject or unplug it, then try again."
    }
    subst "${want}:" "${cd}:\" | Out-Null
    if (-not (Test-Path "${want}:\")) { throw "Could not make the disc available as drive ${want}:." }
}
function Start-Game($game) {
    $exe = Resolve-GamePath $game.Exe
    if (-not (Test-Path -LiteralPath $exe)) { throw "The game was not found at:`n$exe" }
    $name = [IO.Path]::GetFileNameWithoutExtension($exe)
    if (Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object Path -eq $exe) {
        throw "$($game.Name) is already running."
    }
    try {
        $cd = Mount-Disc (Resolve-GamePath $game.Iso)
        Set-DiscLetter $cd $game.Letter
        Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -PassThru
    }
    catch { $problem = $_; try { Dismount-Disc $game } catch { }; throw $problem }
}
function Test-GameRunning($game) {
    # Some games start a second program and close the first, so look at the whole game folder.
    $dir = (Split-Path (Resolve-GamePath $game.Exe)).TrimEnd('\') + '\'
    [bool](Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith($dir, 'OrdinalIgnoreCase') })
}
function Invoke-Locked([scriptblock]$action) {
    # Stops one copy ejecting a disc while another is starting the same game.
    $lock = New-Object Threading.Mutex $false, 'CDGameLauncher'
    try { [void]$lock.WaitOne() } catch [Threading.AbandonedMutexException] { }
    try { & $action } finally { $lock.ReleaseMutex(); $lock.Dispose() }
}
function Invoke-GameSession($game) {
    $process = Invoke-Locked { Start-Game $game }
    do {
        if ($process) { $process.WaitForExit() }
        $process = $null
        do { Start-Sleep -Seconds 2 } while (Test-GameRunning $game)
        $done = Invoke-Locked {
            if (Test-GameRunning $game) { $false } else { Dismount-Disc $game; $true }
        }
    } until ($done)
}
function Dismount-Disc($game) {
    $iso = Resolve-GamePath $game.Iso
    if (-not (Test-Path -LiteralPath $iso)) { return }
    $image = Get-DiskImage -ImagePath $iso
    if (-not $image.Attached) { return }
    $cd = ($image | Get-Volume -ErrorAction SilentlyContinue).DriveLetter
    if ($cd -and $game.Letter -and (Get-LinkTarget $game.Letter) -eq "${cd}:\") {
        subst "$($game.Letter):" /d | Out-Null
    }
    Dismount-DiskImage -ImagePath $iso | Out-Null
}

# Older games record the CD drive they were installed from. Look for it beside the game's folder.
function Find-CdLetter([string]$exe) {
    $dir = (Split-Path $exe).TrimEnd('\')
    $queue = New-Object Collections.Queue
    foreach ($base in 'SOFTWARE\WOW6432Node', 'SOFTWARE') {
        $root = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($base)
        if (-not $root) { continue }
        foreach ($n in $root.GetSubKeyNames()) {
            if ($n -notin 'Classes', 'Microsoft', 'Policies', 'WOW6432Node') { $queue.Enqueue(@("$base\$n", 0)) }
        }
        $queue.Enqueue(@("$base\Microsoft\Microsoft Games", 0))
    }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($queue.Count -and $clock.Elapsed.TotalSeconds -lt 8) {
        $path, $depth = $queue.Dequeue()
        try { $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($path) } catch { continue }
        if (-not $key) { continue }
        $values = foreach ($v in $key.GetValueNames()) { "$($key.GetValue($v))" }
        if ($values | Where-Object { $_.TrimEnd('\') -eq $dir -or $_ -eq $exe }) {
            foreach ($v in $values) {
                if ($v -match '^([D-Z]):\\?$') { return $Matches[1].ToUpper() }
            }
        }
        if ($depth -lt 3) { foreach ($n in $key.GetSubKeyNames()) { $queue.Enqueue(@("$path\$n", ($depth + 1))) } }
        $key.Close()
    }
}

function New-GameShortcut($game) {
    $safe = $game.Name
    foreach ($c in [IO.Path]::GetInvalidFileNameChars()) { $safe = $safe.Replace("$c", '') }
    $file = Join-Path ([Environment]::GetFolderPath('Desktop')) "Play $($safe.Trim()).lnk"
    $s = (New-Object -ComObject WScript.Shell).CreateShortcut($file)
    $s.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $s.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Play $($game.Id)"
    $s.IconLocation = "$(Resolve-GamePath $game.Exe),0"
    $s.WindowStyle = 7
    $s.Save()
    $file
}

# ---------- Play straight from a shortcut ----------
if ($Play) {
    try {
        $game = Read-Games | Where-Object Id -eq $Play | Select-Object -First 1
        if (-not $game) { throw 'That game is no longer in the launcher.' }
        Invoke-GameSession $game
    }
    catch { Show-Error $_.Exception.Message; exit 1 }
    exit 0
}

# ---------- Add / edit window ----------
function Show-GameDialog($game, [string]$iso) {
    $f = New-Object Windows.Forms.Form -Property @{
        Text = $(if ($game) { 'Edit game' } else { 'Add game' }); ClientSize = '500,212'; Font = $font
        FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; MinimizeBox = $false; StartPosition = 'CenterParent'
    }
    $box = @{}
    $y = 16
    foreach ($row in @(('Name', 'Name'), ('Iso', 'Disc image'), ('Exe', 'Game program'))) {
        $f.Controls.Add((New-Object Windows.Forms.Label -Property @{ Text = $row[1]; Location = "14,$($y + 3)"; Size = '104,20' }))
        $box[$row[0]] = New-Object Windows.Forms.TextBox -Property @{ Location = "120,$y"; Size = $(if ($row[0] -eq 'Name') { '364,24' } else { '274,24' }) }
        $f.Controls.Add($box[$row[0]])
        $y += 36
    }
    $f.Controls.Add((New-Object Windows.Forms.Label -Property @{ Text = 'CD drive letter'; Location = "14,$($y + 3)"; Size = '104,20' }))
    $letters = New-Object Windows.Forms.ComboBox -Property @{ Location = "120,$y"; Size = '80,24'; DropDownStyle = 'DropDownList' }
    [void]$letters.Items.Add('Any')
    foreach ($c in 68..90) { [void]$letters.Items.Add([string][char]$c) }
    $letters.SelectedItem = 'Any'
    $hint = New-Object Windows.Forms.Label -Property @{ Location = "210,$($y + 3)"; Size = '276,20'; ForeColor = 'GrayText'; Text = 'The drive the game was installed from' }
    $f.Controls.AddRange(@($letters, $hint))

    $browseIso = New-Object Windows.Forms.Button -Property @{ Text = 'Browse...'; Location = '402,51'; Size = '82,26' }
    $browseExe = New-Object Windows.Forms.Button -Property @{ Text = 'Browse...'; Location = '402,87'; Size = '82,26' }
    $ok = New-Object Windows.Forms.Button -Property @{ Text = 'Save'; Location = '312,170'; Size = '82,28' }
    $cancel = New-Object Windows.Forms.Button -Property @{ Text = 'Cancel'; Location = '402,170'; Size = '82,28'; DialogResult = 'Cancel' }
    $f.Controls.AddRange(@($browseIso, $browseExe, $ok, $cancel))
    $f.AcceptButton = $ok; $f.CancelButton = $cancel

    if ($game) {
        $box.Name.Text = $game.Name
        $box.Iso.Text = Resolve-GamePath $game.Iso
        $box.Exe.Text = Resolve-GamePath $game.Exe
        if ($game.Letter) { $letters.SelectedItem = $game.Letter }
    }
    if ($iso) { $box.Iso.Text = $iso }

    $browseIso.Add_Click({
        $d = New-Object Windows.Forms.OpenFileDialog -Property @{ Title = 'Choose the disc image'; Filter = 'Disc images (*.iso;*.img)|*.iso;*.img' }
        if ($d.ShowDialog($f) -eq 'OK') { $box.Iso.Text = $d.FileName }
    })
    $browseExe.Add_Click({
        $d = New-Object Windows.Forms.OpenFileDialog -Property @{ Title = 'Choose the installed game'; Filter = 'Programs (*.exe)|*.exe'; InitialDirectory = ${env:ProgramFiles(x86)} }
        if ($d.ShowDialog($f) -ne 'OK') { return }
        $box.Exe.Text = $d.FileName
        if (-not $box.Name.Text) { $box.Name.Text = Split-Path (Split-Path $d.FileName) -Leaf }
        $f.UseWaitCursor = $true; $hint.Text = 'Looking up the original CD drive...'; $f.Refresh()
        $found = Find-CdLetter $d.FileName
        $f.UseWaitCursor = $false
        if ($found) { $letters.SelectedItem = $found; $hint.Text = "Found: this game was installed from ${found}:" }
        else { $hint.Text = 'Not recorded. Try Any first.' }
    })
    $ok.Add_Click({
        $isoPath = $box.Iso.Text.Trim('" '); $exePath = $box.Exe.Text.Trim('" ')
        if (-not $box.Name.Text.Trim()) { Show-Error 'Give the game a name.'; return }
        if (-not $isoPath -or -not (Test-Path -LiteralPath $isoPath -PathType Leaf)) { Show-Error 'Choose the disc image.'; return }
        if ([IO.Path]::GetExtension($isoPath) -notin $Mountable) { Show-Error 'Windows can only open .iso and .img discs. Convert other types, such as .bin/.cue, to .iso first.'; return }
        if ([IO.Path]::GetExtension($exePath) -ne '.exe' -or -not (Test-Path -LiteralPath $exePath -PathType Leaf)) { Show-Error 'Choose the installed game program (.exe).'; return }
        $f.Tag = [pscustomobject]@{
            Id     = $(if ($game) { $game.Id } else { [guid]::NewGuid().ToString('N').Substring(0, 8) })
            Name   = $box.Name.Text.Trim(); Iso = $isoPath; Exe = $exePath
            Letter = $(if ($letters.SelectedItem -eq 'Any') { '' } else { $letters.SelectedItem })
        }
        $f.DialogResult = 'OK'
    })
    if ($f.ShowDialog($form) -eq 'OK') { $f.Tag }
}

# ---------- Main window ----------
$font = New-Object Drawing.Font 'Segoe UI', 9
$script:games = @(Read-Games)

$form = New-Object Windows.Forms.Form -Property @{
    Text = $AppName; ClientSize = '520,330'; Font = $font; FormBorderStyle = 'FixedSingle'
    MaximizeBox = $false; StartPosition = 'CenterScreen'; AllowDrop = $true
}
$list = New-Object Windows.Forms.ListBox -Property @{ Location = '14,14'; Size = '350,260'; IntegralHeight = $false; Font = (New-Object Drawing.Font 'Segoe UI', 11) }
$status = New-Object Windows.Forms.Label -Property @{ Location = '14,282'; Size = '492,18'; ForeColor = 'GrayText'; AutoEllipsis = $true }
$credit = New-Object Windows.Forms.LinkLabel -Property @{ Location = '14,304'; Size = '200,18'; Text = 'Built by Jongle' }
$credit.LinkArea = New-Object Windows.Forms.LinkArea 9, 6
$credit.Add_LinkClicked({ Start-Process 'https://jongle.me' })
$form.Controls.AddRange(@($list, $status, $credit))

function Update-List([int]$select = 0) {
    $list.Items.Clear()
    foreach ($g in $script:games) { [void]$list.Items.Add($g.Name) }
    if ($list.Items.Count) { $list.SelectedIndex = [Math]::Max(0, [Math]::Min($select, $list.Items.Count - 1)) }
    $status.Text = if ($list.Items.Count) { 'Double-click a game to play. Drop a disc image here to add another.' } else { 'Drop a disc image here, or choose Add game.' }
}
function Invoke-Selected([scriptblock]$action) {
    if ($list.SelectedIndex -lt 0) { $status.Text = 'Choose a game first.'; return }
    $form.UseWaitCursor = $true; $form.Refresh()
    try { & $action $script:games[$list.SelectedIndex] }
    catch { Show-Error $_.Exception.Message }
    finally { $form.UseWaitCursor = $false }
}
function Add-Game([string]$iso) {
    $new = Show-GameDialog $null $iso
    if ($new) { $script:games = @($script:games) + $new; Save-Games $script:games; Update-List ($script:games.Count - 1) }
}
# Play runs in its own process, so the disc is still ejected if this window is closed first.
$playAction = { Invoke-Selected { param($g)
        Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Play $($g.Id)"
        $status.Text = "Starting $($g.Name). Its disc is ejected when you close the game." } }

$y = 14
foreach ($b in @(
        @('Play', $playAction),
        @('Add game...', { Add-Game }),
        @('Edit...', { Invoke-Selected { param($g)
                    $i = $list.SelectedIndex; $new = Show-GameDialog $g
                    if ($new) { $script:games[$i] = $new; Save-Games $script:games; Update-List $i } } }),
        @('Remove', { Invoke-Selected { param($g)
                    if ([Windows.Forms.MessageBox]::Show("Remove $($g.Name) from this list?`n`nThe game and its disc image stay on your PC.", $AppName, 'YesNo', 'Question') -eq 'Yes') {
                        $script:games = @($script:games | Where-Object Id -ne $g.Id); Save-Games $script:games; Update-List } } }),
        @('Desktop shortcut', { Invoke-Selected { param($g) $status.Text = "Created $(Split-Path (New-GameShortcut $g) -Leaf) on your desktop." } }),
        @('Eject disc', { Invoke-Selected { param($g) Dismount-Disc $g; $status.Text = "Ejected the disc for $($g.Name)." } }))) {
    $button = New-Object Windows.Forms.Button -Property @{ Text = $b[0]; Location = "378,$y"; Size = '128,32' }
    $button.Add_Click($b[1])
    $form.Controls.Add($button)
    if ($b[0] -eq 'Play') { $form.AcceptButton = $button }
    $y += 40
}
$list.Add_DoubleClick($playAction)
$form.Add_DragEnter({ if ($_.Data.GetDataPresent('FileDrop')) { $_.Effect = 'Copy' } })
$form.Add_DragDrop({ Add-Game ([string]@($_.Data.GetData('FileDrop'))[0]) })
# The shortcut starts minimized to hide the console, and Windows passes that on to this window.
$form.Add_Shown({ $form.WindowState = 'Minimized'; $form.WindowState = 'Normal'; $form.Activate() })
Update-List
[void]$form.ShowDialog()
