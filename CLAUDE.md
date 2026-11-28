# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Lupo is a self-hosted video/audio downloader: a Flask backend (`app.py`) wrapping the `yt-dlp` CLI, plus one HTML page (`templates/index.html`). The README advertises "no frameworks, no build step" and just two Python deps (Flask, yt-dlp), so keep it that way.

## Commands

```bash
./lupo.sh                      # checks python3/yt-dlp/ffmpeg, creates ./venv, updates yt-dlp, runs app.py on :8899
LUPO_NO_UPDATE=1 ./lupo.sh   # skip the yt-dlp self-update on startup
PORT=9000 HOST=0.0.0.0 python3 app.py   # run directly (defaults: 127.0.0.1:8899)
docker compose up --build        # gunicorn, downloads persisted in the lupo-downloads volume
```

`python3 test_app.py` is a plain-assert self-check for the password gate, file cleanup, and download-option handling; there is no test framework, linter, or build step. For anything else, run the app and use the UI, or hit the API with curl (e.g. `curl -X POST localhost:8899/api/info -H 'Content-Type: application/json' -d '{"url":"..."}'`).

Settings are environment variables, documented in the README's Configuration table (`LUPO_PASSWORD`, `LUPO_MAX_AGE_MINUTES`, `PORT`, `HOST`, `LUPO_NO_UPDATE`).

System dependencies `yt-dlp` and `ffmpeg` must be on PATH; ffmpeg handles mp4 merging and mp3 extraction.

## Architecture

**The backend shells out to the `yt-dlp` binary via `subprocess`.** It does not use the yt-dlp Python API, even though yt-dlp is in `requirements.txt`. On failure, only the last line of stderr is returned as the error.

Request flow, driven by the frontend:
1. `POST /api/playlist`: only called when a pasted URL contains `list=`. Runs `yt-dlp --flat-playlist -J` and the frontend splices the returned entry URLs in place of the playlist URL.
2. `POST /api/info`: runs `yt-dlp --no-playlist -j` (60s timeout). Builds the quality list by keeping the highest-`tbr` video format per height. `parse_ytdlp_json` takes only the first JSON line, because some extractors print several objects even with `--no-playlist`.
3. `POST /api/download`: takes `url`, `format` (`audio` or video), `height`, and `options` (the user's settings). It creates a 10-char `job_id`, stores the job in the in-memory `jobs` dict, and starts a daemon thread running `run_download` (300s timeout). The output is `downloads/<job_id>.<ext>`; the final path comes from yt-dlp's `--print after_move:filepath`, and stray files for that job are deleted afterwards.
4. `GET /api/status/<job_id>`: the frontend polls it every 1s.
5. `GET /api/file/<job_id>`: serves the file with a download name built from the sanitized video title.

Constraints that follow from this design:
- `jobs` lives in process memory. Restarts lose all jobs, and the server must run as a **single process**. That is why the Dockerfile uses gunicorn `-w 1 --threads 4`; adding workers breaks status/file lookups.
- A daemon thread started at import runs `cleanup_old_files()` every 10 minutes. It deletes files older than `LUPO_MAX_AGE_MINUTES` and drops finished jobs whose file is gone.
- When `LUPO_PASSWORD` is set, a `before_request` hook enforces HTTP Basic auth on every route (the password is checked, the username is ignored). The browser's same-origin `fetch` calls resend the credentials, so the frontend needs no auth code.
- The gunicorn `--timeout 600` must stay above the 300s download subprocess timeout.
- Every yt-dlp call puts `--` before the URL, so a pasted value like `--exec ...` can't be read as an option. Keep it there in any new call.
- Download settings are never passed through as strings. `clean_options()` keeps only values found in the `VIDEO_CODECS`/`CONTAINERS`/`AUDIO_FORMATS`/`AUDIO_BITRATES` tables, and `build_command()` turns them into flags. Video uses `-S res:<h>,vcodec:<c>,acodec:<a>`, so resolution outranks codec. `--embed-thumbnail` is skipped for webm/wav because yt-dlp fails the whole download there.

**Frontend** (`templates/index.html`): inline CSS and vanilla JS in a single file. State is the global `cardData` array, and `renderCard(idx)` re-renders one card from it. `currentFormat` holds the auto/video/audio mode (sent as `format`). The settings dialog (native `<dialog>`, opened by the gear in the top bar) edits the `settings` object, which is saved to `localStorage` under `lupo-settings` and sent as `options` with every download. Its keys must match `DEFAULT_OPTIONS` in `app.py`, except `quality`, which only picks the default quality chip on each card. `VERSION` in `app.py` is rendered into the footer and the settings dialog. `friendlyError()` maps raw yt-dlp error substrings to user-facing messages, so if the backend error text changes, check that mapping. Its only external resource is the Google Fonts IBM Plex Mono stylesheet.

## Operational note

When a site (Instagram, Facebook, etc.) stops working, the usual fix is updating yt-dlp, not changing code. Both `lupo.sh` and `docker-entrypoint.sh` update yt-dlp on every start for this reason. In Docker the update goes into `/home/lupo/.local`, which is first on PATH.
