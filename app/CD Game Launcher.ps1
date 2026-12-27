# CD Game Launcher
# Mounts a CD image, puts it on the drive letter the game expects, and starts the game.
#   (no arguments)   opens the window
#   -Play <id>       mounts the disc, plays that game, then ejects the disc (used by the shortcuts)
# Games are kept in games.json beside this script. Paths there may be relative to this folder.
param([string]$Play)
$Version = '1.1.3'

$ErrorActionPreference = 'Stop'
# The console is hidden, so show anything that stops the launcher from starting.
trap {
    [void](New-Object -ComObject WScript.Shell).Popup("CD Game Launcher couldn't start.`n`n$($_.Exception.Message)`n`nLine $($_.InvocationInfo.ScriptLineNumber) of $PSCommandPath", 0, 'CD Game Launcher', 48)
    exit 1
}
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, System.Net.Http, System.IO.Compression, System.IO.Compression.FileSystem
[Windows.Forms.Application]::EnableVisualStyles()

$AppName = 'CD Game Launcher'
$ConfigPath = Join-Path $PSScriptRoot 'games.json'
$SettingsPath = Join-Path $PSScriptRoot 'settings.json'
$Repo = 'Jongle23/cd-game-launcher'
$Mountable = '.iso', '.img'
$PowerShell = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"

function Show-Error([string]$text) {
    [void][Windows.Forms.MessageBox]::Show($text, $AppName, 'OK', 'Warning')
}

# ---------- Saved games ----------
function Read-Games {
    if (-not (Test-Path -LiteralPath $ConfigPath)) { return }
    try { $data = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json }
    catch { throw "The list of games is damaged. Fix or rename this file, then try again:`n$ConfigPath" }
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
        if ($game.Iso) {
            $cd = Mount-Disc (Resolve-GamePath $game.Iso)
            Set-DiscLetter $cd $game.Letter
        }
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
    if (-not $game.Iso) { return }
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
    $s.TargetPath = $PowerShell
    $s.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Play $($game.Id)"
    $s.IconLocation = "$(Resolve-GamePath $game.Exe),0"
    $s.WindowStyle = 7
    $s.Save()
    $file
}

# ---------- Zip files ----------
# Zips can come from anywhere, so nothing in one is trusted: every path is checked before it is
# written, sizes are enforced, the "downloaded from the internet" mark is kept, and no program
# from a zip is run without asking.
$NotGames = '^(unins|setup|install|autorun|vcredist|vc_redist|dxsetup|dxwebsetup|directx|oalinst|dotnet|instmsi|ws2setup|dcom|physx|crash|bugreport|errorreport|dw$|dw20|filemove|patch|update|touchup|cleanup)|(setup|install|installer|uninstall|redist|crashhandler\d*|config|unins\d*)$'

function Get-GameTitle([string]$fileName) {
    $t = [IO.Path]::GetFileNameWithoutExtension($fileName) -replace '[\(\[].*?[\)\]]', ' ' -replace '[_\-.]+', ' '
    $words = @($t -split '\s+' | Where-Object { $_ })
    while ($words.Count -gt 1 -and $words[-1] -match '^(win|windows|dos|pc|en|eng|english|usa|iso|version|repack|backup|nocd|setup|installer|rip|full|copy)$') {
        $words = @($words[0..($words.Count - 2)])
    }
    $words -join ' '
}
function Get-SafeZipPath([string]$name, [string]$dest) {
    $n = $name.Replace('/', '\')
    $full = $null
    # The \u ranges are hidden characters that can make "gpj.exe" read as "exe.jpg".
    if ($n -and $n -notmatch '[:<>"|?*\x00-\x1f\u200e\u200f\u202a-\u202e\u2066-\u2069]' -and -not $n.StartsWith('\') -and
        $n -notmatch '(^|\\)[. ]+(\\|$)' -and $n -notmatch '(^|\\)(con|prn|aux|nul|conin\$|conout\$|(com|lpt)[\d\u00b9\u00b2\u00b3]) *(\.[^\\]*)?(\\|$)') {
        $full = [IO.Path]::GetFullPath([IO.Path]::Combine($dest, $n))
    }
    if (-not $full -or -not $full.StartsWith($dest.TrimEnd('\') + '\', 'OrdinalIgnoreCase')) {
        throw "This zip contains an unsafe file name, so nothing was extracted:`n$name"
    }
    $full
}
function Get-ZipSize([string]$zip) {
    try { $z = [IO.Compression.ZipFile]::OpenRead($zip) }
    catch { throw "This zip could not be opened. Windows says:`n$($_.Exception.GetBaseException().Message.Trim())`n`n$zip" }
    try {
        if ($z.Entries.Count -gt 200000) { throw 'This zip contains too many files.' }
        [long]($z.Entries | Measure-Object Length -Sum).Sum
    }
    finally { $z.Dispose() }
}
# $progress is called with (bytes done, bytes total) and returns $false to stop.
function Expand-GameZip([string]$zip, [string]$dest, [scriptblock]$progress) {
    $dest = [IO.Path]::GetFullPath($dest).TrimEnd('\')
    if (Test-Path -LiteralPath $dest) { throw "This folder already exists. Choose another:`n$dest" }
    $total = Get-ZipSize $zip
    try { $free = (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($dest))).AvailableFreeSpace } catch { $free = [long]::MaxValue }
    if ($total + 200MB -gt $free) { throw "There is not enough free space. This zip needs $([Math]::Ceiling($total / 1MB)) MB." }

    $mark = Get-Content -LiteralPath $zip -Stream Zone.Identifier -ErrorAction SilentlyContinue
    # Drives such as exFAT USB sticks can't store the mark.
    try { if ((New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($dest))).DriveFormat -notin 'NTFS', 'ReFS') { $mark = $null } } catch { }
    $files = New-Object -ComObject Scripting.FileSystemObject
    $work = "$dest.partial"
    if (Test-Path -LiteralPath $work) { throw "Left over from an earlier attempt. Delete it, then try again:`n$work" }
    $z = [IO.Compression.ZipFile]::OpenRead($zip)
    $finished = $false
    try {
        # Check every name before writing anything.
        $plan = foreach ($e in $z.Entries) { [pscustomobject]@{ Entry = $e; Path = Get-SafeZipPath $e.FullName $work } }
        [void][IO.Directory]::CreateDirectory($work)
        $buffer = New-Object byte[] 1MB
        $done = [long]0
        foreach ($item in $plan) {
            if ($item.Entry.FullName -match '[\\/]$') { [void][IO.Directory]::CreateDirectory($item.Path); continue }
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($item.Path))
            $from = $item.Entry.Open()
            $to = New-Object IO.FileStream $item.Path, 'CreateNew', 'Write'
            try {
                $left = $item.Entry.Length
                while (($n = $from.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    $left -= $n
                    if ($left -lt 0) { throw 'This zip is damaged: a file is larger than it claims to be.' }
                    $to.Write($buffer, 0, $n)
                    $done += $n
                    if ($progress -and (& $progress $done $total) -eq $false) { throw (New-Object OperationCanceledException) }
                }
            }
            finally { $to.Dispose(); $from.Dispose() }
            if ($mark) { $s = $files.CreateTextFile("$($item.Path):Zone.Identifier", $true); $s.Write(($mark -join "`r`n") + "`r`n"); $s.Close() }
        }
        [IO.Directory]::Move($work, $dest)
        $finished = $true
    }
    finally {
        $z.Dispose()
        if (-not $finished -and (Test-Path -LiteralPath $work)) { Remove-Item -LiteralPath $work -Recurse -Force }
    }
}

# ---------- Working out what is what ----------
function Get-TitleScore([string]$name, [string]$title) {
    $n = $name.ToLower() -replace '[^a-z0-9]', ''
    $score = 0
    foreach ($w in ($title.ToLower() -split '[^a-z0-9]+' | Where-Object Length -ge 3)) { if ($n.Contains($w)) { $score += 20 } }
    if ($n.Length -ge 3 -and ($title.ToLower() -replace '[^a-z0-9]', '').Contains($n)) { $score += 15 }
    $score
}
function Sort-Programs($files, [string]$title) {
    @($files | Where-Object { $_.BaseName -notmatch $NotGames } | Sort-Object -Descending {
            $score = Get-TitleScore $_.BaseName $title
            if ($_.VersionInfo.FileDescription) { $score += [Math]::Min(20, (Get-TitleScore $_.VersionInfo.FileDescription $title)) }
            $score + [Math]::Min(20, $_.Length / 1MB) - 3 * $_.FullName.Split('\').Count
        } | ForEach-Object FullName)
}
function Find-GameFiles([string]$dir, [string]$title) {
    $files = @(Get-ChildItem -LiteralPath $dir -Recurse -File -Force)
    $programs = @($files | Where-Object Extension -eq '.exe')
    $discs = @($files | Where-Object { $_.Extension -in $Mountable } | Sort-Object -Descending {
            $score = Get-TitleScore $_.BaseName $title
            if ($_.BaseName -match '(cd|dis[ck])[ _-]*0*1(\D|$)') { $score += 15 }
            elseif ($_.BaseName -match '(cd|dis[ck])[ _-]*0*[2-9]') { $score -= 15 }
            $score
        } | ForEach-Object FullName)
    [pscustomobject]@{
        Title       = $title
        Folder      = $dir
        Discs       = $discs
        Programs    = @(Sort-Programs $programs $title)
        Installers  = @($files | Where-Object { $_.Extension -eq '.msi' -or ($_.Extension -eq '.exe' -and $_.BaseName -match '^(setup|install)|(setup|install|installer)$') } |
                Sort-Object { $_.FullName.Split('\').Count }, { - $_.Length } | ForEach-Object FullName)
        SetupScript = $files | Where-Object { $_.Extension -in '.cmd', '.bat' -and $_.BaseName -match 'set ?-?up|install' } | Sort-Object { $_.FullName.Length } | Select-Object -First 1 -ExpandProperty FullName
        Unsupported = @($files | Where-Object { $_.Extension -in '.cue', '.mdf', '.mds', '.nrg', '.ccd', '.cdi' } | ForEach-Object Name)
    }
}
function Get-InstalledApps {
    foreach ($root in 'HKLM:\SOFTWARE\Microsoft', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft', 'HKCU:\SOFTWARE\Microsoft') {
        Get-ItemProperty "$root\Windows\CurrentVersion\Uninstall\*" -ErrorAction SilentlyContinue | Where-Object DisplayName | ForEach-Object {
            [pscustomobject]@{ Key = $_.PSPath; Name = [string]$_.DisplayName; Folder = ([string]$_.InstallLocation).Trim('" ').TrimEnd('\') }
        }
    }
}
function Get-AppPrograms($app) {
    # Skip apps that give no folder, or one shared with other programs.
    $shared = "$env:SystemDrive", $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:SystemRoot
    if (-not $app.Folder -or $app.Folder -in $shared -or -not (Test-Path -LiteralPath $app.Folder -PathType Container)) { return }
    Get-ChildItem -LiteralPath $app.Folder -Recurse -File -Filter *.exe -ErrorAction SilentlyContinue
}
# After an installer has run, its new shortcuts and its new entry in Windows' app list lead to the game.
function Find-NewPrograms([datetime]$since, [string]$title, $appsBefore) {
    $shell = New-Object -ComObject WScript.Shell
    $targets = foreach ($place in 'CommonPrograms', 'Programs', 'CommonDesktopDirectory', 'DesktopDirectory') {
        $folder = [Environment]::GetFolderPath($place)
        if (-not $folder) { continue }
        Get-ChildItem -LiteralPath $folder -Recurse -Filter *.lnk -ErrorAction SilentlyContinue |
            Where-Object { $_.CreationTime -ge $since -or $_.LastWriteTime -ge $since } |
            ForEach-Object { $shell.CreateShortcut($_.FullName).TargetPath }
    }
    $files = @($targets | Where-Object { $_ -like '*.exe' -and $_ -notlike "$env:SystemRoot\*" -and (Test-Path -LiteralPath $_) } | Get-Item)
    $files += @(Get-InstalledApps | Where-Object Key -notin @($appsBefore | ForEach-Object Key) | ForEach-Object { Get-AppPrograms $_ })
    Sort-Programs ($files | Sort-Object FullName -Unique) $title
}
# An installed app whose name is part of the zip's name, such as "Some Game 2" for "Some Game 2 Gold".
function Find-InstalledApp([string]$title) {
    $wanted = ' ' + (($title.ToLower() -replace '[^a-z0-9]+', ' ').Trim()) + ' '
    Get-InstalledApps | ForEach-Object {
        $name = ($_.Name.ToLower() -replace '[^a-z0-9]+', ' ').Trim()
        if ($name.Length -ge 4 -and $wanted.Contains(" $name ") -and @(Sort-Programs (Get-AppPrograms $_) $title).Count) { $_ }
    } | Sort-Object { - $_.Name.Length } | Select-Object -First 1
}

# ---------- Updates ----------
function Get-NewerVersion([string]$json) {
    # Only the version number is used from GitHub's reply.
    $tag = [string]($json | ConvertFrom-Json).tag_name
    if ($tag -match '^v?(\d{1,5}\.\d{1,5}\.\d{1,5})$' -and [version]$Matches[1] -gt [version]$Version) { $Matches[1] }
}
function Read-Settings {
    $s = $null
    try { $s = Get-Content -LiteralPath $SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
    $last = [datetime]::MinValue
    if ($s) { [void][datetime]::TryParse([string]$s.LastUpdateCheck, [ref]$last) }
    [pscustomobject]@{ CheckForUpdates = -not ($s -and $s.CheckForUpdates -eq $false); LastUpdateCheck = $last }
}
function Save-Settings($settings) {
    [pscustomobject]@{ CheckForUpdates = $settings.CheckForUpdates; LastUpdateCheck = $settings.LastUpdateCheck.ToString('s') } |
        ConvertTo-Json | Set-Content -LiteralPath $SettingsPath -Encoding UTF8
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
# $suggest can hold Name, Discs and Programs, best guess first.
function Show-GameDialog($game, $suggest) {
    $f = New-Object Windows.Forms.Form -Property @{
        Text = $(if ($game) { 'Edit game' } else { 'Add game' }); ClientSize = '500,212'; Font = $font
        FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; MinimizeBox = $false; StartPosition = 'CenterParent'
    }
    $box = @{}
    $y = 16
    foreach ($row in @(('Name', 'Name'), ('Iso', 'Disc image'), ('Exe', 'Game program'))) {
        $f.Controls.Add((New-Object Windows.Forms.Label -Property @{ Text = $row[1]; Location = "14,$($y + 3)"; Size = '104,20' }))
        $box[$row[0]] = if ($row[0] -eq 'Name') { New-Object Windows.Forms.TextBox -Property @{ Location = "120,$y"; Size = '364,24' } }
        else { New-Object Windows.Forms.ComboBox -Property @{ Location = "120,$y"; Size = '274,24'; DropDownWidth = 600 } }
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
        if ($game.Iso) { $box.Iso.Text = Resolve-GamePath $game.Iso }
        $box.Exe.Text = Resolve-GamePath $game.Exe
        if ($game.Letter) { $letters.SelectedItem = $game.Letter }
    }
    $useProgram = {
        if (-not $box.Name.Text) { $box.Name.Text = Split-Path (Split-Path $box.Exe.Text) -Leaf }
        $f.UseWaitCursor = $true; $hint.Text = 'Looking up the original CD drive...'; $f.Refresh()
        $found = Find-CdLetter $box.Exe.Text
        $f.UseWaitCursor = $false
        if ($found) { $letters.SelectedItem = $found; $hint.Text = "Found: this game was installed from ${found}:" }
        else { $hint.Text = 'Not recorded. Try Any first.' }
    }
    if ($suggest) {
        $box.Name.Text = $suggest.Name
        foreach ($d in $suggest.Discs) { [void]$box.Iso.Items.Add($d) }
        foreach ($d in $suggest.Programs) { [void]$box.Exe.Items.Add($d) }
        if ($box.Iso.Items.Count) { $box.Iso.SelectedIndex = 0 }
        if ($box.Exe.Items.Count) { $box.Exe.SelectedIndex = 0; $f.Add_Shown($useProgram) }
        $note = if (-not $box.Exe.Items.Count) { "The game program wasn't found. Choose it with Browse." }
        elseif (-not $box.Iso.Items.Count) { "No disc image was found. Leave it empty if the game starts without one." }
        if ($note) { $f.Controls.Add((New-Object Windows.Forms.Label -Property @{ Location = '14,166'; Size = '290,36'; Text = $note })) }
    }

    $browseIso.Add_Click({
        $d = New-Object Windows.Forms.OpenFileDialog -Property @{ Title = 'Choose the disc image'; Filter = 'Disc images (*.iso;*.img)|*.iso;*.img' }
        if ($d.ShowDialog($f) -eq 'OK') { $box.Iso.Text = $d.FileName }
    })
    $browseExe.Add_Click({
        $d = New-Object Windows.Forms.OpenFileDialog -Property @{ Title = 'Choose the installed game'; Filter = 'Programs (*.exe)|*.exe'; InitialDirectory = ${env:ProgramFiles(x86)} }
        if ($d.ShowDialog($f) -ne 'OK') { return }
        $box.Exe.Text = $d.FileName
        & $useProgram
    })
    $ok.Add_Click({
        $isoPath = $box.Iso.Text.Trim('" '); $exePath = $box.Exe.Text.Trim('" ')
        if (-not $box.Name.Text.Trim()) { Show-Error 'Give the game a name.'; return }
        if ($isoPath -and -not (Test-Path -LiteralPath $isoPath -PathType Leaf)) { Show-Error 'That disc image was not found. Leave it empty if the game has no disc.'; return }
        if ($isoPath -and [IO.Path]::GetExtension($isoPath) -notin $Mountable) { Show-Error 'Windows can only open .iso and .img discs. Convert other types, such as .bin/.cue, to .iso first.'; return }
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
$update = New-Object Windows.Forms.LinkLabel -Property @{ Location = '226,304'; Size = '280,18'; TextAlign = 'TopRight'; Text = "Version $Version - check for updates" }
$credit = New-Object Windows.Forms.LinkLabel -Property @{ Location = '14,304'; Size = '200,18'; Text = 'Built by Jongle' }
$credit.LinkArea = New-Object Windows.Forms.LinkArea 9, 6
$credit.Add_LinkClicked({ Start-Process 'https://jongle.me' })
$form.Controls.AddRange(@($list, $status, $credit, $update))

function Update-List([int]$select = 0) {
    $list.Items.Clear()
    foreach ($g in $script:games) { [void]$list.Items.Add($g.Name) }
    if ($list.Items.Count) { $list.SelectedIndex = [Math]::Max(0, [Math]::Min($select, $list.Items.Count - 1)) }
    $status.Text = if ($list.Items.Count) { 'Double-click a game to play. Drop a disc image or zip here to add another.' } else { 'Drop a disc image or zip here, or choose Add game.' }
}
function Invoke-Selected([scriptblock]$action) {
    if ($list.SelectedIndex -lt 0) { $status.Text = 'Choose a game first.'; return }
    $form.UseWaitCursor = $true; $form.Refresh()
    try { & $action $script:games[$list.SelectedIndex] }
    catch { Show-Error $_.Exception.Message }
    finally { $form.UseWaitCursor = $false }
}
function Add-Game($suggest) {
    $new = Show-GameDialog $null $suggest
    if ($new) { $script:games = @($script:games) + $new; Save-Games $script:games; Update-List ($script:games.Count - 1) }
}

function Show-ExtractDialog([string]$zip, [string]$title, [long]$size) {
    $f = New-Object Windows.Forms.Form -Property @{
        Text = 'Add from zip'; ClientSize = '500,142'; Font = $font
        FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; MinimizeBox = $false; StartPosition = 'CenterParent'
    }
    $info = New-Object Windows.Forms.Label -Property @{ Location = '14,14'; Size = '472,36'; UseMnemonic = $false; Text = "Extract $(Split-Path $zip -Leaf) to this folder? It needs $([Math]::Ceiling($size / 1MB)) MB, and the game will stay there." }
    $path = New-Object Windows.Forms.TextBox -Property @{ Location = '14,58'; Size = '380,24'; Text = (Join-Path (Join-Path $env:USERPROFILE 'CD Games') $title) }
    $browse = New-Object Windows.Forms.Button -Property @{ Text = 'Browse...'; Location = '402,57'; Size = '82,26' }
    $ok = New-Object Windows.Forms.Button -Property @{ Text = 'Extract'; Location = '312,100'; Size = '82,28'; DialogResult = 'OK' }
    $cancel = New-Object Windows.Forms.Button -Property @{ Text = 'Cancel'; Location = '402,100'; Size = '82,28'; DialogResult = 'Cancel' }
    $browse.Add_Click({
        $d = New-Object Windows.Forms.FolderBrowserDialog -Property @{ Description = 'Choose where to put the game folder' }
        if ($d.ShowDialog($f) -eq 'OK') { $path.Text = Join-Path $d.SelectedPath $title }
    })
    $f.Controls.AddRange(@($info, $path, $browse, $ok, $cancel)); $f.AcceptButton = $ok; $f.CancelButton = $cancel
    if ($f.ShowDialog($form) -eq 'OK' -and [IO.Path]::IsPathRooted($path.Text.Trim('" '))) { $path.Text.Trim('" ') }
}
function Expand-WithProgress([string]$zip, [string]$dest) {
    $f = New-Object Windows.Forms.Form -Property @{
        Text = 'Extracting...'; ClientSize = '400,86'; Font = $font; ControlBox = $false
        FormBorderStyle = 'FixedDialog'; StartPosition = 'CenterParent'
    }
    $bar = New-Object Windows.Forms.ProgressBar -Property @{ Location = '14,14'; Size = '372,20' }
    $stop = New-Object Windows.Forms.Button -Property @{ Text = 'Cancel'; Location = '304,46'; Size = '82,28' }
    $stop.Add_Click({ $script:stopExtract = $true })
    $f.Controls.AddRange(@($bar, $stop))
    $script:stopExtract = $false
    $script:extractError = $null
    $f.Add_Shown({
        try {
            Expand-GameZip $zip $dest {
                param($done, $total)
                $bar.Value = [Math]::Min(100, [int](100 * $done / [Math]::Max(1, $total)))
                [Windows.Forms.Application]::DoEvents()
                -not $script:stopExtract
            }
        }
        catch { $script:extractError = $_.Exception }
        $f.Close()
    })
    [void]$f.ShowDialog($form)
    if ($script:extractError) {
        if ($script:extractError.GetBaseException() -is [OperationCanceledException]) { return $false }
        throw $script:extractError
    }
    $true
}
# Waits for the installer to close, then looks for the game. Returns nothing if cancelled.
function Wait-Installer($process, [datetime]$since, [string]$title, $appsBefore) {
    $f = New-Object Windows.Forms.Form -Property @{
        Text = 'Waiting for the installer'; ClientSize = '420,122'; Font = $font; ControlBox = $false
        FormBorderStyle = 'FixedDialog'; StartPosition = 'CenterParent'
    }
    $text = New-Object Windows.Forms.Label -Property @{ Location = '14,14'; Size = '392,54'; Text = "Finish the installer. The game is added when the installer closes, so there is nothing to do here." }
    $go = New-Object Windows.Forms.Button -Property @{ Text = 'Look now'; Location = '232,80'; Size = '82,28'; DialogResult = 'OK' }
    $cancel = New-Object Windows.Forms.Button -Property @{ Text = 'Cancel'; Location = '322,80'; Size = '82,28'; DialogResult = 'Cancel' }
    $f.Controls.AddRange(@($text, $go, $cancel)); $f.CancelButton = $cancel
    $watch = New-Object Windows.Forms.Timer -Property @{ Interval = 1500 }
    $watch.Add_Tick({
        $open = try { $process -and -not $process.HasExited } catch { [bool](Get-Process -Id $process.Id -ErrorAction SilentlyContinue) }
        if ($open) { return }
        $watch.Stop()
        if (@(Find-NewPrograms $since $title $appsBefore).Count) { $f.DialogResult = 'OK'; return }
        # Some installers hand over to a second program and close early, so keep looking.
        $text.Text = "The installer closed, but no new game has been found yet. Still looking. If it has finished, choose Look now and pick the game yourself."
        $watch.Start()
    })
    $f.Add_Shown({ $watch.Start() })
    $answer = $f.ShowDialog($form)
    $watch.Dispose()
    if ($answer -eq 'OK') { [pscustomobject]@{ Programs = @(Find-NewPrograms $since $title $appsBefore) } }
}
function Install-Game([string]$setup, [string]$disc, $found) {
    $discs = @($disc | Where-Object { $_ }) + @($found.Discs | Where-Object { $_ -ne $disc })
    $app = Find-InstalledApp $found.Title
    if ($app) {
        $answer = [Windows.Forms.MessageBox]::Show("$($app.Name) is already installed. Add that copy?`n`nChoose No to run the installer again.", $AppName, 'YesNoCancel', 'Question')
        if ($answer -eq 'Cancel') { return }
        if ($answer -eq 'Yes') { Add-Game @{ Name = $app.Name; Discs = $discs; Programs = @(Sort-Programs (Get-AppPrograms $app) $found.Title) }; return }
    }
    $answer = [Windows.Forms.MessageBox]::Show("This game has to be installed first. Run its installer?`n`n$setup`n`nOnly run it if you trust where you got it.", $AppName, 'YesNo', 'Warning', 'Button2')
    if ($answer -ne 'Yes') { $status.Text = 'Not installed. The files are still in the folder you chose.'; return }
    $before = @(Get-InstalledApps)
    $since = (Get-Date).AddSeconds(-5)
    $process = Start-Process -FilePath $setup -WorkingDirectory (Split-Path $setup) -PassThru
    $result = Wait-Installer $process $since $found.Title $before
    if ($result) { Add-Game @{ Name = $found.Title; Discs = $discs; Programs = $result.Programs } }
}
function Import-Zip([string]$zip) {
    $title = Get-GameTitle $zip
    $dest = Show-ExtractDialog $zip $title (Get-ZipSize $zip)
    if (-not $dest) { return }
    if (Test-Path -LiteralPath $dest -PathType Container) {
        if ([Windows.Forms.MessageBox]::Show("This folder already exists. Use the files that are in it?`n`n$dest", $AppName, 'YesNo', 'Question') -ne 'Yes') { return }
    }
    elseif (-not (Expand-WithProgress $zip $dest)) { $status.Text = 'Cancelled. Nothing was kept.'; return }
    $status.Text = 'Looking for the game...'; $form.Refresh()
    $found = Find-GameFiles $dest $title
    if ($found.Programs.Count) {
        if ($found.SetupScript) {
            [void][Windows.Forms.MessageBox]::Show("This zip has its own setup file. If the game doesn't start, run it, if you trust where you got it:`n`n$($found.SetupScript)", $AppName, 'OK', 'Information')
        }
        Add-Game @{ Name = $title; Discs = $found.Discs; Programs = $found.Programs }
    }
    elseif ($found.Installers.Count) { Install-Game $found.Installers[0] $null $found }
    elseif ($found.Discs.Count) {
        $disc = $found.Discs[0]
        $cd = Mount-Disc $disc
        try {
            $setup = Get-ChildItem -LiteralPath "${cd}:\" -File | Where-Object { $_.Name -match '^(setup|install)\.(exe|msi)$' } | Select-Object -First 1 -ExpandProperty FullName
            if ($setup) { Install-Game $setup $disc $found }
            else { Show-Error 'No installer was found on this disc. Choose the game program yourself if it is already installed.'; Add-Game @{ Name = $title; Discs = $found.Discs; Programs = @() } }
        }
        finally { Dismount-Disc ([pscustomobject]@{ Iso = $disc; Letter = '' }) }
    }
    else {
        $why = if ($found.Unsupported.Count) { "It has a disc type Windows can't open ($($found.Unsupported[0])). Convert it to .iso first." } else { 'No game, installer or disc image was found.' }
        Show-Error "$why`n`nThe extracted files are in:`n$dest"
    }
}
function Add-Dropped([string]$path) {
    try {
        switch ([IO.Path]::GetExtension($path)) {
            '.zip' { Import-Zip $path }
            { $_ -in $Mountable } { Add-Game @{ Name = Get-GameTitle $path; Discs = @($path); Programs = @() } }
            { $_ -in '.7z', '.rar' } { Show-Error 'Only .zip files can be opened. Extract this one yourself, then choose Add game.' }
            default { Show-Error 'Drop a disc image (.iso or .img) or a .zip file.' }
        }
    }
    catch { Show-Error $_.Exception.Message }
}
# Play runs in its own process, so the disc is still ejected if this window is closed first.
$playAction = { Invoke-Selected { param($g)
        Start-Process $PowerShell -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Play $($g.Id)"
        $status.Text = if ($g.Iso) { "Starting $($g.Name). Its disc is ejected when you close the game." } else { "Starting $($g.Name)." } } }

$y = 14
foreach ($b in @(
        @('Play', $playAction),
        @('Add game...', { Add-Game }),
        @('Add from zip...', {
                $d = New-Object Windows.Forms.OpenFileDialog -Property @{ Title = 'Choose a zip'; Filter = 'Zip files (*.zip)|*.zip' }
                if ($d.ShowDialog($form) -eq 'OK') { Add-Dropped $d.FileName } }),
        @('Edit...', { Invoke-Selected { param($g)
                    $i = $list.SelectedIndex; $new = Show-GameDialog $g
                    if ($new) { $script:games[$i] = $new; Save-Games $script:games; Update-List $i } } }),
        @('Remove', { Invoke-Selected { param($g)
                    if ([Windows.Forms.MessageBox]::Show("Remove $($g.Name) from this list?`n`nThe game and its disc image stay on your PC.", $AppName, 'YesNo', 'Question') -eq 'Yes') {
                        $script:games = @($script:games | Where-Object Id -ne $g.Id); Save-Games $script:games; Update-List } } }),
        @('Desktop shortcut', { Invoke-Selected { param($g) $status.Text = "Created $(Split-Path (New-GameShortcut $g) -Leaf) on your desktop." } }),
        @('Eject disc', { Invoke-Selected { param($g) Dismount-Disc $g; $status.Text = if ($g.Iso) { "Ejected the disc for $($g.Name)." } else { "$($g.Name) has no disc." } } }))) {
    $button = New-Object Windows.Forms.Button -Property @{ Text = $b[0]; Location = "378,$y"; Size = '128,31' }
    $button.Add_Click($b[1])
    $form.Controls.Add($button)
    if ($b[0] -eq 'Play') { $form.AcceptButton = $button }
    $y += 38
}
$list.Add_DoubleClick($playAction)
$form.Add_DragEnter({ if ($_.Data.GetDataPresent('FileDrop')) { $_.Effect = 'Copy' } })
$form.Add_DragDrop({
    # Let the drop finish first, or Explorer stays frozen while the windows are open.
    $script:dropped = [string]@($_.Data.GetData('FileDrop'))[0]
    [void]$form.BeginInvoke([Action] { Add-Dropped $script:dropped })
})

# Updates: ask GitHub for the latest version, at most once a day unless the link is clicked.
$script:newVersion = $null
$timer = New-Object Windows.Forms.Timer -Property @{ Interval = 300 }
function Start-UpdateCheck([bool]$asked) {
    if ($timer.Enabled) { return }
    $script:askedForUpdate = $asked
    if ($asked) { $update.Text = 'Checking...' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $script:web = New-Object Net.Http.HttpClient
    $script:web.Timeout = [TimeSpan]::FromSeconds(15)
    $script:web.MaxResponseContentBufferSize = 1MB
    [void]$script:web.DefaultRequestHeaders.UserAgent.TryParseAdd('CD-Game-Launcher')
    $script:reply = $script:web.GetStringAsync("https://api.github.com/repos/$Repo/releases/latest")
    $timer.Start()
}
$timer.Add_Tick({
    if (-not $script:reply.IsCompleted) { return }
    $timer.Stop()
    try {
        $script:newVersion = Get-NewerVersion $script:reply.GetAwaiter().GetResult()
        $settings.LastUpdateCheck = Get-Date
        try { Save-Settings $settings } catch { }
        $update.Text = if ($script:newVersion) { "Version $($script:newVersion) is available - download" }
        elseif ($script:askedForUpdate) { "Version $Version is the latest" } else { $update.Text }
    }
    catch { if ($script:askedForUpdate) { $update.Text = "Couldn't check for updates - try again" } }
    finally { $script:web.Dispose() }
})
$update.Add_LinkClicked({
    if ($script:newVersion) { Start-Process "https://github.com/$Repo/releases/latest" } else { Start-UpdateCheck $true }
})
$settings = Read-Settings
if ($settings.CheckForUpdates -and $settings.LastUpdateCheck -lt (Get-Date).AddDays(-1)) { $form.Add_Shown({ Start-UpdateCheck $false }) }

# The shortcut starts minimized to hide the console, and Windows passes that on to this window.
$form.Add_Shown({ $form.WindowState = 'Minimized'; $form.WindowState = 'Normal'; $form.Activate() })
Update-List
[void]$form.ShowDialog()
