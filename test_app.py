"""Run with: python3 test_app.py"""
import os
import random
import time

import app


def test_cleanup():
    old = os.path.join(app.DOWNLOAD_DIR, "testold.mp4")
    new = os.path.join(app.DOWNLOAD_DIR, "testnew.mp4")
    for p in (old, new):
        open(p, "w").close()
    past = time.time() - app.MAX_AGE - 10
    os.utime(old, (past, past))
    app.jobs["old"] = {"status": "done", "file": old}
    app.jobs["new"] = {"status": "done", "file": new}
    app.jobs["busy"] = {"status": "downloading"}

    app.cleanup_old_files()

    assert not os.path.exists(old) and os.path.exists(new)
    assert "old" not in app.jobs and "new" in app.jobs and "busy" in app.jobs
    os.remove(new)


def test_options():
    opts = app.clean_options({"codec": "av1", "container": "--exec rm", "audio_bitrate": 5, "subtitles": "en,--exec"})
    assert opts["codec"] == "av1" and opts["container"] == "auto"
    assert opts["audio_bitrate"] == "192" and opts["subtitles"] == "none"

    cmd = app.build_command("--exec=evil", "out", False, 720, opts)
    assert cmd[-2:] == ["--", "--exec=evil"]
    assert "res:720,vcodec:av01,acodec:opus" in cmd
    assert cmd[cmd.index("--merge-output-format") + 1] == "webm/mkv"

    thumb = dict(opts, embed_thumbnail=True)
    assert "--embed-thumbnail" not in app.build_command("u", "o", False, None, thumb)  # webm
    audio = app.build_command("u", "o", True, None, dict(thumb, audio_format="mp3"))
    assert "--embed-thumbnail" in audio and "320K" not in audio and "192K" in audio

    assert app.clean_options({"sponsorblock": True})["sponsorblock"] == "remove"  # old on/off value
    assert app.clean_options({"embed_subs": True})["subtitles"] == "all"  # old on/off value
    subs = app.build_command("u", "o", False, None, dict(app.DEFAULT_OPTIONS, subtitles="vi"))
    assert subs[subs.index("--sub-langs") + 1] == "vi.*,-live_chat"
    assert "--embed-subs" not in app.build_command("u", "o", False, None, app.DEFAULT_OPTIONS)
    assert app.clean_options({"sponsorblock": "--exec", "filename": "x"}) == app.DEFAULT_OPTIONS
    loud = dict(app.DEFAULT_OPTIONS, loudnorm=True)
    assert app.LOUDNORM in app.build_command("u", "o", True, None, loud)
    assert app.LOUDNORM not in app.build_command("u", "o", True, None, dict(loud, audio_format="best"))
    mark = app.build_command("u", "o", False, None, dict(app.DEFAULT_OPTIONS, sponsorblock="mark", embed_chapters=False))
    assert "--sponsorblock-mark" in mark and "--embed-chapters" in mark
    assert "--embed-chapters" not in app.build_command("u", "o", True, None, dict(app.DEFAULT_OPTIONS, audio_format="wav"))

    # Formats yt-dlp names differently, or can't write and the server converts afterwards
    every = dict(app.DEFAULT_OPTIONS, embed_thumbnail=True)
    assert "vorbis" in app.build_command("u", "o", True, None, app.clean_options({"audio_format": "ogg"}))
    wv = app.build_command("u", "o", True, None, dict(every, audio_format="wavpack"))
    assert "flac" in wv and "--embed-thumbnail" not in wv
    srt = app.build_command("--x", "o", False, None, app.clean_options({"container": "srt"}))
    assert srt[srt.index("--sub-langs") + 1] == "en,en-orig,en-US,en-GB" and "--skip-download" in srt
    assert srt[-2:] == ["--", "--x"] and not any(a.startswith(("--embed", "--sponsorblock")) for a in srt)
    gif = app.build_command("u", "o", False, 1080, dict(every, container="gif"))
    assert "bv*[height<=480]/b[height<=480]/bv*/b" in gif and app.GIF in gif and "--embed-thumbnail" not in gif

    job = {"title": "Song/Name", "uploader": "Artist"}
    assert app.download_name(job, ".mp3", "uploader") == "Artist - SongName.mp3"
    assert app.download_name(job, ".mp3", "title") == "SongName.mp3"
    assert app.download_name({"title": ""}, ".mp3", "title") is None


def test_security():
    assert not app.is_public_url("http://127.0.0.1:8899/")
    assert not app.is_public_url("http://169.254.169.254/latest/meta-data")
    assert not app.is_public_url("http://10.0.0.5/")
    assert not app.is_public_url("file:///etc/passwd")
    assert not app.is_public_url("--exec=evil")
    assert app.is_public_url("https://8.8.8.8/watch")

    c = app.app.test_client()
    r = c.post("/api/info", json={"url": "http://localhost/"})
    assert r.status_code == 400
    assert "frame-ancestors 'none'" in r.headers["Content-Security-Policy"]
    assert r.headers["X-Content-Type-Options"] == "nosniff"


def random_value(rng):
    """Any JSON value a request body could hold, biased toward real option values."""
    pick = rng.randrange(8)
    if pick == 0:
        return rng.choice(["h264", "av1", "mp4", "webm", "mp3", "wav", "best", "320", "vi", "mark", "remove", "uploader"])
    if pick == 1:
        return "".join(rng.choice("-/\\.:x \n\0é") for _ in range(rng.randrange(12)))
    return [None, True, False, rng.randrange(-5, 500), rng.random(), [], {}, ["h264"]][pick - 2]


def test_option_properties():
    """Bug: a list or object in the options made clean_options raise (HTTP 500)."""
    rng = random.Random(1)
    keys = list(app.DEFAULT_OPTIONS) + ["embed_subs", "x", ""]
    for _ in range(3000):
        raw = {rng.choice(keys): random_value(rng) for _ in range(rng.randrange(8))}
        opts = app.clean_options(raw if rng.random() > 0.05 else random_value(rng))
        assert opts.keys() == app.DEFAULT_OPTIONS.keys()
        for key, default in app.DEFAULT_OPTIONS.items():
            assert type(opts[key]) is type(default), (key, opts[key])
        url = rng.choice(["--exec=evil", "https://x.test/v", "-o/etc/passwd", "--"])
        audio = rng.random() < 0.5
        cmd = app.build_command(url, "out", audio, rng.choice([None, 360, 2160]), opts)
        assert cmd[-2:] == ["--", url] and cmd.index("--") == len(cmd) - 2
        final = opts["audio_format"] if audio else app.CONTAINERS.get(opts["container"], "mp4").split("/")[0]
        if final in app.NO_THUMBNAIL:
            assert "--embed-thumbnail" not in cmd
        if final in app.NO_CHAPTERS:
            assert "--embed-chapters" not in cmd


def test_name_properties():
    rng = random.Random(2)
    for _ in range(3000):
        job = {"title": random_value(rng) if rng.random() < 0.1 else "".join(rng.choice('a/\\:*?"<>| \n\té日') for _ in range(rng.randrange(200))),
               "uploader": "".join(rng.choice("ab /:") for _ in range(rng.randrange(10)))}
        if not isinstance(job["title"], str):
            continue
        name = app.download_name(job, ".mp4", rng.choice(["title", "uploader"]))
        if name is not None:
            stem = name[:-4]
            assert stem and stem == stem.strip() and len(stem) <= 150
            assert not any(c in r'\/:*?"<>|' or not c.isprintable() for c in stem), name


def test_private_addresses():
    for url in ["http://[::ffff:127.0.0.1]/", "http://0x7f.1/", "http://2130706433/", "http://[::1]/",
                "http://0.0.0.0/", "http://100.64.0.1/", "http://[fe80::1]/", "http://192.168.1.1/", "http://172.16.0.1/",
                "http://224.0.0.1/", "http://[ff02::1]/", "https://8.8.8.8/" + "a" * 2048]:
        assert not app.is_public_url(url), url


def test_bad_requests():
    """Bug: a body that wasn't an object, or a url that wasn't a string, answered HTTP 500."""
    c = app.app.test_client()
    for path in ("/api/info", "/api/playlist", "/api/download"):
        for body in ([1], "x", 5, None, {"url": 5}, {"url": ["a"]}, {"url": {"u": 1}}):
            r = c.post(path, json=body)
            assert r.status_code == 400 and r.get_json()["error"], (path, body)
        assert c.post(path, data="x" * 70_000, content_type="application/json").status_code == 413


def test_queue_cap():
    app.jobs.update({f"q{i}": {"status": "downloading"} for i in range(app.MAX_WAITING)})
    try:
        r = app.app.test_client().post("/api/download", json={"url": "https://8.8.8.8/v"})
        assert r.status_code == 503 and "busy" in r.get_json()["error"]
    finally:
        for i in range(app.MAX_WAITING):
            app.jobs.pop(f"q{i}")


def test_errors_hide_details():
    app.jobs["x"] = {"status": "downloading"}
    app.run_download("x", "https://8.8.8.8/v", False, None, {})  # {} raises KeyError inside
    assert app.jobs.pop("x")["error"] == "Download failed"


if __name__ == "__main__":
    test_cleanup()
    test_options()
    test_security()
    test_option_properties()
    test_name_properties()
    test_private_addresses()
    test_bad_requests()
    test_queue_cap()
    test_errors_hide_details()
    print("ok")
