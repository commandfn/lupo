import os
import hmac
import time
import uuid
import glob
import json
import shutil
import socket
import tempfile
import hashlib
import ipaddress
import subprocess
import threading
from datetime import timedelta
from urllib.parse import urlparse
from flask import Flask, request, jsonify, send_file, render_template, session, redirect

app = Flask(__name__)
DOWNLOAD_DIR = os.path.join(os.path.dirname(__file__), "downloads")
os.makedirs(DOWNLOAD_DIR, exist_ok=True)

VERSION = "1.0.0"
PASSWORD = os.environ.get("LUPO_PASSWORD", "")
MAX_AGE = int(os.environ.get("LUPO_MAX_AGE_MINUTES", 60)) * 60

# The session key comes from the password, so logins survive restarts
# without another secret to configure, and changing the password logs everyone out.
app.secret_key = hashlib.sha256(("lupo-session:" + PASSWORD).encode()).digest()
app.config.update(
    SESSION_COOKIE_SAMESITE="Lax",
    # Render sets RENDER=true; its URLs are HTTPS-only, so the cookie can require HTTPS there
    SESSION_COOKIE_SECURE=bool(os.environ.get("RENDER")),
    PERMANENT_SESSION_LIFETIME=timedelta(days=30),
)

# Each download runs yt-dlp + ffmpeg; extra requests wait their turn instead of exhausting the server
DOWNLOAD_SLOTS = threading.BoundedSemaphore(int(os.environ.get("LUPO_MAX_DOWNLOADS", 2)))
MAX_PLAYLIST_ITEMS = 50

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
        parts = urlparse(url)
        if parts.scheme not in ("http", "https") or not parts.hostname:
            return False
        addresses = socket.getaddrinfo(parts.hostname, None)
        return bool(addresses) and all(ipaddress.ip_address(a[4][0].split("%")[0]).is_global for a in addresses)
    except (ValueError, OSError):
        return False


BAD_URL = {"error": "Only public http or https links are supported"}

# Optional browser cookies (Netscape cookies.txt) so YouTube treats the server like a
# signed-in browser. On Render, add it as a Secret File named cookies.txt. yt-dlp writes
# cookies back after each run, and secret files are read-only, so it works on a copy.
COOKIES_SOURCE = os.environ.get("LUPO_COOKIES_FILE", "/etc/secrets/cookies.txt")
COOKIES_FILE = None
if os.path.isfile(COOKIES_SOURCE):
    COOKIES_FILE = os.path.join(tempfile.gettempdir(), "lupo-cookies.txt")
    shutil.copyfile(COOKIES_SOURCE, COOKIES_FILE)


def ytdlp(*args):
    return ["yt-dlp", *(["--cookies", COOKIES_FILE] if COOKIES_FILE else []), *args]


def ytdlp_error(result, url):
    """Log yt-dlp's full stderr for the server logs, return its last line for the user."""
    stderr = result.stderr.strip()
    print(f"yt-dlp failed for {url}:\n{stderr[-2000:]}", flush=True)
    return stderr.split("\n")[-1] if stderr else "yt-dlp failed without an error message"

jobs = {}


def password_fingerprint():
    return hashlib.sha256(("lupo:" + PASSWORD).encode()).hexdigest()


@app.before_request
def require_password():
    if not PASSWORD or request.path == "/login" or request.path.startswith("/static/"):
        return None
    if hmac.compare_digest(session.get("auth", ""), password_fingerprint()):
        return None
    if request.path.startswith("/api/"):
        return jsonify({"error": "Password required"}), 401
    return redirect("/login")


@app.route("/login", methods=["GET", "POST"])
def login():
    if not PASSWORD:
        return redirect("/")
    error = ""
    if request.method == "POST":
        if hmac.compare_digest(request.form.get("password", "").encode(), PASSWORD.encode()):
            session.permanent = True
            session["auth"] = password_fingerprint()
            return redirect("/")
        # ponytail: a 1s pause per wrong guess slows brute force; add real rate limiting if the URL gets attacked
        time.sleep(1)
        error = "wrong password, try again."
    return render_template("login.html", error=error, version=VERSION), (401 if error else 200)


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
AUDIO_FORMATS = {"mp3", "m4a", "opus", "flac", "wav", "best"}
AUDIO_BITRATES = {"320", "256", "192", "128", "96"}
# Thumbnails can't be embedded into these, and yt-dlp fails the whole download if asked to.
NO_THUMBNAIL = {"wav", "webm"}

DEFAULT_OPTIONS = {
    "codec": "h264",
    "container": "auto",
    "audio_format": "mp3",
    "audio_bitrate": "192",
    "embed_metadata": True,
    "embed_thumbnail": False,
    "embed_subs": False,
    "sponsorblock": False,
}


def clean_options(raw):
    """Keep only known settings with allowed values; fall back to defaults."""
    raw = raw if isinstance(raw, dict) else {}
    opts = dict(DEFAULT_OPTIONS)
    allowed = {
        "codec": VIDEO_CODECS,
        "container": {"auto", *CONTAINERS},
        "audio_format": AUDIO_FORMATS,
        "audio_bitrate": AUDIO_BITRATES,
    }
    for key, values in allowed.items():
        if raw.get(key) in values:
            opts[key] = raw[key]
    for key in ("embed_metadata", "embed_thumbnail", "embed_subs", "sponsorblock"):
        if isinstance(raw.get(key), bool):
            opts[key] = raw[key]
    return opts


def build_command(url, out_template, audio, height, opts):
    cmd = ytdlp("--no-playlist", "-o", out_template, "--print", "after_move:filepath")

    if audio:
        cmd += ["-x"]
        if opts["audio_format"] != "best":
            cmd += ["--audio-format", opts["audio_format"], "--audio-quality", opts["audio_bitrate"] + "K"]
        final_ext = opts["audio_format"]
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
        if opts["embed_subs"]:
            cmd += ["--embed-subs", "--sub-langs", "all,-live_chat"]
        if opts["sponsorblock"]:
            cmd += ["--sponsorblock-remove", "sponsor"]

    if opts["embed_metadata"]:
        cmd += ["--embed-metadata"]
    if opts["embed_thumbnail"] and final_ext not in NO_THUMBNAIL:
        cmd += ["--embed-thumbnail"]

    cmd += ["--", url]  # "--" stops a URL like "--exec ..." being read as an option
    return cmd


def run_download(job_id, url, audio, height, opts):
    job = jobs[job_id]
    out_template = os.path.join(DOWNLOAD_DIR, f"{job_id}.%(ext)s")
    cmd = build_command(url, out_template, audio, height, opts)

    try:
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
            job["error"] = "Download completed but no file was found"
            return

        for f in files:
            if f != chosen:
                try:
                    os.remove(f)
                except OSError:
                    pass

        job["status"] = "done"
        job["file"] = chosen
        ext = os.path.splitext(chosen)[1]
        title = job.get("title", "").strip()
        # Sanitize title for filename
        if title:
            safe_title = "".join(c for c in title if c not in r'\/:*?"<>|').strip()[:100].strip()
            job["filename"] = f"{safe_title}{ext}" if safe_title else os.path.basename(chosen)
        else:
            job["filename"] = os.path.basename(chosen)
    except subprocess.TimeoutExpired:
        job["status"] = "error"
        job["error"] = "Download timed out (5 min limit)"
    except Exception as e:
        job["status"] = "error"
        job["error"] = str(e)


@app.route("/")
def index():
    return render_template("index.html", version=VERSION)


@app.route("/api/info", methods=["POST"])
def get_info():
    data = request.get_json(silent=True) or {}
    url = data.get("url", "").strip()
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
        return jsonify({"error": str(e)}), 400


@app.route("/api/playlist", methods=["POST"])
def get_playlist_info():
    data = request.get_json(silent=True) or {}
    url = data.get("url", "").strip()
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
        return jsonify({"error": str(e)}), 400


@app.route("/api/download", methods=["POST"])
def start_download():
    data = request.get_json(silent=True) or {}
    url = data.get("url", "").strip()
    audio = data.get("format") == "audio"
    height = data.get("height")
    height = height if isinstance(height, int) and 0 < height <= 10000 else None
    opts = clean_options(data.get("options"))
    title = data.get("title", "")

    if not url:
        return jsonify({"error": "No URL provided"}), 400
    if not is_public_url(url):
        return jsonify(BAD_URL), 400

    job_id = uuid.uuid4().hex[:10]
    jobs[job_id] = {"status": "downloading", "url": url, "title": title}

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
