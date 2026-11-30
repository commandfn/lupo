# Installs the Lupo desktop app on Windows (PowerShell):
#   irm https://raw.githubusercontent.com/commandfn/lupo/main/install.ps1 | iex
# Running it again updates Lupo.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # the progress bar makes Invoke-WebRequest many times slower

$repo = 'commandfn/lupo'
$dir = Join-Path $env:LOCALAPPDATA 'Programs\Lupo'
$arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { 'arm64' } else { 'x64' }
$zip = Join-Path ([IO.Path]::GetTempPath()) "lupo-windows-$arch.zip"

Write-Host "downloading lupo-windows-$arch"
Invoke-WebRequest "https://github.com/$repo/releases/latest/download/lupo-windows-$arch.zip" -OutFile $zip
Get-Process lupo -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$dir*" } | Stop-Process -Force
New-Item -ItemType Directory -Force $dir | Out-Null
Expand-Archive -Force $zip $dir
Remove-Item $zip

$shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'Lupo.lnk'
$link = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
$link.TargetPath = Join-Path $dir 'lupo.exe'
$link.WorkingDirectory = $dir
$link.Save()

Write-Host "installed $dir\lupo.exe (and Lupo in the Start menu)"
