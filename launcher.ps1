# Interactive menu to install, update or uninstall the Lupo desktop app on Windows:
#   irm https://raw.githubusercontent.com/commandfn/lupo/main/launcher.ps1 | iex

& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $prevProto = [Net.ServicePointManager]::SecurityProtocol
    [Net.ServicePointManager]::SecurityProtocol = $prevProto -bor [Net.SecurityProtocolType]::Tls12

    $repo = 'commandfn/lupo'
    $url = "https://github.com/$repo"

    $fancy = $false
    try {
        if (-not [Console]::IsOutputRedirected -and -not [Console]::IsInputRedirected -and [Console]::WindowWidth -ge 55) {
            $null = [Console]::CursorTop
            $fancy = $true
        }
    } catch {}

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

    $installed = Get-InstalledVersion
    $latest = Get-LatestVersion
    $hasUpdate = Test-Newer $latest $installed
    $sel = 1
    $note = ''

    $logo0 = [regex]::Unescape('\u2577  \u2577 \u2577\u256d\u2500\u256e\u256d\u2500\u256e')
    $logo1 = [regex]::Unescape('\u2502  \u2502 \u2502\u251c\u2500\u256f\u2502 \u2502')
    $logo2 = [regex]::Unescape('\u2570\u2500\u2574\u2570\u2500\u256f\u2575  \u2570\u2500\u256f')
    $boxTop = [regex]::Unescape('\u256d' + ('\u2500' * 49) + '\u256e')
    $boxBot = [regex]::Unescape('\u2570' + ('\u2500' * 49) + '\u256f')
    $bar = [string][char]0x2502
    $ptr = [string][char]0x25b8
    $arrows = [regex]::Unescape('\u2191\u2193')

    function Render {
        $width = if ($fancy) { try { [Math]::Max(55, [Console]::WindowWidth - 1) } catch { 79 } } else { 79 }
        $pad = { param([string]$s) if ($fancy) { $s.PadRight($width) } else { $s } }
        if ($fancy) { try { [Console]::SetCursorPosition(0, 0) } catch {} }

        Write-Host (& $pad '')
        Write-Host (& $pad "  $logo0") -ForegroundColor DarkYellow
        Write-Host "  $logo1" -NoNewline -ForegroundColor DarkYellow
        Write-Host (& $pad '   Paste a link, get the file, move on.')
        Write-Host "  $logo2" -NoNewline -ForegroundColor DarkYellow
        Write-Host (& $pad "   $url") -ForegroundColor DarkGray
        Write-Host (& $pad '')

        if ($hasUpdate) {
            Write-Host "  Update $latest available " -NoNewline -ForegroundColor White
            Write-Host "(you have $installed): " -NoNewline -ForegroundColor DarkGray
            Write-Host 'open Lupo to update, or pick Install' -ForegroundColor DarkYellow
            Write-Host (& $pad '')
        } elseif ($note) {
            Write-Host (& $pad "  $note") -ForegroundColor DarkGray
            Write-Host (& $pad '')
        }

        Write-Host (& $pad "  $boxTop")
        if ($sel -eq 1) {
            Write-Host "  $bar  $ptr " -NoNewline -ForegroundColor DarkYellow
            Write-Host '1. Install' -NoNewline -ForegroundColor DarkYellow
            Write-Host '     Get or update Lupo            ' -NoNewline
            Write-Host (& $pad $bar)
            Write-Host "  $bar    " -NoNewline
            Write-Host '2. Uninstall   Remove Lupo completely        ' -NoNewline -ForegroundColor DarkGray
            Write-Host (& $pad $bar)
        } else {
            Write-Host "  $bar    " -NoNewline
            Write-Host '1. Install     Get or update Lupo            ' -NoNewline -ForegroundColor DarkGray
            Write-Host (& $pad $bar)
            Write-Host "  $bar  $ptr " -NoNewline -ForegroundColor DarkYellow
            Write-Host '2. Uninstall' -NoNewline -ForegroundColor DarkYellow
            Write-Host '   Remove Lupo completely        ' -NoNewline
            Write-Host (& $pad $bar)
        }
        Write-Host (& $pad "  $boxBot")
        Write-Host (& $pad '')
        if ($fancy) {
            Write-Host (& $pad "  $arrows  |  1-2  |  Enter  |  G GitHub  |  V Version  |  Q Quit") -ForegroundColor DarkGray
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
                    'G'       {
                        try { Start-Process $url } catch {}
                        $note = "Opened $url"
                    }
                    'V'       {
                        $instText = if ($installed) { $installed } else { 'not installed' }
                        $latText = if ($latest) { $latest } else { 'unknown' }
                        $note = "Installed: $instText  |  Latest: $latText"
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
        if ($PSScriptRoot -and -not $env:LUPO_REMOTE_SCRIPTS -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot $target))) {
            & (Join-Path $PSScriptRoot $target)
        } else {
            Invoke-RestMethod "https://raw.githubusercontent.com/$repo/main/$target" | Invoke-Expression
        }
    } finally {
        if ($fancy) { try { [Console]::CursorVisible = $true } catch {} }
        [Net.ServicePointManager]::SecurityProtocol = $prevProto
    }
}
