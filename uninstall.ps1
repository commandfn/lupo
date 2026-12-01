# Removes the Lupo desktop app from Windows (PowerShell), with everything it left behind,
# registry entries included:
#   irm https://raw.githubusercontent.com/commandfn/lupo/main/uninstall.ps1 | iex
# Downloaded videos and music are never touched. $env:LUPO_DIR is checked too, if you set it.

# A script block, so "irm | iex" leaves no variables or settings behind in your window
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    try { Clear-Host } catch {}
    Write-Host ''
    @'
╷  ╷ ╷╭─╮╭─╮   ╷ ╷╭╮╷╷╭╮╷╭─╮╶┬╴╭─╮╷  ╷  ╭─╴╭─╮
│  │ │├─╯│ │   │ ││╰┤││╰┤╰─╮ │ ├─┤│  │  ├╴ ├┬╯
╰─╴╰─╯╵  ╰─╯   ╰─╯╵ ╵╵╵ ╵╰─╯ ╵ ╵ ╵╰─╴╰─╴╰─╴╵╰╴
'@ -split "`r?`n" | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkYellow; Start-Sleep -Milliseconds 50 }
    Write-Host ''
    Write-Host '  uninstaller by Nam Nguyen' -ForegroundColor DarkGray
    Write-Host ''

    $appId = '{6F0C2B7A-4E1D-4B8E-9C53-2A7F1D9E4C10}_is1' # the Windows setup's id (packaging/windows.iss)
    $ui = @{ removed = @(); note = ''; bytes = [long]0; messy = $false; found = $false }

    # Gone <paths>: delete what exists, adding its size and name to the stage's tally
    function Gone([string[]]$paths) {
        foreach ($path in $paths) {
            if (-not $path -or -not (Test-Path -LiteralPath $path)) { continue }
            $size = (Get-ChildItem -LiteralPath $path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
            if (-not $size) { $size = (Get-Item -LiteralPath $path -Force).Length }
            Remove-Item -LiteralPath $path -Recurse -Force
            if ($size) { $ui.bytes += $size }
            $ui.removed += $path
        }
    }

    # GoneAsAdmin <paths>: for places only an admin can change. Windows asks first (the admin
    # prompt); if the user says no, the paths stay and the stage says so.
    function GoneAsAdmin([string[]]$paths) {
        $left = @($paths | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
        if (-not $left) { return }
        try { Gone $left; return } catch {}
        $quoted = ($left | ForEach-Object { "'" + $_.Replace("'", "''") + "'" }) -join ','
        try {
            Start-Process powershell -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '-NoProfile', '-Command', "Remove-Item -LiteralPath $quoted -Recurse -Force"
        } catch {}
        foreach ($path in $left) {
            if (Test-Path -LiteralPath $path) { $ui.note = "kept $path (needs admin)" } else { $ui.removed += $path }
        }
    }

    # Forget <key> <pattern>: delete the registry values under a key whose names match
    function Forget([string]$key, [string]$pattern) {
        if (-not (Test-Path -LiteralPath $key)) { return }
        foreach ($name in (Get-Item -LiteralPath $key).GetValueNames()) {
            if ($name -match $pattern) {
                Remove-ItemProperty -LiteralPath $key -Name $name -ErrorAction SilentlyContinue
                $ui.removed += "registry: $name"
            }
        }
    }

    # Stage <n> <label> <work>: what it is doing, then a tick and what it did
    function Stage([int]$n, [string]$label, [scriptblock]$work) {
        $ui.removed = @()
        $ui.note = ''
        $text = "[$n/4] $label"
        Write-Host "  ... $text" -NoNewline -ForegroundColor DarkGray
        $ok = $true
        try { & $work } catch { $ok = $false; $ui.note = $_.Exception.Message }
        # Something failed or stayed: keep the list on screen at the end
        if (-not $ok -or $ui.note -like 'kept *') { $ui.messy = $true }
        if ($ui.removed.Count) { $ui.found = $true }
        $status = if ($ui.note) { $ui.note } elseif ($ui.removed.Count) { "removed $($ui.removed.Count)" } else { 'nothing there' }
        Write-Host "`r  " -NoNewline
        if ($ok) { Write-Host ([char]0x2713) -NoNewline -ForegroundColor Green } else { Write-Host 'x' -NoNewline -ForegroundColor Red }
        Write-Host " $text  " -NoNewline
        Write-Host $status -ForegroundColor DarkGray
        foreach ($item in $ui.removed) { Write-Host "      $($item.Replace($HOME, '~'))" -ForegroundColor DarkGray }
    }

    $programs = Join-Path $env:LOCALAPPDATA 'Programs\Lupo'
    $data = Join-Path $env:APPDATA 'Lupo'

    Stage 1 'closing Lupo' {
        # Lupo, and any download it left running from its own folders
        $running = @(Get-Process lupo, yt-dlp*, ffmpeg, ffprobe, deno -ErrorAction SilentlyContinue | Where-Object { $_.Path -like '*\Lupo\*' })
        foreach ($p in $running) { Stop-Process $p -Force -ErrorAction SilentlyContinue; $p.WaitForExit(5000) | Out-Null }
        $ui.note = if ($running.Count) { 'closed' } else { "wasn't running" }
    }

    Stage 2 'removing the app' {
        # The Windows setup's own uninstaller first: it also removes its registry entry
        foreach ($hive in 'HKCU:', 'HKLM:') {
            foreach ($root in 'Software\Microsoft\Windows\CurrentVersion\Uninstall', 'Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall') {
                $key = "$hive\$root\$appId"
                if (-not (Test-Path -LiteralPath $key)) { continue }
                $entry = Get-ItemProperty -LiteralPath $key
                $exe = ($entry.UninstallString -replace '"', '').Trim()
                $where = $entry.InstallLocation
                if (Test-Path -LiteralPath $exe) {
                    $run = @{ FilePath = $exe; ArgumentList = '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'; Wait = $true }
                    # An install for everyone needs admin to remove: Windows asks first
                    if ($hive -eq 'HKLM:') { $run.Verb = 'RunAs' }
                    try { Start-Process @run } catch { throw 'the install for all users needs admin; run this again and choose Yes' }
                    # The uninstaller finishes from a copy of itself; wait for the folder to go
                    for ($i = 0; $i -lt 30 -and $where -and (Test-Path -LiteralPath $where); $i++) { Start-Sleep -Milliseconds 500 }
                    $ui.removed += "Lupo setup ($(if ($hive -eq 'HKLM:') { 'all users' } else { 'this user' }))"
                }
                if (Test-Path -LiteralPath $key) { Remove-Item -LiteralPath $key -Recurse -Force -ErrorAction SilentlyContinue }
                Gone $where
            }
        }
        # The one-command install, and anything left in Program Files (that needs admin)
        Gone $programs, $env:LUPO_DIR
        GoneAsAdmin (Join-Path $env:ProgramFiles 'Lupo')
    }

    Stage 3 'removing dependencies and settings' {
        Gone $data
    }

    Stage 4 'clearing installers, caches, shortcuts and registry' {
        $menu = [Environment]::GetFolderPath('Programs')
        $everyone = [Environment]::GetFolderPath('CommonPrograms')
        $desktop = [Environment]::GetFolderPath('Desktop')
        $pinned = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned'
        $recent = Join-Path $env:APPDATA 'Microsoft\Windows\Recent'
        Gone (Join-Path $menu 'Lupo.lnk'), (Join-Path $desktop 'Lupo.lnk'), (Join-Path $env:TEMP 'lupo-thumbs'),
            (Join-Path $pinned 'TaskBar\Lupo.lnk'), (Join-Path $pinned 'StartMenu\Lupo.lnk'), (Join-Path $recent 'Lupo.lnk')
        # The installer files downloaded from the release page, and their recent-file links
        foreach ($where in (Join-Path $HOME 'Downloads'), $desktop, $recent) {
            Gone @(Get-ChildItem -Path $where -Filter 'lupo-windows-*' -File -ErrorAction SilentlyContinue | ForEach-Object FullName)
        }
        Gone @(Get-ChildItem -Path $env:TEMP -Filter 'lupo-windows-*.zip' -ErrorAction SilentlyContinue | ForEach-Object FullName)
        GoneAsAdmin (Join-Path $everyone 'Lupo.lnk') # the setup's uninstaller usually removed it already

        # What Windows remembers about lupo.exe and the setup files
        $exe = '\\lupo\.exe|lupo-windows-[^\\]*\.exe'
        Forget 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\MuiCache' $exe
        Forget 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Compatibility Assistant\Store' $exe
        Forget 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers' $exe
        foreach ($key in Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FeatureUsage' -ErrorAction SilentlyContinue) {
            Forget $key.PSPath $exe
        }
        # Start menu usage counts keep names in ROT13: lupo.exe is yhcb.rkr, Lupo.lnk is Yhcb.yax
        foreach ($key in Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\UserAssist' -ErrorAction SilentlyContinue) {
            Forget (Join-Path $key.PSPath 'Count') '\\yhcb\.rkr$|\\Yhcb\.yax$|yhcb-jvaqbjf'
        }
        if (Test-Path 'HKCU:\Software\Lupo') { Remove-Item 'HKCU:\Software\Lupo' -Recurse -Force; $ui.removed += 'registry: HKCU\Software\Lupo' }
    }

    # Nothing of Lupo anywhere: no goodbye for something that wasn't there
    if (-not $ui.found -and -not $ui.messy) {
        try { Clear-Host } catch {}
        Write-Host ''
        Write-Host "  Lupo isn't installed. " -NoNewline
        Write-Host 'Nothing to remove.' -ForegroundColor DarkGray
        Write-Host ''
        return
    }

    $freed = if ($ui.bytes -lt 1MB) { '{0:N0} KB' -f ($ui.bytes / 1KB) } else { '{0:N1} MB' -f ($ui.bytes / 1MB) }
    Write-Host ''
    # A clean screen for the dog, unless there is something to read in the list
    if (-not $ui.messy) {
        Start-Sleep 2
        try { Clear-Host } catch {}
        Write-Host ''
    }
    @'
╭────────────────────────────────╮
│  goodbye! sorry to see you go  │
╰───────┬────────────────────────╯
        │
        __
     __/o \_
     \____  \
         /   \
   __   //\   \
__/o \-//--\   \_/
\____  ___  \  |
     ||   \ |\ |
    _||   _||_||
'@ -split "`r?`n" | ForEach-Object { Write-Host "  $_"; Start-Sleep -Milliseconds 30 }
    Write-Host ''
    Write-Host '  Lupo is gone. ' -NoNewline
    Write-Host "Freed $freed. Your downloaded videos and music were not touched." -ForegroundColor DarkGray
    Write-Host ''
}
