# Interactive menu to install, update or uninstall the Lupo desktop app on Windows:
#   irm https://raw.githubusercontent.com/commandfn/lupo/main/launcher.ps1 | iex

& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $prevProto = [Net.ServicePointManager]::SecurityProtocol
    [Net.ServicePointManager]::SecurityProtocol = $prevProto -bor [Net.SecurityProtocolType]::Tls12

    $repo = 'commandfn/lupo'
    $url = "https://github.com/$repo"
    $noColor = [bool]$env:NO_COLOR

    $fancy = $false
    try {
        if (-not [Console]::IsOutputRedirected -and -not [Console]::IsInputRedirected -and [Console]::WindowWidth -ge 62) {
            $null = [Console]::CursorTop
            $fancy = $true
        }
    } catch {}

    $prevEnc = try { [Console]::OutputEncoding } catch { $null }
    if ($fancy) { try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {} }

    function Write-Ui([string]$text, [string]$color = '', [switch]$NoNewline) {
        $p = @{ Object = $text; NoNewline = [bool]$NoNewline }
        if (-not $noColor -and $color) { $p.ForegroundColor = $color }
        Write-Host @p
    }

    function Test-NerdFont {
        if (-not $fancy) { return $false }
        switch -Regex ("$($env:LUPO_NERD_FONT)") {
            '^(0|false|no)$'  { return $false }
            '^(1|true|yes)$'  { return $true }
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

    function Get-InstalledVersion {
        if ($env:LUPO_INSTALLED_VERSION) { return $env:LUPO_INSTALLED_VERSION }
        $candidates = @()
        if ($env:LUPO_DIR) { $candidates += (Join-Path $env:LUPO_DIR 'lupo.exe') }
        $candidates += (Join-Path $env:LOCALAPPDATA 'Programs\Lupo\lupo.exe')
        $candidates += (Join-Path $env:ProgramFiles 'Lupo\lupo.exe')
        foreach ($exe in $candidates) {
            if ($exe -and [IO.File]::Exists($exe)) {
                $v = try { (& $exe --version 2>$null | Select-Object -First 1).Trim() } catch { $null }
                if ($v) { return $v }
            }
        }
        return $null
    }

    function Get-LatestVersion {
        if ($env:LUPO_LATEST_VERSION) { return $env:LUPO_LATEST_VERSION }
        try {
            $req = [Net.HttpWebRequest]::Create("$url/releases/latest")
            $req.Method = 'HEAD'
            $req.Timeout = 3000
            $res = $req.GetResponse()
            try {
                if ($res.ResponseUri.AbsoluteUri -match '/tag/desktop-v(\d+\.\d+\.\d+)$') {
                    return $Matches[1]
                }
            } finally {
                $res.Close()
            }
        } catch {}
        return $null
    }

    function Test-Newer([string]$a, [string]$b) {
        if (-not $a -or -not $b) { return $false }
        if ($a -notmatch '^\d+\.\d+\.\d+$' -or $b -notmatch '^\d+\.\d+\.\d+$') { return $false }
        return ([version]$a -gt [version]$b)
    }

    $nerd = Test-NerdFont
    $icoPtr = if ($nerd) { [string][char]0xf054 } else { [string][char]0x25b8 }
    $icoDl  = if ($nerd) { [string][char]0xf019 } else { '' }
    $icoUp  = if ($nerd) { [string][char]0xf0aa } else { '' }
    $icoRm  = if ($nerd) { [string][char]0xf1f8 } else { '' }
    $icoGh  = if ($nerd) { "$([char]0xf09b) " } else { '' }

    $installed = Get-InstalledVersion
    $latest = Get-LatestVersion
    $hasUpdate = Test-Newer $latest $installed
    $sel = 1
    $note = ''

    if ($hasUpdate) {
        $lbl1 = '1. Update'; $ico1 = $icoUp; $desc1 = "Upgrade Lupo $installed -> $latest"
    } else {
        $lbl1 = '1. Install'; $ico1 = $icoDl; $desc1 = 'Get or update Lupo'
    }
    $lbl2 = '2. Uninstall'; $ico2 = $icoRm; $desc2 = 'Remove Lupo completely'

    $lbl1Pad = $lbl1.PadRight(16)
    $lbl2Pad = $lbl2.PadRight(16)
    $desc1Pad = $desc1.PadRight(36)
    $desc2Pad = $desc2.PadRight(36)

    $logo0 = [regex]::Unescape('\u2577  \u2577 \u2577\u256d\u2500\u256e\u256d\u2500\u256e')
    $logo1 = [regex]::Unescape('\u2502  \u2502 \u2502\u251c\u2500\u256f\u2502 \u2502')
    $logo2 = [regex]::Unescape('\u2570\u2500\u2574\u2570\u2500\u256f\u2575  \u2570\u2500\u256f')
    $boxTop = [regex]::Unescape('\u256d' + ('\u2500' * 56) + '\u256e')
    $boxBot = [regex]::Unescape('\u2570' + ('\u2500' * 56) + '\u256f')
    $bar = [string][char]0x2502
    $arrows = [regex]::Unescape('\u2191\u2193')

    function Render {
        $width = if ($fancy) { try { [Math]::Max(62, [Console]::WindowWidth - 1) } catch { 79 } } else { 79 }
        $pad = { param([string]$s) if ($fancy) { $s.PadRight($width) } else { $s } }
        if ($fancy) { try { [Console]::SetCursorPosition(0, 0) } catch {} }

        Write-Host (& $pad '')
        Write-Ui (& $pad "  $logo0") 'DarkYellow'
        Write-Ui "  $logo1" 'DarkYellow' -NoNewline
        Write-Ui (& $pad '   Paste a link, get the file, move on.')
        Write-Ui "  $logo2" 'DarkYellow' -NoNewline
        Write-Ui (& $pad "   $icoGh$url") 'DarkGray'
        Write-Host (& $pad '')

        if ($hasUpdate) {
            Write-Ui "  Update $latest available: " 'White' -NoNewline
            Write-Ui (& $pad 'open Lupo to update, or pick 1') 'DarkYellow'
            Write-Host (& $pad '')
        } elseif ($note) {
            Write-Ui (& $pad "  $note") 'DarkGray'
            Write-Host (& $pad '')
        }

        Write-Ui (& $pad "  $boxTop") 'DarkGray'
        foreach ($row in @(
            @{ idx = 1; ico = $ico1; rawLbl = $lbl1; rawDesc = $desc1; lbl = $lbl1Pad; desc = $desc1Pad },
            @{ idx = 2; ico = $ico2; rawLbl = $lbl2; rawDesc = $desc2; lbl = $lbl2Pad; desc = $desc2Pad }
        )) {
            $active = ($sel -eq $row.idx)
            if ($fancy -and $nerd) {
                $rowTop = [Console]::CursorTop
                Write-Ui ('  ' + $bar + (' ' * 56) + $bar) 'DarkGray' -NoNewline
                Write-Host (' ' * [Math]::Max(0, $width - 60)) -NoNewline
                if ($active) {
                    [Console]::SetCursorPosition(5, $rowTop); Write-Ui $icoPtr 'DarkYellow' -NoNewline
                    [Console]::SetCursorPosition(8, $rowTop); Write-Ui $row.ico 'DarkYellow' -NoNewline
                    [Console]::SetCursorPosition(11, $rowTop); Write-Ui $row.rawLbl 'DarkYellow' -NoNewline
                    [Console]::SetCursorPosition(27, $rowTop); Write-Ui $row.rawDesc -NoNewline
                } else {
                    [Console]::SetCursorPosition(8, $rowTop); Write-Ui $row.ico 'DarkGray' -NoNewline
                    [Console]::SetCursorPosition(11, $rowTop); Write-Ui $row.rawLbl -NoNewline
                    [Console]::SetCursorPosition(27, $rowTop); Write-Ui $row.rawDesc 'DarkGray' -NoNewline
                }
                [Console]::SetCursorPosition(59, $rowTop); Write-Ui $bar 'DarkGray'
            } else {
                Write-Ui "  $bar  " 'DarkGray' -NoNewline
                if ($active) {
                    Write-Ui "$icoPtr " 'DarkYellow' -NoNewline
                    Write-Ui $row.lbl 'DarkYellow' -NoNewline
                    Write-Ui $row.desc -NoNewline
                } else {
                    Write-Ui "  $($row.lbl)$($row.desc)" 'DarkGray' -NoNewline
                }
                if ($fancy) {
                    Write-Ui $bar 'DarkGray' -NoNewline
                    Write-Host (' ' * [Math]::Max(0, $width - 60))
                } else {
                    Write-Ui $bar 'DarkGray'
                }
            }
        }
        Write-Ui (& $pad "  $boxBot") 'DarkGray'
        Write-Host (& $pad '')
        if ($fancy) {
            Write-Ui "  $arrows" -NoNewline
            Write-Ui "  $bar  " 'DarkGray' -NoNewline
            Write-Ui '1-2' -NoNewline
            Write-Ui "  $bar  " 'DarkGray' -NoNewline
            Write-Ui 'Enter' -NoNewline
            Write-Ui "  $bar  " 'DarkGray' -NoNewline
            Write-Ui 'G' -NoNewline
            Write-Ui ' GitHub' 'DarkGray' -NoNewline
            Write-Ui "  $bar  " 'DarkGray' -NoNewline
            Write-Ui 'V' -NoNewline
            Write-Ui ' Version' 'DarkGray' -NoNewline
            Write-Ui "  $bar  " 'DarkGray' -NoNewline
            Write-Ui 'Q' -NoNewline
            Write-Ui (& $pad ' Quit') 'DarkGray'
            Write-Host (& $pad '')
            Write-Host (& $pad '')
        }
    }

    try {
        if ($fancy) {
            try { Clear-Host } catch {}
            try { [Console]::CursorVisible = $false } catch {}
            while ($true) {
                Render
                $key = [Console]::ReadKey($true)
                switch ($key.Key) {
                    'D1'      { $sel = 1; break }
                    'NumPad1' { $sel = 1; break }
                    'D2'      { $sel = 2; break }
                    'NumPad2' { $sel = 2; break }
                    'Enter'   { break }
                    'Q'       { $sel = 0; break }
                    'Escape'  { $sel = 0; break }
                    'UpArrow'   { $sel = 3 - $sel }
                    'DownArrow' { $sel = 3 - $sel }
                    'K'       { $sel = 3 - $sel }
                    'J'       { $sel = 3 - $sel }
                    'W'       { $sel = 3 - $sel }
                    'S'       { $sel = 3 - $sel }
                    'G'       {
                        try { Start-Process $url } catch {}
                        $note = "Opened $url"
                    }
                    'V'       {
                        if ($note -like 'Installed:*') {
                            $note = ''
                        } else {
                            $instText = if ($installed) { $installed } else { 'not installed' }
                            $latText = if ($latest) { $latest } else { 'unknown' }
                            $note = "Installed: $instText  |  Latest: $latText"
                        }
                    }
                }
                if ($key.Key -in 'D1', 'NumPad1', 'D2', 'NumPad2', 'Enter', 'Q', 'Escape') { break }
            }
        } else {
            Render
            Write-Host '  Choose [1/2/q]: ' -NoNewline
            $choice = [Console]::In.ReadLine()
            $sel = switch ($choice) {
                '1' { 1 }
                '2' { 2 }
                default { 0 }
            }
        }

        if ($sel -eq 0) {
            if ($fancy) { Write-Host '' }
            return
        }

        if ($fancy) { try { [Console]::CursorVisible = $true } catch {} }
        $target = if ($sel -eq 1) { 'install.ps1' } else { 'uninstall.ps1' }
        $hadLauncher = Test-Path Env:LUPO_FROM_LAUNCHER
        $hadNerd = Test-Path Env:LUPO_NERD_FONT
        $env:LUPO_FROM_LAUNCHER = '1'
        $env:LUPO_NERD_FONT = if ($nerd) { '1' } else { '0' }
        try {
            if ($PSScriptRoot -and -not $env:LUPO_REMOTE_SCRIPTS -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot $target))) {
                & (Join-Path $PSScriptRoot $target)
            } else {
                Invoke-RestMethod "https://raw.githubusercontent.com/$repo/main/$target" | Invoke-Expression
            }
        } finally {
            if (-not $hadLauncher) { Remove-Item Env:LUPO_FROM_LAUNCHER -ErrorAction SilentlyContinue }
            if (-not $hadNerd) { Remove-Item Env:LUPO_NERD_FONT -ErrorAction SilentlyContinue }
        }
    } finally {
        if ($fancy) { try { [Console]::CursorVisible = $true } catch {} }
        if ($prevEnc) { try { [Console]::OutputEncoding = $prevEnc } catch {} }
        [Net.ServicePointManager]::SecurityProtocol = $prevProto
    }
}
