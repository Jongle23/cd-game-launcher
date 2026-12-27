# Copies the launcher into the user's profile and adds a desktop shortcut, then opens it. No admin rights needed.
# The parameters are only for testing.
param([string]$Local = $env:LOCALAPPDATA, [string]$Desk = [Environment]::GetFolderPath('Desktop'))
$ErrorActionPreference = 'Stop'
try {
    $name = 'CD Game Launcher'
    if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') { throw "This PC's security settings (such as Smart App Control or a work or school policy) block PowerShell apps, so the launcher can't run here." }
    $source = Join-Path $PSScriptRoot "$name.ps1"
    if (-not (Test-Path -LiteralPath $source)) { throw 'Extract the whole download first, then run Install.cmd from the extracted folder.' }

    $target = Join-Path $Local $name
    New-Item -ItemType Directory -Path $target -Force | Out-Null
    $script = Join-Path $target "$name.ps1"
    Copy-Item -LiteralPath $source -Destination $script -Force
    Unblock-File -LiteralPath $script

    $link = Join-Path $Desk "$name.lnk"
    $s = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
    $s.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $s.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`""
    $s.IconLocation = "$env:SystemRoot\System32\imageres.dll,30"
    $s.WindowStyle = 7
    $s.Save()
    Write-Host "Installed. Next time, open $name from your desktop." -ForegroundColor Green
    Start-Process -FilePath $link
    Start-Sleep -Seconds 3
}
catch {
    Write-Host "Install did not finish: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
