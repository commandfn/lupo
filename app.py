import os
import time
import uuid
import glob
import json
import shutil
import socket
import tempfile
import ipaddress
import subprocess
import threading
from urllib.parse import urlparse
from flask import Flask, request, jsonify, send_file, render_template

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 64 * 1024  # requests are a link and a few settings
DOWNLOAD_DIR = os.path.join(os.path.dirname(__file__), "downloads")
os.makedirs(DOWNLOAD_DIR, exist_ok=True)

VERSION = "1.0.0"
MAX_AGE = int(os.environ.get("LUPO_MAX_AGE_MINUTES", 60)) * 60

# Each download runs yt-dlp + ffmpeg; extra requests wait their turn instead of exhausting the server
DOWNLOAD_SLOTS = threading.BoundedSemaphore(int(os.environ.get("LUPO_MAX_DOWNLOADS", 2)))
MAX_PLAYLIST_ITEMS = 50
MAX_WAITING = 20  # downloads running or queued; past this, new ones are turned away

CSP = "; ".join([
    "default-src 'self'",
    "script-src 'self' 'unsafe-inline'",
    "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com",
    "font-src https://fonts.gstatic.com",
    "img-src 'self' https: data:",
    "connect-src 'self'",
    "frame-ancestors 'none'",
    "base-uri 'none'",
    "form-action 'self'",
])


@app.after_request
def security_headers(response):
    response.headers["Content-Security-Policy"] = CSP
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "no-referrer"
    if os.environ.get("RENDER"):
        response.headers["Strict-Transport-Security"] = "max-age=31536000"
    return response


def is_public_url(url):
    """Only http(s) links to public addresses, so nobody can point yt-dlp at this
    server's own network (localhost, cloud metadata, private IPs)."""
    # ponytail: checks the first hop only; redirects and DNS rebinding can still reach private hosts
    try:
        if len(url) > 2048:
            return False
        parts = urlparse(url)
        if parts.scheme not in ("http", "https") or not parts.hostname:
            return False
        ips = [ipaddress.ip_address(a[4][0].split("%")[0]) for a in socket.getaddrinfo(parts.hostname, None)]
        return bool(ips) and all(ip.is_global and not ip.is_multicast for ip in ips)
    except (ValueError, OSError):
        return False


BAD_URL = {"error": "Only public http or https links are supported"}

# Optional browser cookies (Netscape cookies.txt) so YouTube treats the server like a
# signed-in browser. On Render, add it as a Secret File named cookies.txt. yt-dlp writes
# cookies back after each run, and secret files are read-only, so it works on a copy.
COOKIES_SOURCE = os.environ.get("LUPO_COOKIES_FILE", "/etc/secrets/cookies.txt")
COOKIES_FILE = None
if os.path.isfile(COOKIES_SOURCE):
    # mkstemp: a new file only this user can read, not a fixed name in the shared temp folder
    fd, COOKIES_FILE = tempfile.mkstemp(prefix="lupo-cookies-", suffix=".txt")
    with os.fdopen(fd, "wb") as out, open(COOKIES_SOURCE, "rb") as src:
        shutil.copyfileobj(src, out)


def ytdlp(*args):
    return ["yt-dlp", *(["--cookies", COOKIES_FILE] if COOKIES_FILE else []), *args]


def ytdlp_error(result, url):
    """Log yt-dlp's full stderr for the server logs, return its last line for the user."""
    stderr = result.stderr.strip()
    print(f"yt-dlp failed for {url}:\n{stderr[-2000:]}", flush=True)
    return stderr.split("\n")[-1] if stderr else "yt-dlp failed without an error message"

def read_request():
    """The JSON body as a dict and its url as a string, whatever the client sent."""
    data = request.get_json(silent=True)
    data = data if isinstance(data, dict) else {}
    url = data.get("url")
    return data, url.strip() if isinstance(url, str) else ""


def failed(what, e):
    """Log an unexpected error and give the user a plain message without server details."""
    print(f"{what}: {e!r}", flush=True)
    return what


jobs = {}


def cleanup_old_files():
    """Delete downloads older than MAX_AGE and forget their jobs."""
    cutoff = time.time() - MAX_AGE
    for path in glob.glob(os.path.join(DOWNLOAD_DIR, "*")):
        try:
            if os.path.getmtime(path) < cutoff:
                os.remove(path)
        except OSError:
            pass
    for job_id, job in list(jobs.items()):
        if job["status"] != "downloading" and not os.path.exists(job.get("file", "")):
            jobs.pop(job_id, None)


def cleanup_loop():
    while True:
        cleanup_old_files()
        time.sleep(600)


threading.Thread(target=cleanup_loop, daemon=True).start()


def parse_ytdlp_json(stdout):
    """Parse yt-dlp JSON output.

    With ``-j`` yt-dlp prints one JSON object per line. Some extractors
    emit multiple videos even with ``--no-playlist``, so stdout contains
    several objects and a plain ``json.loads`` raises "Extra data".
    Return the first valid object.
    """
    for line in stdout.splitlines():
        line = line.strip()
        if not line:
            continue
        return json.loads(line)
    raise ValueError("yt-dlp returned no data")


# Settings from the browser are only ever looked up in these tables, never
# passed to yt-dlp as raw strings. Codec -> (yt-dlp sort key, audio codec, auto container).
VIDEO_CODECS = {
    "h264": ("h264", "aac", "mp4/mkv"),
    "h265": ("h265", "aac", "mp4/mkv"),
    "av1": ("av01", "opus", "webm/mkv"),
    "vp9": ("vp9", "opus", "webm/mkv"),
}
CONTAINERS = {"mp4": "mp4/mkv", "webm": "webm/mkv", "mkv": "mkv"}
# "ogg" is Vorbis, "alac" is Apple Lossless in .m4a
AUDIO_FORMATS = {"mp3", "m4a", "opus", "ogg", "flac", "alac", "wav", "aiff", "wavpack", "best"}
# yt-dlp can't write these: it saves lossless FLAC, then ffmpeg converts it. Format -> (extension, encoder).
# yt-dlp lists ALAC but drops its own "-acodec alac" and writes AAC.
CONVERTED = {"alac": ("m4a", "alac"), "wavpack": ("wv", "wavpack"), "aiff": ("aiff", "pcm_s16be")}
# Video "containers" that aren't one: a silent 480 px clip, or the subtitles alone
# At most 480 px wide (never scaled up), 12 fps, with a palette from the clip itself. The quotes keep the
# comma in min() inside the scale filter (yt-dlp splits these args like a shell).
GIF = "VideoConvertor:-an -vf \"fps=12,scale='min(480,iw)':-2:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle\""
# Exact track names for an .srt download: "en.*" also matches YouTube's machine translations ("en-de")
REGIONAL_SUBS = {"en": ["en-US", "en-GB"], "es": ["es-419", "es-ES"], "pt": ["pt-BR", "pt-PT"], "zh": ["zh-Hans", "zh-Hant", "zh-CN", "zh-TW"]}
AUDIO_BITRATES = {"320", "256", "192", "128", "96"}
# Thumbnails can't be embedded into these, and yt-dlp fails the whole download if asked to.
# Converted files (CONVERTED) keep the tags but lose chapters and cover art too
NO_THUMBNAIL = {"wav", "webm", "alac", "aiff", "wavpack"}
NO_CHAPTERS = {"wav", "alac", "aiff", "wavpack"}
SPONSORBLOCK = {"off", "mark", "remove"}
SPONSOR_CATEGORIES = "sponsor,selfpromo,interaction"
FILENAME_STYLES = {"title", "uploader"}
# "none", "all", or a language code; yt-dlp gets "<code>.*" so en also matches en-US, en-GB
SUBTITLE_LANGS = {"none", "all", "en", "vi", "es", "fr", "de", "pt", "ru", "ja", "ko", "zh", "id", "th", "hi", "ar"}
# Single-pass EBU R128 loudness to streaming level (-14 LUFS)
LOUDNORM = "ExtractAudio:-af loudnorm=I=-14:TP=-1.5:LRA=11"

DEFAULT_OPTIONS = {
    "codec": "h264",
    "container": "auto",
    "audio_format": "mp3",
    "audio_bitrate": "192",
    "embed_metadata": True,
    "embed_thumbnail": False,
    "subtitles": "none",
    "embed_chapters": True,
    "sponsorblock": "off",
    "filename": "title",
    "loudnorm": False,
}


def clean_options(raw):
    """Keep only known settings with allowed values; fall back to defaults."""
    raw = raw if isinstance(raw, dict) else {}
    opts = dict(DEFAULT_OPTIONS)
    allowed = {
        "codec": VIDEO_CODECS,
        "container": {"auto", "gif", "srt", *CONTAINERS},
        "audio_format": AUDIO_FORMATS,
        "audio_bitrate": AUDIO_BITRATES,
        "sponsorblock": SPONSORBLOCK,
        "filename": FILENAME_STYLES,
        "subtitles": SUBTITLE_LANGS,
    }
    for key, values in allowed.items():
        # Strings only: a list or object from the request isn't hashable and would raise
        if isinstance(raw.get(key), str) and raw[key] in values:
            opts[key] = raw[key]
    for key in ("embed_metadata", "embed_thumbnail", "embed_chapters", "loudnorm"):
        if isinstance(raw.get(key), bool):
            opts[key] = raw[key]
    # Pages cached from before these were on/off switches
    if raw.get("sponsorblock") is True:
        opts["sponsorblock"] = "remove"
    if raw.get("embed_subs") is True and "subtitles" not in raw:
        opts["subtitles"] = "all"
    return opts


def build_command(url, out_template, audio, height, opts):
    cmd = ytdlp("--no-playlist", "-o", out_template, "--print", "after_move:filepath")

    if audio:
        cmd += ["-x"]
        if opts["audio_format"] != "best":
            target = {"ogg": "vorbis"}.get(opts["audio_format"], "flac" if opts["audio_format"] in CONVERTED else opts["audio_format"])
            cmd += ["--audio-format", target, "--audio-quality", opts["audio_bitrate"] + "K"]
            # "best" copies the stream as-is, and ffmpeg can't filter a copied stream
            if opts["loudnorm"]:
                cmd += ["--postprocessor-args", LOUDNORM]
        final_ext = opts["audio_format"]
    elif opts["container"] == "srt":
        final_ext = "srt"
        cmd += ["--skip-download", "--write-subs", "--convert-subs", "srt", "--sub-langs"]
        if opts["subtitles"] == "all":
            cmd += ["all,-live_chat"]  # the uploader's tracks only; YouTube's captions are 100+ files
        else:
            code = "en" if opts["subtitles"] == "none" else opts["subtitles"]
            cmd += [",".join([code, code + "-orig", *REGIONAL_SUBS.get(code, [])]), "--write-auto-subs"]
    elif opts["container"] == "gif":
        final_ext = "gif"
        h = min(height or 480, 480)
        cmd += ["-f", f"bv*[height<={h}]/b[height<={h}]/bv*/b", "--recode-video", "gif", "--postprocessor-args", GIF]
    else:
        vcodec, acodec, auto_container = VIDEO_CODECS[opts["codec"]]
        res = f"res:{height}" if height else "res"
        merge = CONTAINERS.get(opts["container"], auto_container)
        cmd += [
            "-f", "bv*+ba/b",
            "-S", f"{res},vcodec:{vcodec},acodec:{acodec}",
            "--merge-output-format", merge,
        ]
        final_ext = merge.split("/")[0]
        if opts["subtitles"] != "none":
            langs = "all" if opts["subtitles"] == "all" else opts["subtitles"] + ".*"
            cmd += ["--embed-subs", "--sub-langs", langs + ",-live_chat"]

    if final_ext in ("srt", "gif"):  # nothing to tag, mark or embed
        cmd += ["--", url]
        return cmd
    if opts["sponsorblock"] == "remove":
        cmd += ["--sponsorblock-remove", SPONSOR_CATEGORIES]
    elif opts["sponsorblock"] == "mark":
        cmd += ["--sponsorblock-mark", SPONSOR_CATEGORIES]
    if (opts["embed_chapters"] or opts["sponsorblock"] == "mark") and final_ext not in NO_CHAPTERS:
        cmd += ["--embed-chapters"]
    if opts["embed_metadata"]:
        cmd += ["--embed-metadata"]
    if opts["embed_thumbnail"] and final_ext not in NO_THUMBNAIL:
        cmd += ["--embed-thumbnail"]

    cmd += ["--", url]  # "--" stops a URL like "--exec ..." being read as an option
    return cmd


def download_name(job, ext, filename_style):
    name = job.get("title", "").strip()
    if filename_style == "uploader" and job.get("uploader", "").strip() and name:
        name = f"{job['uploader'].strip()} - {name}"
    name = "".join(c for c in name if c not in r'\/:*?"<>|' and c.isprintable()).strip()[:150].strip()
    return f"{name}{ext}" if name else None


def run_download(job_id, url, audio, height, opts):
    job = jobs[job_id]
    out_template = os.path.join(DOWNLOAD_DIR, f"{job_id}.%(ext)s")

    try:
        cmd = build_command(url, out_template, audio, height, opts)
        with DOWNLOAD_SLOTS:
            result = subprocess.run(cmd, capture_output=True, text=True, timeout=300)
        if result.returncode != 0:
            job["status"] = "error"
            job["error"] = ytdlp_error(result, url)
            return

        files = glob.glob(os.path.join(DOWNLOAD_DIR, f"{job_id}.*"))
        printed = result.stdout.strip().splitlines()
        chosen = printed[-1].strip() if printed else ""
        if chosen not in files:
            chosen = next((f for f in files if not f.endswith(".part")), "")
        if not chosen:
            job["status"] = "error"
            subs_only = not audio and opts["container"] == "srt"
            job["error"] = "This video has no subtitles in that language" if subs_only else "Download completed but no file was found"
            return

        if audio and opts["audio_format"] in CONVERTED:
            ext, encoder = CONVERTED[opts["audio_format"]]
            target = os.path.splitext(chosen)[0] + "." + ext
            converted = subprocess.run(
                ["ffmpeg", "-y", "-loglevel", "error", "-i", chosen, "-map", "0:a", "-map_metadata", "0", "-c:a", encoder, target],
                capture_output=True, text=True, timeout=300,
            )
            if converted.returncode != 0:
                print(f"ffmpeg failed for {url}:\n{converted.stderr}", flush=True)
                job["status"] = "error"
                job["error"] = "Couldn't convert the file"
                return
            files.append(target)
            chosen = target

        for f in files:
            if f != chosen:
                try:
                    os.remove(f)
                except OSError:
                    pass

        job["status"] = "done"
        job["file"] = chosen
        ext = os.path.splitext(chosen)[1]
        job["filename"] = download_name(job, ext, opts["filename"]) or os.path.basename(chosen)
    except subprocess.TimeoutExpired:
        job["status"] = "error"
        job["error"] = "Download timed out (5 min limit)"
    except Exception as e:
        job["status"] = "error"
        job["error"] = failed("Download failed", e)


@app.route("/")
def index():
    return render_template("index.html", version=VERSION)


@app.route("/api/info", methods=["POST"])
def get_info():
    data, url = read_request()
    if not url:
        return jsonify({"error": "No URL provided"}), 400
    if not is_public_url(url):
        return jsonify(BAD_URL), 400

    cmd = ytdlp("--no-playlist", "-j", "--", url)
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
        if result.returncode != 0:
            return jsonify({"error": ytdlp_error(result, url)}), 400

        info = parse_ytdlp_json(result.stdout)

        # Build quality options — keep best format per resolution
        best_by_height = {}
        for f in info.get("formats", []):
            height = f.get("height")
            if height and f.get("vcodec", "none") != "none":
                tbr = f.get("tbr") or 0
                if height not in best_by_height or tbr > (best_by_height[height].get("tbr") or 0):
                    best_by_height[height] = f

        formats = []
        for height, f in best_by_height.items():
            formats.append({
                "id": f["format_id"],
                "label": f"{height}p",
                "height": height,
            })
        formats.sort(key=lambda x: x["height"], reverse=True)

        return jsonify({
            "title": info.get("title", ""),
            "thumbnail": info.get("thumbnail", ""),
            "duration": info.get("duration"),
            "uploader": info.get("uploader", ""),
            "formats": formats,
        })
    except subprocess.TimeoutExpired:
        return jsonify({"error": "Timed out fetching video info"}), 400
    except Exception as e:
        return jsonify({"error": failed("Couldn't read this link", e)}), 400


@app.route("/api/playlist", methods=["POST"])
def get_playlist_info():
    data, url = read_request()
    if not url:
        return jsonify({"error": "No URL provided"}), 400
    if not is_public_url(url):
        return jsonify(BAD_URL), 400

    cmd = ytdlp("--flat-playlist", "-J", "--", url)
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
        if result.returncode != 0:
            return jsonify({"error": ytdlp_error(result, url)}), 400

        info = json.loads(result.stdout)
        entries = info.get("entries", [])
        urls = [entry.get("url") for entry in entries if entry.get("url")][:MAX_PLAYLIST_ITEMS]
        return jsonify({"urls": urls})
    except subprocess.TimeoutExpired:
        return jsonify({"error": "Timed out fetching playlist info"}), 400
    except Exception as e:
        return jsonify({"error": failed("Couldn't read this link", e)}), 400


@app.route("/api/download", methods=["POST"])
def start_download():
    data, url = read_request()
    audio = data.get("format") == "audio"
    height = data.get("height")
    height = height if isinstance(height, int) and 0 < height <= 10000 else None
    opts = clean_options(data.get("options"))
    title = str(data.get("title") or "")[:300]
    uploader = str(data.get("uploader") or "")[:150]

    if not url:
        return jsonify({"error": "No URL provided"}), 400
    if not is_public_url(url):
        return jsonify(BAD_URL), 400

    if sum(job["status"] == "downloading" for job in list(jobs.values())) >= MAX_WAITING:
        return jsonify({"error": "The server is busy, try again in a minute"}), 503

    job_id = uuid.uuid4().hex[:10]
    jobs[job_id] = {"status": "downloading", "url": url, "title": title, "uploader": uploader}

    thread = threading.Thread(target=run_download, args=(job_id, url, audio, height, opts))
    thread.daemon = True
    thread.start()

    return jsonify({"job_id": job_id})


@app.route("/api/status/<job_id>")
def check_status(job_id):
    job = jobs.get(job_id)
    if not job:
        return jsonify({"error": "Job not found"}), 404
    return jsonify({
        "status": job["status"],
        "error": job.get("error"),
        "filename": job.get("filename"),
    })


@app.route("/api/file/<job_id>")
def download_file(job_id):
    job = jobs.get(job_id)
    if not job or job["status"] != "done":
        return jsonify({"error": "File not ready"}), 404
    return send_file(job["file"], as_attachment=True, download_name=job["filename"])


if __name__ == "__main__":
    port = int(os.environ.get("PORT", 8899))
    host = os.environ.get("HOST", "127.0.0.1")
    app.run(host=host, port=port)
