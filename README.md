# Lupo

A self-hosted, open-source video and audio downloader with a clean web UI. Paste links from YouTube, TikTok, Instagram, Twitter/X, and 1000+ other sites — download as MP4 or MP3.

![Python](https://img.shields.io/badge/python-3.8+-blue)
![License](https://img.shields.io/badge/license-MIT-green)

https://github.com/user-attachments/assets/419d3e50-c933-444b-8cab-a9724986ba05

![Lupo MP3 Mode](assets/preview-mp3.png)

## Features

- Download videos from 1000+ supported sites (via [yt-dlp](https://github.com/yt-dlp/yt-dlp))
- MP4 video or MP3 audio extraction
- Quality/resolution picker
- Settings for codec (h264, h265, av1, vp9), container, audio format and bitrate, loudness normalization, subtitle language, SponsorBlock (mark or remove), chapters, metadata and cover art, file names, and a light, dark or auto theme
- Bulk downloads: paste up to 50 links, one per line, fetched 3 at a time, then "download all"
- Automatic URL deduplication
- Clean, responsive UI — no frameworks, no build step
- Single Python file backend

## Desktop App

A native app for macOS, Linux and Windows. It needs nothing else installed: on first start it downloads its own yt-dlp, ffmpeg and Deno, and keeps yt-dlp up to date.

macOS and Linux:

```bash
curl -fsSL https://raw.githubusercontent.com/commandfn/lupo/main/install.sh | sh
```

Windows (PowerShell):

```powershell
irm https://raw.githubusercontent.com/commandfn/lupo/main/install.ps1 | iex
```

Run the same command again to update. Builds are on the [releases page](https://github.com/commandfn/lupo/releases). Linux builds are x86_64 and use X11 (Wayland desktops run them through XWayland).

## Quick Start (web app)

```bash
brew install yt-dlp ffmpeg    # or apt install ffmpeg && pip install yt-dlp
cd lupo                       # the folder with this repo
./lupo.sh
```

Open **http://localhost:8899**.

Or with Docker:

```bash
docker build -t lupo . && docker run -p 8899:8899 lupo
```

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `LUPO_MAX_DOWNLOADS` | `2` | How many downloads run at once; extra ones wait their turn. |
| `LUPO_MAX_AGE_MINUTES` | `60` | Downloaded files older than this are deleted (checked every 10 minutes). |
| `PORT` / `HOST` | `8899` / `127.0.0.1` | Where the server listens. Docker always binds `0.0.0.0`. |
| `LUPO_NO_UPDATE` | unset | Skip the yt-dlp update on startup. |

## Usage

1. Paste one or more video URLs into the input box
2. Choose **MP4** (video) or **MP3** (audio)
3. Click **Fetch** to load video info and thumbnails
4. Select quality/resolution if available
5. Click **Download** on individual videos, or **Download All**

## Supported Sites

Anything [yt-dlp supports](https://github.com/yt-dlp/yt-dlp/blob/master/supportedsites.md), including:

YouTube, TikTok, Instagram, Twitter/X, Reddit, Facebook, Vimeo, Twitch, Dailymotion, SoundCloud, Loom, Streamable, Pinterest, Tumblr, Threads, LinkedIn, and many more.

## Stack

- **Backend:** Python + Flask (single file)
- **Frontend:** Vanilla HTML/CSS/JS (single file, no build step)
- **Download engine:** [yt-dlp](https://github.com/yt-dlp/yt-dlp) + [ffmpeg](https://ffmpeg.org/)
- **Dependencies:** 2 (Flask, yt-dlp)

## Disclaimer

This tool is intended for personal use only. Please respect copyright laws and the terms of service of the platforms you download from. The developers are not responsible for any misuse of this tool.

## License

[MIT](LICENSE)
