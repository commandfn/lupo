# Removes the Lupo desktop app from Windows (PowerShell), with everything it left behind,
# registry entries included:
#   irm https://raw.githubusercontent.com/marcusccp/lupo/main/uninstall.ps1 | iex
# Downloaded videos and music are never touched. $env:LUPO_DIR is checked too, if you set it.

# A script block, so "irm | iex" leaves no variables or settings behind in your window
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    $fancy = $false
    try {
        if (-not [Console]::IsOutputRedirected -and [Console]::WindowWidth -ge 45 -and [Console]::BufferHeight -ge 15) {
            $null = [Console]::CursorTop
            $fancy = $true
        }
    } catch {}

    $prevEnc = try { [Console]::OutputEncoding } catch { $null }
    if ($fancy) { try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {} }

    function Test-NerdFont {
        if (-not $fancy) { return $false }
        switch -Regex ("$($env:LUPO_NERD_FONT)") {
            '^(0|false|no)$' { return $false }
            '^(1|true|yes)$' { return $true }
        }
        if ($env:GHOSTTY_RESOURCES_DIR -or $env:WEZTERM_EXECUTABLE -or $env:TERM_PROGRAM -in 'ghostty', 'WezTerm') {
            return $true
        }
        if ($env:WT_SESSION -or $env:TERM_PROGRAM -in 'vscode', 'WarpTerminal', 'Alacritty') {
            foreach ($dir in (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'), (Join-Path $env:WINDIR 'Fonts')) {
                if (Get-ChildItem -LiteralPath $dir -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '(?i)nerd|NF[-.]' } | Select-Object -First 1) {
                    return $true
                }
            }
        }
        return $false
    }
    $nerd = Test-NerdFont
    $icoPrompt = if ($nerd) { [string][char]0xf054 } else { '>' }
    $icoOk = if ($nerd) { [char]0xf00c } else { [char]0x2713 }

    if ($fancy -and $env:LUPO_FROM_LAUNCHER) {
        try { Clear-Host } catch {}
        try { [Console]::CursorVisible = $false } catch {}
        Write-Host ''
    } else {
        if ($fancy) { try { Clear-Host } catch {} }
        Write-Host ''
        @(
            '\u2577  \u2577 \u2577\u256d\u2500\u256e\u256d\u2500\u256e   \u2577 \u2577\u256d\u256e\u2577\u2577\u256d\u256e\u2577\u256d\u2500\u256e\u2576\u252c\u2574\u256d\u2500\u256e\u2577  \u2577  \u256d\u2500\u2574\u256d\u2500\u256e'
            '\u2502  \u2502 \u2502\u251c\u2500\u256f\u2502 \u2502   \u2502 \u2502\u2502\u2570\u2524\u2502\u2502\u2570\u2524\u2570\u2500\u256e \u2502 \u251c\u2500\u2524\u2502  \u2502  \u251c\u2574 \u251c\u252c\u256f'
            '\u2570\u2500\u2574\u2570\u2500\u256f\u2575  \u2570\u2500\u256f   \u2570\u2500\u256f\u2575 \u2575\u2575\u2575 \u2575\u2570\u2500\u256f \u2575 \u2575 \u2575\u2570\u2500\u2574\u2570\u2500\u2574\u2570\u2500\u2574\u2575\u2570\u2574'
        ) | ForEach-Object {
            Write-Host "  $([regex]::Unescape($_))" -ForegroundColor DarkYellow
            if ($fancy) { Start-Sleep -Milliseconds 50 }
        }
        Write-Host ''
        Write-Host '  uninstaller by Nam Nguyen' -ForegroundColor DarkGray
        Write-Host ''
        if ($fancy) {
            try { [Console]::CursorVisible = $false } catch {}
            Start-Sleep -Milliseconds 1100
            try { Clear-Host } catch {}
            Write-Host ''
        }
    }

    $appId = '{6F0C2B7A-4E1D-4B8E-9C53-2A7F1D9E4C10}_is1' # the Windows setup's id (packaging/windows.iss)
    $ui = @{
        removed = @(); note = ''; bytes = [long]0; messy = $false; found = $false
        pct = 0; frame = 0; walkAcc = 0; steps = 0; drawn = $false; ground = '--_-__-____----_-___-____'
        heading = ''; stepTag = ''; topRow = 0; bottomRow = 0
    }

    function Advance([int]$n) {
        $ui.walkAcc += $n
        while ($ui.walkAcc -ge 4) {
            $ui.walkAcc -= 4
            $ui.frame = ($ui.frame + 1) % 4
            $ui.steps++
            $g = $ui.ground
            $ui.ground = $g.Substring($g.Length - 1) + $g.Substring(0, $g.Length - 1)
        }
    }

    function Draw([string]$heading, [string]$tag) {
        if (-not $fancy) { return }
        $filled = [int][Math]::Floor($ui.pct * 32 / 100)
        $width = try { [Math]::Max(45, [Console]::WindowWidth - 1) } catch { 79 }
        $pad = { param([string]$s) if ($s.Length -gt $width) { $s.Substring(0, $width) } else { $s.PadRight($width) } }
        switch ($ui.frame) {
            0 { $t0 = '                            _   '; $t1 = '        ____                \\  '; $legs = '          /   \           \  /  ' }
            1 { $t0 = '                             _  '; $t1 = '        ____                \|  '; $legs = '           | |             ||   ' }
            2 { $t0 = '                            _   '; $t1 = '        ____                \\  '; $legs = '          \  /            /   \ ' }
            default { $t0 = '                             _  '; $t1 = '        ____                \|  '; $legs = '            ||             | |  ' }
        }
        if ($ui.drawn) {
            try { [Console]::SetCursorPosition(0, $ui.topRow) } catch {}
        } else {
            try { $ui.topRow = [Console]::CursorTop } catch {}
        }
        $ui.drawn = $true
        $eye = if (($ui.steps % 16) -eq 15) { '-' } else { 'e' }
        Write-Host (& $pad "  $t0") -ForegroundColor White
        Write-Host (& $pad "  $t1") -ForegroundColor White
        Write-Host (& $pad "    o____/$eye ) )________________\\") -ForegroundColor White
        Write-Host (& $pad '     \____                       )') -ForegroundColor White
        Write-Host (& $pad '            \___________________/') -ForegroundColor White
        Write-Host (& $pad "  $legs") -ForegroundColor White
        Write-Host (& $pad "    $($ui.ground)") -ForegroundColor DarkGray
        Write-Host (& $pad '')
        Write-Host "  $icoPrompt " -NoNewline -ForegroundColor White
        Write-Host ($heading.PadRight(16)) -NoNewline -ForegroundColor DarkYellow
        $rightText = $tag.PadLeft(20)
        $restPad = [Math]::Max(0, $width - 40)
        Write-Host ($rightText + (' ' * $restPad)) -ForegroundColor DarkGray
        Write-Host '  ' -NoNewline
        Write-Host ([string][char]0x2588 * $filled) -NoNewline -ForegroundColor DarkYellow
        Write-Host ([string][char]0x2591 * (32 - $filled)) -NoNewline -ForegroundColor DarkGray
        $pctText = ('  {0,3}%' -f $ui.pct) + (' ' * [Math]::Max(0, $width - 40))
        Write-Host $pctText -NoNewline
        if ($ui.bottomRow -gt $ui.topRow + 9) {
            try { [Console]::SetCursorPosition(0, $ui.bottomRow) } catch {}
        }
    }

    function ClearWalk {
        if (-not $fancy -or -not $ui.drawn) { return }
        Write-Host ''
        $ui.drawn = $false
        $ui.bottomRow = 0
    }

    function Fill([int]$to, [string]$heading, [string]$tag) {
        if (-not $fancy) {
            $ui.pct = $to
            return
        }
        while ($ui.pct -lt $to) {
            $ui.pct = [Math]::Min($to, $ui.pct + 2)
            Advance 1
            Draw $heading $tag
            Start-Sleep -Milliseconds 15
        }
        Draw $heading $tag
    }

    function TickWalk {
        if ($fancy -and $ui.heading) {
            Advance 4
            Draw $ui.heading $ui.stepTag
        }
    }

    # Gone <paths>: delete what exists, adding its size and name to the stage's tally
    function Gone([string[]]$paths) {
        foreach ($path in $paths) {
            if (-not $path -or -not (Test-Path -LiteralPath $path)) { continue }
            TickWalk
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
        ClearWalk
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
        TickWalk
        foreach ($name in (Get-Item -LiteralPath $key).GetValueNames()) {
            if ($name -match $pattern) {
                Remove-ItemProperty -LiteralPath $key -Name $name -ErrorAction SilentlyContinue
                $ui.removed += "registry: $name"
            }
        }
    }

    # Stage <n> <label> <work>: walk the left-facing dog below, then print what was removed above
    function Stage([int]$n, [string]$label, [scriptblock]$work) {
        $ui.removed = @()
        $ui.note = ''
        $text = "[$n/4] $label"
        $ui.heading = switch ($n) {
            1 { 'CLOSING LUPO' }
            2 { 'REMOVING APP' }
            3 { 'REMOVING DATA' }
            default { 'CLEANING UP' }
        }
        $ui.stepTag = "$n/4"
        if ($fancy) { Draw $ui.heading $ui.stepTag } else { Write-Host "  ... $text" -NoNewline -ForegroundColor DarkGray }
        $ok = $true
        try { & $work } catch { $ok = $false; $ui.note = $_.Exception.Message }
        # Something failed or stayed: keep the list on screen at the end
        if (-not $ok -or $ui.note -like 'kept *') { $ui.messy = $true }
        if ($ui.removed.Count) { $ui.found = $true }
        $status = if ($ui.note) { $ui.note } elseif ($ui.removed.Count) { "removed $($ui.removed.Count)" } else { 'nothing there' }
        if ($fancy) {
            if ($ui.bottomRow -eq 0) { Write-Host ''; Write-Host '' }
            Write-Host '  ' -NoNewline
        } else {
            Write-Host "`r  " -NoNewline
        }
        if ($ok) { Write-Host $icoOk -NoNewline -ForegroundColor Green } else { Write-Host 'x' -NoNewline -ForegroundColor Red }
        Write-Host " $text  " -NoNewline
        Write-Host $status -ForegroundColor DarkGray
        foreach ($item in $ui.removed) { Write-Host "      $($item.Replace($HOME, '~'))" -ForegroundColor DarkGray }
        if ($fancy) { try { $ui.bottomRow = [Console]::CursorTop } catch {} }
        Fill (25 * $n) $ui.heading $ui.stepTag
    }

    try {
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
                        ClearWalk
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
            if ($fancy) { try { Clear-Host } catch {} }
            Write-Host ''
            Write-Host "  Lupo isn't installed. " -NoNewline
            Write-Host 'Nothing to remove.' -ForegroundColor DarkGray
            Write-Host ''
            return
        }

        $freed = if ($ui.bytes -lt 1MB) { '{0:N0} KB' -f ($ui.bytes / 1KB) } else { '{0:N1} MB' -f ($ui.bytes / 1MB) }
        # Hold the completed list briefly with the dog at 100%, then clear to the goodbye dog
        if ($fancy) {
            if (-not $ui.messy) {
                for ($j = 0; $j -lt 12; $j++) {
                    Advance 4
                    Draw 'DONE' '4/4'
                    Start-Sleep -Milliseconds 100
                }
                try { Clear-Host } catch {}
            } else {
                ClearWalk
            }
        }
        Write-Host ''
        $vtFrames = @{
            f0 = @(
                '          __'
                '        _/ o\__,'
                '       /   ____/'
                '      /   /'
                '    _-   /\\   __'
                ' \_/   /---\\-/ o\__'
                '    \ |=  ___  ____/'
                '    | /| /   ||'
                '    ||_||    ||_'
                ' ~~~~~~~~~~~~~~~~~~~~~~~~~'
            )
            in = @(
                '          __'
                '        _/ -\__,'
                '       /   ____/'
                '      /   /'
                '     /   /\\   __'
                '  \_/   /--\\-/ O\__'
                '    |  /  ___  ____/'
                '    | /| /   ||'
                '    ||_||    ||_'
                ' ~~~~~~~~~~~~~~~~~~~~~~~~~'
            )
            out = @(
                '          __'
                '        _/ -\__,'
                '       /   ____/'
                '      /   /'
                '    _-   /\\   __'
                '  _/   /---\\-/ o\__'
                ' /  \ |=  ___  ____/'
                '    | /| /   ||'
                '    ||_||    ||_'
                ' ~~~~~~~~~~~~~~~~~~~~~~~~~'
            )
            wag_up = @(
                '          __'
                '        _/ .\__,  Arrrgh'
                '       /   ____/    _/'
                '      /   /'
                '     /   /\\   __'
                '  \_/   /--\\-/ *\__  Woof.'
                '    |  /  ___  ____/  _/'
                '    | /| /   ||'
                '    ||_||    ||_'
                ' ~~~~~~~~~~~~~~~~~~~~~~~~~'
            )
            wag_dn = @(
                '          __'
                '        _/ .\__,  Arrrgh'
                '       /   ____/    _/'
                '      /   /'
                '     /   /\\   __'
                '   _/   /--\\-/ *\__  Woof.'
                '  / |  /  ___  ____/  _/'
                '    | /| /   ||'
                '    ||_||    ||_'
                ' ~~~~~~~~~~~~~~~~~~~~~~~~~'
            )
        }
        if ($fancy) {
            $w = try { [Math]::Max(45, [Console]::WindowWidth - 1) } catch { 79 }
            for ($r = 0; $r -lt 13; $r++) { Write-Host '' }
            $endRow = try { [Console]::CursorTop } catch { 13 }
            $dogTop = [Math]::Max(0, $endRow - 13)
            try { [Console]::SetCursorPosition(0, $dogTop) } catch {}
            foreach ($line in $vtFrames['f0']) { Write-Host ("  $line").PadRight($w) -ForegroundColor White }
            Write-Host ''
            Write-Host '  Lupo is gone.'
            Write-Host "  Freed $freed. Your downloaded videos and music were not touched." -ForegroundColor DarkGray
            $endRow = try { [Console]::CursorTop } catch { $dogTop + 13 }
            $stepVt = {
                param([string]$name, [int]$ms)
                if ([Console]::KeyAvailable) { $null = [Console]::ReadKey($true); return $false }
                try { [Console]::SetCursorPosition(0, $dogTop) } catch {}
                foreach ($line in $vtFrames[$name]) {
                    $rowText = "  $line"
                    if ($rowText.Length -gt $w) { $rowText = $rowText.Substring(0, $w) } else { $rowText = $rowText.PadRight($w) }
                    Write-Host $rowText -ForegroundColor White
                }
                try { [Console]::SetCursorPosition(0, $endRow) } catch {}
                Start-Sleep -Milliseconds $ms
                if ([Console]::KeyAvailable) { $null = [Console]::ReadKey($true); return $false }
                return $true
            }
            :vtloop while ($true) {
                if (-not (& $stepVt 'f0' 350)) { break vtloop }
                for ($k = 0; $k -lt 10; $k++) {
                    if (-not (& $stepVt 'in' 140)) { break vtloop }
                    if (-not (& $stepVt 'out' 140)) { break vtloop }
                }
                Start-Sleep -Milliseconds 200
                if (-not (& $stepVt 'wag_up' 120)) { break vtloop }
                for ($k = 0; $k -lt 20; $k++) {
                    if (-not (& $stepVt 'wag_dn' 60)) { break vtloop }
                    if (-not (& $stepVt 'wag_up' 60)) { break vtloop }
                }
            }
            Write-Host ''
        } else {
            foreach ($line in $vtFrames['wag_up']) { Write-Host "  $line" }
            Write-Host ''
            Write-Host '  Lupo is gone.'
            Write-Host "  Freed $freed. Your downloaded videos and music were not touched." -ForegroundColor DarkGray
            Write-Host ''
        }
    } finally {
        if ($fancy) { try { [Console]::CursorVisible = $true } catch {} }
        if ($prevEnc) { try { [Console]::OutputEncoding = $prevEnc } catch {} }
    }
}
