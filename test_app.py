"""Run with: python3 test_app.py"""
import os
import time

import app


def test_password():
    c = app.app.test_client()
    app.PASSWORD = ""
    assert c.get("/").status_code == 200
    app.PASSWORD = "secret"
    assert c.get("/").headers["Location"].endswith("/login")
    assert c.get("/api/status/x").status_code == 401
    assert c.get("/login").status_code == 200
    assert c.get("/static/favicon.svg").status_code == 200
    assert c.post("/login", data={"password": "wrong"}).status_code == 401
    assert c.post("/login", data={"password": "secret"}).status_code == 302
    assert c.get("/").status_code == 200  # session cookie kept by the client
    app.PASSWORD = "changed"
    assert c.get("/").status_code == 302  # changing the password logs everyone out
    app.PASSWORD = ""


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
    opts = app.clean_options({"codec": "av1", "container": "--exec rm", "audio_bitrate": 5, "embed_subs": "yes"})
    assert opts["codec"] == "av1" and opts["container"] == "auto"
    assert opts["audio_bitrate"] == "192" and opts["embed_subs"] is False

    cmd = app.build_command("--exec=evil", "out", False, 720, opts)
    assert cmd[-2:] == ["--", "--exec=evil"]
    assert "res:720,vcodec:av01,acodec:opus" in cmd
    assert cmd[cmd.index("--merge-output-format") + 1] == "webm/mkv"

    thumb = dict(opts, embed_thumbnail=True)
    assert "--embed-thumbnail" not in app.build_command("u", "o", False, None, thumb)  # webm
    audio = app.build_command("u", "o", True, None, dict(thumb, audio_format="mp3"))
    assert "--embed-thumbnail" in audio and "320K" not in audio and "192K" in audio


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


if __name__ == "__main__":
    test_password()
    test_cleanup()
    test_options()
    test_security()
    print("ok")
