# Installs the Lupo desktop app on Windows (PowerShell):
#   irm https://raw.githubusercontent.com/commandfn/lupo/main/install.ps1 | iex
# Running it again updates Lupo, then opens it ($env:LUPO_NO_OPEN = 1 doesn't).
# $env:LUPO_DIR overrides where it goes.

# A script block, so "irm | iex" leaves no variables or settings behind in your window
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    # Start on a clean screen (some hosts, like a redirected one, can't clear)
    try { Clear-Host } catch {}
    Write-Host ''
    @'
╷  ╷ ╷╭─╮╭─╮   ╷╭╮╷╭─╮╶┬╴╭─╮╷  ╷  ╭─╴╭─╮
│  │ │├─╯│ │   ││╰┤╰─╮ │ ├─┤│  │  ├╴ ├┬╯
╰─╴╰─╯╵  ╰─╯   ╵╵ ╵╰─╯ ╵ ╵ ╵╰─╴╰─╴╰─╴╵╰╴
'@ -split "`r?`n" | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkYellow; Start-Sleep -Milliseconds 50 }
    Write-Host ''
    Write-Host '  bootstrapper by Nam Nguyen' -ForegroundColor DarkGray
    Write-Host ''

    # One bar for the whole install, with what is happening now next to it
    $ui = @{ pct = 0; tick = 0 }
    function Draw([string]$state) {
        $ui.tick++
        $spin = if ($ui.pct -ge 100) { '*' } else { '|/-\'[$ui.tick % 4] }
        $filled = [int][Math]::Floor($ui.pct * 32 / 100)
        Write-Host "`r  " -NoNewline
        Write-Host ([string][char]0x2588 * $filled) -NoNewline -ForegroundColor DarkYellow
        Write-Host ([string][char]0x2591 * (32 - $filled)) -NoNewline -ForegroundColor DarkGray
        Write-Host (' {0,3}%  {1} {2}' -f $ui.pct, $spin, $state).PadRight(50) -NoNewline
    }
    function Fill([int]$to, [string]$state) {
        while ($ui.pct -lt $to) {
            $ui.pct = [Math]::Min($to, $ui.pct + 2)
            Draw $state
            Start-Sleep -Milliseconds 15
        }
        Draw $state
    }

    $repo = 'commandfn/lupo'
    $dir = if ($env:LUPO_DIR) { $env:LUPO_DIR } else { Join-Path $env:LOCALAPPDATA 'Programs\Lupo' }
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { 'arm64' } else { 'x64' }
    $zip = Join-Path ([IO.Path]::GetTempPath()) "lupo-windows-$arch.zip"
    $state = 'finding the newest Lupo'

    try {
        Draw $state
        $response = [Net.HttpWebRequest]::Create("https://github.com/$repo/releases/latest/download/lupo-windows-$arch.zip").GetResponse()
        Fill 5 $state

        # The bar follows the bytes received (5% to 85%)
        $state = 'downloading Lupo'
        $total = $response.ContentLength
        $in = $response.GetResponseStream()
        $out = [IO.File]::Create($zip)
        try {
            $buffer = New-Object byte[] 65536
            $have = 0
            $clock = [Diagnostics.Stopwatch]::StartNew()
            while (($n = $in.Read($buffer, 0, $buffer.Length)) -gt 0) {
                $out.Write($buffer, 0, $n)
                $have += $n
                if ($total -gt 0 -and $clock.ElapsedMilliseconds -ge 100) {
                    $ui.pct = [int](5 + [Math]::Min(1, $have / $total) * 80)
                    Draw ('downloading Lupo  {0:N1} / {1:N1} MB' -f ($have / 1MB), ($total / 1MB))
                    $clock.Restart()
                }
            }
        } finally {
            $out.Close()
            $response.Close()
        }
        Fill 85 $state

        $state = 'installing'
        Fill 88 $state
        # Close a running copy so its file can be replaced
        Get-Process lupo -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$dir*" } | ForEach-Object { Stop-Process $_ -Force; $_.WaitForExit(5000) | Out-Null }
        New-Item -ItemType Directory -Force $dir | Out-Null
        Expand-Archive -Force $zip $dir
        Remove-Item $zip
        # Lupo isn't code-signed: drop the "downloaded from the internet" mark so SmartScreen
        # doesn't stop it with "Windows protected your PC" (the download itself was checked over HTTPS)
        Get-ChildItem -Recurse -File $dir | Unblock-File
        Fill 94 $state

        $state = 'adding to the Start menu'
        $exe = Join-Path $dir 'lupo.exe'
        $link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'Lupo.lnk'))
        $link.TargetPath = $exe
        $link.WorkingDirectory = $dir
        $link.Save()
        Fill 97 $state

        if (-not $env:LUPO_NO_OPEN) {
            $state = 'opening Lupo'
            Draw $state
            Start-Process $exe -WorkingDirectory $dir
        }
        Fill 100 'ready'
        Write-Host ''
        # A clean screen for the dog: hold the finished bar a moment, then clear it and the logo
        Start-Sleep -Milliseconds 600
        try { Clear-Host } catch {}
        Write-Host ''
        # The dog arrives once everything is installed, as Lupo starts
        @'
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
        if ($env:LUPO_NO_OPEN) {
            Write-Host "  Lupo is ready. Find it in the Start menu."
        } else {
            Write-Host '  Lupo is open. ' -NoNewline
            Write-Host 'The first start takes a minute while it gets its dependencies.' -ForegroundColor DarkGray
            # Close the window, so no prompt line shows under the dog (run from a file, this only ends the script)
            Start-Sleep 5
            exit
        }
        Write-Host ''
    } catch {
        # No "exit": under "irm | iex" that would close your window
        Write-Host ''
        Write-Host "  x couldn't finish: $state" -ForegroundColor Red
        Write-Host "    $($_.Exception.Message)" -ForegroundColor Red
        Write-Host ''
    }
}
