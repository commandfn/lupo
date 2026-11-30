<p align="center"><img src="desktop/packaging/icon-256.png" width="128" alt=""></p>

<h1 align="center">Lupo</h1>

<p align="center">Download videos and music from YouTube, TikTok, Instagram and many other sites.<br>Free and open source.</p>

## Get the app

Pick your computer, download, open.

| macOS | Windows | Linux |
|---|---|---|
| [Mac (ARM64)](https://github.com/commandfn/lupo/releases/latest/download/lupo-macos-arm64.dmg) | [Windows (x64) (System)](https://github.com/commandfn/lupo/releases/latest/download/lupo-windows-x64-setup.exe) | [.deb (ARM64)](https://github.com/commandfn/lupo/releases/latest/download/lupo-linux-arm64.deb) |
| [Mac (x64)](https://github.com/commandfn/lupo/releases/latest/download/lupo-macos-x64.dmg) | [Windows (x64) (User)](https://github.com/commandfn/lupo/releases/latest/download/lupo-windows-x64-user-setup.exe) | [.deb (x64)](https://github.com/commandfn/lupo/releases/latest/download/lupo-linux-x64.deb) |
| [Mac Universal](https://github.com/commandfn/lupo/releases/latest/download/lupo-macos-universal.dmg) | [Windows (ARM64) (System)](https://github.com/commandfn/lupo/releases/latest/download/lupo-windows-arm64-setup.exe) | [RPM (ARM64)](https://github.com/commandfn/lupo/releases/latest/download/lupo-linux-arm64.rpm) |
|  | [Windows (ARM64) (User)](https://github.com/commandfn/lupo/releases/latest/download/lupo-windows-arm64-user-setup.exe) | [RPM (x64)](https://github.com/commandfn/lupo/releases/latest/download/lupo-linux-x64.rpm) |
|  |  | [AppImage (ARM64)](https://github.com/commandfn/lupo/releases/latest/download/lupo-linux-arm64.AppImage) |
|  |  | [AppImage (x64)](https://github.com/commandfn/lupo/releases/latest/download/lupo-linux-x64.AppImage) |

Not sure? Mac: **Mac Universal**. Windows: **Windows (x64) (User)**.

The app is new, so your computer may warn you the first time:

- **Mac:** System Settings → Privacy & Security → Open Anyway
- **Windows:** More info → Run anyway

The one-command install below skips this warning.

The first start takes a minute while Lupo gets its dependencies. After that, Lupo updates itself when it opens. It speaks English, Español, Tiếng Việt, 日本語, Deutsch, 中文 and Русский (settings → general).

### Or install with one command

Mac and Linux:

```bash
curl -fsSL https://raw.githubusercontent.com/commandfn/lupo/main/install.sh | sh
```

Windows (PowerShell):

```powershell
irm https://raw.githubusercontent.com/commandfn/lupo/main/install.ps1 | iex
```

Running it again installs the newest version.

### Uninstall

Removes Lupo and everything it left behind (settings, dependencies, shortcuts, and on Windows its registry entries). Your downloaded videos and music stay.

```bash
curl -fsSL https://raw.githubusercontent.com/commandfn/lupo/main/uninstall.sh | sh
```

```powershell
irm https://raw.githubusercontent.com/commandfn/lupo/main/uninstall.ps1 | iex
```

## Run the website yourself

With Docker:

```bash
docker compose up --build
```

Or with Python (needs `yt-dlp` and `ffmpeg`):

```bash
./lupo.sh
```

Then open http://localhost:8899.

| Setting | Default | What it does |
|---|---|---|
| `PORT` / `HOST` | `8899` / `127.0.0.1` | Where the server listens |
| `LUPO_MAX_DOWNLOADS` | `2` | Downloads that run at once |
| `LUPO_MAX_AGE_MINUTES` | `60` | Delete downloaded files after this long |
| `LUPO_NO_UPDATE` | unset | Don't update yt-dlp on start |

## Please note

For personal use. Respect copyright and the rules of the sites you download from.

[MIT license](LICENSE) · Built on [yt-dlp](https://github.com/yt-dlp/yt-dlp) and [ffmpeg](https://ffmpeg.org/)
