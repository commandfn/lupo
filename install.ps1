# Installs the Lupo desktop app on Windows (PowerShell):
#   irm https://raw.githubusercontent.com/marcusccp/lupo/main/install.ps1 | iex
# Running it again updates Lupo, then opens it ($env:LUPO_NO_OPEN = 1 doesn't).
# $env:LUPO_DIR overrides where it goes.
# $env:LUPO_ARCHIVE installs a local .zip instead of downloading one.

# A script block, so "irm | iex" leaves no variables or settings behind in your window
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $prevProto = [Net.ServicePointManager]::SecurityProtocol
    [Net.ServicePointManager]::SecurityProtocol = $prevProto -bor [Net.SecurityProtocolType]::Tls12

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
    $icoPrompt = if (Test-NerdFont) { [string][char]0xf054 } else { '>' }

    # Start on a clean screen (some hosts, like a redirected one, can't clear)
    if ($fancy -and $env:LUPO_FROM_LAUNCHER) {
        try { Clear-Host } catch {}
        try { [Console]::CursorVisible = $false } catch {}
        Write-Host ''
    } else {
        if ($fancy) { try { Clear-Host } catch {} }
        Write-Host ''
        @(
            '\u2577  \u2577 \u2577\u256d\u2500\u256e\u256d\u2500\u256e   \u2577\u256d\u256e\u2577\u256d\u2500\u256e\u2576\u252c\u2574\u256d\u2500\u256e\u2577  \u2577  \u256d\u2500\u2574\u256d\u2500\u256e'
            '\u2502  \u2502 \u2502\u251c\u2500\u256f\u2502 \u2502   \u2502\u2502\u2570\u2524\u2570\u2500\u256e \u2502 \u251c\u2500\u2524\u2502  \u2502  \u251c\u2574 \u251c\u252c\u256f'
            '\u2570\u2500\u2574\u2570\u2500\u256f\u2575  \u2570\u2500\u256f   \u2575\u2575 \u2575\u2570\u2500\u256f \u2575 \u2575 \u2575\u2570\u2500\u2574\u2570\u2500\u2574\u2570\u2500\u2574\u2575\u2570\u2574'
        ) | ForEach-Object {
            Write-Host "  $([regex]::Unescape($_))" -ForegroundColor DarkYellow
            if ($fancy) { Start-Sleep -Milliseconds 50 }
        }
        Write-Host ''
        Write-Host '  bootstrapper by Nam Nguyen' -ForegroundColor DarkGray
        Write-Host ''
        if ($fancy) {
            try { [Console]::CursorVisible = $false } catch {}
            Start-Sleep -Milliseconds 1100
            try { Clear-Host } catch {}
            Write-Host ''
        }
    }

    # One bar for the whole install, with the walking dog and stage heading above it
    $ui = @{ pct = 0; frame = 0; walkAcc = 0; steps = 0; drawn = $false; lastPlain = ''; detail = ''; ground = '--_-__-____----_-___-____' }
    function Advance([int]$n) {
        $ui.walkAcc += $n
        while ($ui.walkAcc -ge 4) {
            $ui.walkAcc -= 4
            $ui.frame = ($ui.frame + 1) % 4
            $ui.steps++
            $ui.ground = $ui.ground.Substring(2) + $ui.ground.Substring(0, 2)
        }
    }
    function Draw([string]$state) {
        if (-not $fancy) {
            if ($state -and $state -ne $ui.lastPlain) {
                Write-Host "  $state"
                $ui.lastPlain = $state
            }
            return
        }
        $filled = [int][Math]::Floor($ui.pct * 32 / 100)
        $width = try { [Math]::Max(45, [Console]::WindowWidth - 1) } catch { 79 }
        $pad = { param([string]$s) if ($s.Length -gt $width) { $s.Substring(0, $width) } else { $s.PadRight($width) } }
        switch ($ui.frame) {
            0 { $t0 = '   _'; $t1 = '  //                ____'; $legs = '  \  /           /   \ ' }
            1 { $t0 = '  _ '; $t1 = '  |/                ____'; $legs = '   ||             | |  ' }
            2 { $t0 = '   _'; $t1 = '  //                ____'; $legs = ' /   \            \  / ' }
            default { $t0 = '  _ '; $t1 = '  |/                ____'; $legs = '  | |             ||   ' }
        }
        $heading = switch -Wildcard ($state) {
            'finding*'     { 'LOOKING FOR LUPO' }
            'looking*'     { 'LOOKING FOR LUPO' }
            'downloading*' { 'DOWNLOADING' }
            'copying*'     { 'DOWNLOADING' }
            'checking*'    { 'CHECKING FILES' }
            'unpacking*'   { 'UNPACKING' }
            'installing*'  { 'INSTALLING' }
            'adding*'      { 'ADDING SHORTCUT' }
            'opening*'     { 'OPENING LUPO' }
            'ready'        { 'READY' }
            default        { 'GETTING READY' }
        }
        if ($ui.drawn) {
            try { [Console]::SetCursorPosition(0, [Math]::Max(0, [Console]::CursorTop - 9)) } catch {}
        }
        $ui.drawn = $true
        $eye = if (($ui.steps % 16) -eq 15) { '-' } else { 'e' }
        Write-Host (& $pad "  $t0") -ForegroundColor White
        Write-Host (& $pad "  $t1") -ForegroundColor White
        Write-Host (& $pad "   //________________( ( $eye\____o") -ForegroundColor White
        Write-Host (& $pad '  (                       ____/') -ForegroundColor White
        Write-Host (& $pad '   \___________________/') -ForegroundColor White
        Write-Host (& $pad "  $legs") -ForegroundColor White
        Write-Host (& $pad "  $($ui.ground)") -ForegroundColor DarkGray
        Write-Host (& $pad '')
        Write-Host "  $icoPrompt " -NoNewline -ForegroundColor White
        Write-Host ($heading.PadRight(16)) -NoNewline -ForegroundColor DarkYellow
        $rightText = $ui.detail.PadLeft(20)
        $restPad = [Math]::Max(0, $width - 40)
        Write-Host ($rightText + (' ' * $restPad)) -ForegroundColor DarkGray
        Write-Host '  ' -NoNewline
        Write-Host ([string][char]0x2588 * $filled) -NoNewline -ForegroundColor DarkYellow
        Write-Host ([string][char]0x2591 * (32 - $filled)) -NoNewline -ForegroundColor DarkGray
        $pctText = ('  {0,3}%' -f $ui.pct) + (' ' * [Math]::Max(0, $width - 40))
        Write-Host $pctText -NoNewline
    }
    function Fill([int]$to, [string]$state) {
        if (-not $fancy) {
            $ui.pct = $to
            Draw $state
            return
        }
        while ($ui.pct -lt $to) {
            $ui.pct = [Math]::Min($to, $ui.pct + 2)
            Advance 1
            Draw $state
            Start-Sleep -Milliseconds 15
        }
        Draw $state
    }

    $repo = 'marcusccp/lupo'
    $tmp = $null
    $state = 'getting ready'

    try {
        $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { 'arm64' }
                elseif ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'AMD64') { 'x64' }
                else { throw "no build for $($env:PROCESSOR_ARCHITECTURE) Windows yet" }
        $rawDir = if ($env:LUPO_DIR) { $env:LUPO_DIR } else { Join-Path $env:LOCALAPPDATA 'Programs\Lupo' }
        $dir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($rawDir).TrimEnd('\', '/')
        if ($dir -match '^[A-Za-z]:$') { $dir += '\' }
        if ([IO.File]::Exists($dir)) { throw "can't install into $dir (not a folder)" }
        $noOpen = $env:LUPO_NO_OPEN -and $env:LUPO_NO_OPEN -notin '0', 'false', 'no'

        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('lupo-install-' + [Guid]::NewGuid().ToString('N'))
        [IO.Directory]::CreateDirectory($tmp) | Out-Null
        $file = "lupo-windows-$arch.zip"
        $zip = Join-Path $tmp $file

        if ($env:LUPO_ARCHIVE) {
            $state = 'copying the local build'
            Draw $state
            Copy-Item -LiteralPath $env:LUPO_ARCHIVE -Destination $zip -Force
            Fill 88 $state
        } else {
            $base = if ($env:LUPO_RELEASE_URL) { $env:LUPO_RELEASE_URL } else { "https://github.com/$repo/releases/latest/download" }
            $state = 'looking for the newest Lupo'
            Draw $state
            $response = [Net.HttpWebRequest]::Create("$base/$file").GetResponse()
            Fill 5 $state

            # The bar follows the bytes received (5% to 84%)
            $state = 'downloading Lupo'
            $total = $response.ContentLength
            $in = $null
            $out = $null
            try {
                $in = $response.GetResponseStream()
                $out = [IO.File]::Create($zip)
                $buffer = New-Object byte[] 65536
                $have = 0
                $clock = [Diagnostics.Stopwatch]::StartNew()
                while (($n = $in.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    $out.Write($buffer, 0, $n)
                    $have += $n
                    if ($total -gt 0 -and $clock.ElapsedMilliseconds -ge 100) {
                        $ui.pct = [int](5 + [Math]::Min(1, $have / $total) * 79)
                        $ui.detail = '{0:N1} / {1:N1} MB' -f ($have / 1MB), ($total / 1MB)
                        Advance 4
                        Draw $state
                        $clock.Restart()
                    }
                }
            } finally {
                if ($out) { $out.Close() }
                if ($in) { $in.Close() }
                $response.Close()
            }
            if ($total -gt 0) { $ui.detail = '{0:N1} / {1:N1} MB' -f ($total / 1MB), ($total / 1MB) }
            Fill 84 $state

            $ui.detail = ''
            $state = 'checking files'
            Draw $state
            $wc = New-Object Net.WebClient
            try { $sums = $wc.DownloadString("$base/SHA256SUMS") } finally { $wc.Dispose() }
            $want = $sums -split "`r?`n" | ForEach-Object {
                if ($_ -match "^([0-9a-fA-F]{64})\s+\*?$([regex]::Escape($file))$") { $Matches[1].ToLower() }
            } | Select-Object -First 1
            if (-not $want) { throw "missing $file in SHA256SUMS" }
            if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLower() -ne $want) {
                throw "SHA-256 mismatch for $file"
            }
            Fill 88 $state
        }

        $state = 'unpacking'
        Draw $state
        $unpack = Join-Path $tmp 'unpack'
        Expand-Archive -LiteralPath $zip -DestinationPath $unpack -Force
        if (-not [IO.File]::Exists((Join-Path $unpack 'lupo.exe'))) {
            throw 'archive missing lupo.exe'
        }
        Fill 91 $state

        $state = 'installing'
        Draw $state
        # Close a running copy in $dir so its file can be replaced
        $prefix = $dir.TrimEnd('\') + '\'
        Get-Process lupo -ErrorAction SilentlyContinue | ForEach-Object {
            $p = try { $_.Path } catch { $null }
            if ($p -and $p.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
                try { $_.WaitForExit(5000) | Out-Null } catch {}
            }
        }

        [IO.Directory]::CreateDirectory($dir) | Out-Null
        $stage = Join-Path $dir '.lupo-update'
        if ([IO.Directory]::Exists($stage)) { Remove-Item -LiteralPath $stage -Recurse -Force }
        [IO.Directory]::CreateDirectory($stage) | Out-Null
        Get-ChildItem -LiteralPath $unpack -Force | ForEach-Object {
            Move-Item -LiteralPath $_.FullName -Destination (Join-Path $stage $_.Name) -Force
        }
        # Lupo isn't code-signed: drop the "downloaded from the internet" mark so SmartScreen
        # doesn't stop it with "Windows protected your PC"
        Get-ChildItem -LiteralPath $stage -Recurse -File | Unblock-File -ErrorAction SilentlyContinue

        $exe = Join-Path $dir 'lupo.exe'
        $old = Join-Path $dir 'lupo.exe.old'
        if ([IO.File]::Exists($old)) { Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue }
        if ([IO.File]::Exists($exe)) { [IO.File]::Move($exe, $old) }
        try {
            Get-ChildItem -LiteralPath $stage -Force | ForEach-Object {
                $target = Join-Path $dir $_.Name
                if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
                Move-Item -LiteralPath $_.FullName -Destination $target -Force
            }
        } catch {
            if ([IO.File]::Exists($old) -and -not [IO.File]::Exists($exe)) { [IO.File]::Move($old, $exe) }
            throw
        } finally {
            if ([IO.File]::Exists($old)) { Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue }
            if ([IO.Directory]::Exists($stage)) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
        }
        Fill 94 $state

        $state = 'adding to the Start menu'
        $link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'Lupo.lnk'))
        $link.TargetPath = $exe
        $link.WorkingDirectory = $dir
        $link.Save()
        Fill 97 $state

        if (-not $noOpen) {
            $state = 'opening Lupo'
            Draw $state
            Start-Process $exe -WorkingDirectory $dir
        }
        Fill 100 'ready'
        # Walk a final moment at 100%, then clear to the resting dog
        if ($fancy) {
            for ($j = 0; $j -lt 6; $j++) {
                Advance 4
                Draw 'ready'
                Start-Sleep -Milliseconds 100
            }
            try { Clear-Host } catch {}
        }
        Write-Host ''
        # Classic VT100 dogs.vt animation once everything is installed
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
            if ($noOpen) {
                Write-Host '  Lupo is ready.'
                Write-Host '  Find it in the Start menu.' -ForegroundColor DarkGray
            } else {
                Write-Host '  Lupo is open.'
                Write-Host '  The first start takes a minute while it gets its dependencies.' -ForegroundColor DarkGray
            }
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
            if ($noOpen) {
                Write-Host '  Lupo is ready.'
                Write-Host '  Find it in the Start menu.' -ForegroundColor DarkGray
            } else {
                Write-Host '  Lupo is open.'
                Write-Host '  The first start takes a minute while it gets its dependencies.' -ForegroundColor DarkGray
            }
            Write-Host ''
        }
    } catch {
        # No "exit": under "irm | iex" that would close your window
        if ($ui.drawn) { Write-Host '' }
        Write-Host ''
        Write-Host "  x couldn't finish: $state" -ForegroundColor Red
        Write-Host "    $($_.Exception.Message)" -ForegroundColor Red
        Write-Host ''
    } finally {
        if ($fancy) { try { [Console]::CursorVisible = $true } catch {} }
        if ($prevEnc) { try { [Console]::OutputEncoding = $prevEnc } catch {} }
        if ($tmp -and [IO.Directory]::Exists($tmp)) {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
        [Net.ServicePointManager]::SecurityProtocol = $prevProto
    }
}
