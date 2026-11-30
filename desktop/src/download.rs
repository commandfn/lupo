//! Runs the yt-dlp binary, like the web app's backend does.
//! Every value passed to it comes from the fixed choice tables in settings.rs and main.rs.

use std::{
    io::{BufRead, BufReader, Read},
    path::PathBuf,
    process::{Child, Command, Stdio},
    sync::{Arc, Mutex},
    thread,
};

use crate::settings::{Settings, subtitle_code};

const SPONSOR_CATEGORIES: &str = "sponsor,selfpromo,interaction";
// Single-pass EBU R128 loudness to streaming level (-14 LUFS)
const LOUDNORM: &str = "ExtractAudio:-af loudnorm=I=-14:TP=-1.5:LRA=11";

pub struct Request {
    pub url: String,
    pub audio: bool,
    /// None = best available
    pub height: Option<u32>,
    pub format: &'static str,
    pub dir: PathBuf,
}

/// Same flags as build_command() in app.py, plus progress output for the list rows.
pub fn args(req: &Request, s: &Settings) -> Vec<String> {
    let name = if s.filename == "title" { "%(title).150B" } else { "%(uploader).60B - %(title).150B" };
    let mut a: Vec<String> = [
        "--no-playlist",
        "--newline",
        "--progress",
        "--no-simulate",
        "--print",
        "before_dl:@t %(title)s",
        "--print",
        "before_dl:@u %(uploader)s",
        "--print",
        "before_dl:@d %(duration)s",
        "--print",
        "before_dl:@th %(id)s %(thumbnail)s",
        "--print",
        "after_move:@f %(filepath)s",
        "--progress-template",
        "download:@p %(progress.downloaded_bytes)s %(progress.total_bytes,progress.total_bytes_estimate)s %(progress.speed)s %(progress.eta)s",
        "-o",
    ]
    .map(String::from)
    .to_vec();
    a.push(req.dir.join(format!("{name}.%(ext)s")).to_string_lossy().into_owned());

    if s.cookies_from != "none" {
        a.extend(["--cookies-from-browser".into(), s.cookies_from.into()]);
    }

    let final_ext = req.format;
    if req.audio {
        a.push("-x".into());
        if req.format != "original" {
            a.extend(["--audio-format".into(), req.format.into()]);
            a.extend(["--audio-quality".into(), format!("{}K", s.audio_bitrate)]);
            // "original" copies the stream as-is, and ffmpeg can't filter a copied stream
            if s.loudnorm {
                a.extend(["--postprocessor-args".into(), LOUDNORM.into()]);
            }
        }
    } else {
        let (vcodec, acodec) = match s.codec {
            "h265" => ("h265", "aac"),
            "av1" => ("av01", "opus"),
            "vp9" => ("vp9", "opus"),
            _ => ("h264", "aac"),
        };
        let res = req.height.map_or("res".into(), |h| format!("res:{h}"));
        let merge = if req.format == "mkv" { "mkv".into() } else { format!("{}/mkv", req.format) };
        a.extend(["-f".into(), "bv*+ba/b".into()]);
        a.extend(["-S".into(), format!("{res},vcodec:{vcodec},acodec:{acodec}")]);
        a.extend(["--merge-output-format".into(), merge]);
        match subtitle_code(s.subtitles) {
            "none" => {}
            "all" => a.extend(["--embed-subs".into(), "--sub-langs".into(), "all,-live_chat".into()]),
            code => a.extend(["--embed-subs".into(), "--sub-langs".into(), format!("{code}.*,-live_chat")]),
        }
    }

    match s.sponsorblock {
        "remove" => a.extend(["--sponsorblock-remove".into(), SPONSOR_CATEGORIES.into()]),
        "mark as chapters" => a.extend(["--sponsorblock-mark".into(), SPONSOR_CATEGORIES.into()]),
        _ => {}
    }
    // wav can't hold chapters or cover art; webm can't hold cover art
    if (s.embed_chapters || s.sponsorblock == "mark as chapters") && final_ext != "wav" {
        a.push("--embed-chapters".into());
    }
    if s.embed_metadata {
        a.push("--embed-metadata".into());
    }
    if s.embed_thumbnail && !matches!(final_ext, "wav" | "webm") {
        a.push("--embed-thumbnail".into());
    }

    a.extend(["--".into(), req.url.clone()]); // "--" stops a URL like "--exec ..." being read as an option
    a
}

#[derive(Default)]
pub enum State {
    #[default]
    Queued,
    Running,
    Done(PathBuf),
    Failed(String),
    Stopped,
}

#[derive(Default)]
pub struct Progress {
    pub title: String,
    pub uploader: String,
    pub seconds: Option<f64>,
    pub done: f64,
    pub total: Option<f64>,
    pub speed: Option<f64>,
    pub eta: Option<f64>,
    pub state: State,
    pub thumb: Option<PathBuf>,
}

pub type Shared = Arc<Mutex<Progress>>;
pub type Handle = Arc<Mutex<Option<Child>>>;

/// Lupo's own copy of yt-dlp. YouTube changes often break older versions (HTTP 403),
/// so it is kept current instead of relying on whatever is on PATH.
fn managed() -> Option<PathBuf> {
    Some(crate::settings::app_dir()?.join(if cfg!(windows) { "yt-dlp.exe" } else { "yt-dlp" }))
}

const RELEASE: &str = if cfg!(windows) {
    "yt-dlp.exe"
} else if cfg!(target_os = "macos") {
    "yt-dlp_macos"
} else {
    "yt-dlp_linux"
};

/// Downloads yt-dlp's standalone build on first run, updates it on later runs. Blocking.
pub fn ensure_ytdlp() -> Result<(), String> {
    let path = managed().ok_or("no app folder")?;
    if path.exists() {
        Command::new(&path).arg("-U").output().map_err(|e| e.to_string())?;
        return Ok(());
    }
    std::fs::create_dir_all(path.parent().unwrap()).map_err(|e| e.to_string())?;
    let part = path.with_extension("part");
    let url = format!("https://github.com/yt-dlp/yt-dlp/releases/latest/download/{RELEASE}");
    // ponytail: curl ships with macOS and Windows 10+; swap for an HTTP crate if that ever bites
    let ok = Command::new("curl").args(["-fsSL", "-o"]).arg(&part).arg(url).status().is_ok_and(|s| s.success());
    if !ok {
        return Err("couldn't download yt-dlp".into());
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&part, std::fs::Permissions::from_mode(0o755)).map_err(|e| e.to_string())?;
    }
    std::fs::rename(part, path).map_err(|e| e.to_string())
}

fn ytdlp() -> Command {
    let mut cmd = Command::new(managed().filter(|p| p.exists()).unwrap_or("yt-dlp".into()));
    // Apps opened from Finder get a short PATH without Homebrew, where yt-dlp and ffmpeg live
    let path = std::env::var("PATH").unwrap_or_default();
    cmd.env("PATH", format!("{path}:/opt/homebrew/bin:/usr/local/bin"));
    cmd
}

const MISSING: &str = "yt-dlp isn't installed. install it with: brew install yt-dlp ffmpeg";

/// Starts yt-dlp on a thread and keeps `shared` up to date. Kill the handle's child to stop it.
pub fn start(args: Vec<String>, shared: Shared, keep_awake: bool) -> Handle {
    let handle: Handle = Arc::default();
    shared.lock().unwrap().state = State::Running;
    let mut child = match ytdlp().args(&args).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn() {
        Ok(child) => child,
        Err(_) => {
            shared.lock().unwrap().state = State::Failed(MISSING.into());
            return handle;
        }
    };
    #[cfg(target_os = "macos")]
    if keep_awake {
        // caffeinate exits on its own when yt-dlp does
        let _ = Command::new("caffeinate").args(["-i", "-w", &child.id().to_string()]).spawn();
    }
    let (out, err) = (child.stdout.take().unwrap(), child.stderr.take().unwrap());
    *handle.lock().unwrap() = Some(child);
    let child = handle.clone();
    thread::spawn(move || {
        let stderr = thread::spawn(move || {
            let mut text = String::new();
            BufReader::new(err).read_to_string(&mut text).ok();
            text
        });
        let mut file = None;
        for line in BufReader::new(out).lines().map_while(Result::ok) {
            let mut p = shared.lock().unwrap();
            let num = |v: &str| v.parse::<f64>().ok();
            if let Some(v) = line.strip_prefix("@t ") {
                p.title = v.into();
            } else if let Some(v) = line.strip_prefix("@u ") {
                p.uploader = if v == "NA" { String::new() } else { v.into() };
            } else if let Some(v) = line.strip_prefix("@d ") {
                p.seconds = num(v);
            } else if let Some((id, url)) = line.strip_prefix("@th ").and_then(|v| v.split_once(' ')) {
                let (id, url, shared) = (id.to_string(), url.to_string(), shared.clone());
                thread::spawn(move || {
                    if let Some(path) = thumbnail(&id, &url) {
                        shared.lock().unwrap().thumb = Some(path);
                    }
                });
            } else if let Some(v) = line.strip_prefix("@f ") {
                file = Some(PathBuf::from(v));
            } else if let Some(v) = line.strip_prefix("@p ") {
                let f: Vec<_> = v.split_whitespace().map(num).collect();
                if let [done, total, speed, eta] = f[..] {
                    (p.done, p.total, p.speed, p.eta) = (done.unwrap_or(0.), total, speed, eta);
                }
            }
        }
        let ok = child.lock().unwrap().as_mut().and_then(|c| c.wait().ok()).is_some_and(|s| s.success());
        let errors = stderr.join().unwrap_or_default();
        let mut p = shared.lock().unwrap();
        p.state = match (&p.state, ok, file) {
            (State::Stopped, ..) => State::Stopped,
            (_, true, Some(file)) => {
                p.total = std::fs::metadata(&file).ok().map(|m| m.len() as f64);
                State::Done(file)
            }
            _ => State::Failed(friendly(&errors)),
        };
    });
    handle
}

pub fn stop(handle: &Handle, shared: &Shared) {
    shared.lock().unwrap().state = State::Stopped;
    // ponytail: kills yt-dlp only; a running ffmpeg merge and the .part file stay behind
    if let Some(child) = handle.lock().unwrap().as_mut() {
        let _ = child.kill();
    }
}

/// yt-dlp's last error line, reworded for the common cases (like friendlyError() in the web page).
pub fn friendly(stderr: &str) -> String {
    let line = stderr
        .lines()
        .rev()
        .find(|l| l.starts_with("ERROR:"))
        .or_else(|| stderr.lines().rev().find(|l| !l.trim().is_empty()))
        .unwrap_or("download failed")
        .trim_start_matches("ERROR: ");
    if line.contains("Sign in to confirm") || line.contains("cookies") {
        "this video needs a sign-in. pick your browser in settings → advanced → sign-in cookies".into()
    } else if line.contains("Unsupported URL") {
        "this site isn't supported".into()
    } else if line.contains("Private video") {
        "this video is private".into()
    } else {
        // Drop the "[youtube] abc123: " prefix
        line.split_once("]: ").or(line.split_once(": ")).filter(|_| line.starts_with('[')).map_or(line, |(_, m)| m).into()
    }
}

/// Saves a video's thumbnail into the temp folder (the OS clears it) and returns the file.
pub fn thumbnail(id: &str, url: &str) -> Option<PathBuf> {
    // Both come from the video site: keep the id file-name safe, and only fetch web URLs
    let id: String = id.chars().filter(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_')).take(64).collect();
    if id.is_empty() || !(url.starts_with("https://") || url.starts_with("http://")) {
        return None;
    }
    let dir = std::env::temp_dir().join("lupo-thumbs");
    let path = dir.join(id);
    if path.exists() {
        return Some(path);
    }
    std::fs::create_dir_all(&dir).ok()?;
    let part = path.with_extension("part");
    let ok = Command::new("curl").args(["-fsSL", "--max-time", "15", "-o"]).arg(&part).arg(url).status().is_ok_and(|s| s.success());
    (ok && std::fs::rename(&part, &path).is_ok()).then_some(path)
}

pub struct Info {
    pub thumb: Option<PathBuf>,
    pub title: String,
    pub uploader: String,
    pub seconds: Option<f64>,
    /// (height, fps, approximate bytes with audio), tallest first
    pub qualities: Vec<(u32, Option<f64>, Option<f64>)>,
}

/// Title and the available video heights, for the download dialog.
pub fn info(url: &str, cookies_from: &str) -> Result<Info, String> {
    let mut cmd = ytdlp();
    cmd.args(["-J", "--no-playlist"]);
    if cookies_from != "none" {
        cmd.args(["--cookies-from-browser", cookies_from]);
    }
    let out = cmd.args(["--", url]).output().map_err(|_| MISSING.to_string())?;
    if !out.status.success() {
        return Err(friendly(&String::from_utf8_lossy(&out.stderr)));
    }
    // Some extractors print several objects; the first is the video
    let first = out.stdout.split(|b| *b == b'\n').next().unwrap_or_default();
    let j: serde_json::Value = serde_json::from_slice(first).map_err(|e| e.to_string())?;
    let mut info = parse_info(&j);
    info.thumb = thumbnail(j["id"].as_str().unwrap_or_default(), j["thumbnail"].as_str().unwrap_or_default());
    Ok(info)
}

fn parse_info(j: &serde_json::Value) -> Info {
    let text = |v: &serde_json::Value| v.as_str().unwrap_or_default().to_string();
    let formats = j["formats"].as_array().cloned().unwrap_or_default();
    let size = |f: &serde_json::Value| f["filesize"].as_f64().or(f["filesize_approx"].as_f64());
    let tbr = |f: &serde_json::Value| f["tbr"].as_f64().unwrap_or(0.);
    let has = |f: &serde_json::Value, key: &str| f[key].as_str().is_some_and(|c| c != "none");
    let audio = formats
        .iter()
        .filter(|f| has(f, "acodec") && !has(f, "vcodec"))
        .max_by(|a, b| tbr(a).total_cmp(&tbr(b)))
        .and_then(size);
    // Highest-bitrate video format per height, like the web backend's quality list
    let mut best: Vec<&serde_json::Value> = Vec::new();
    for f in formats.iter().filter(|f| has(f, "vcodec") && f["height"].as_u64().is_some()) {
        match best.iter_mut().find(|b| b["height"] == f["height"]) {
            Some(b) if tbr(f) > tbr(b) => *b = f,
            Some(_) => {}
            None => best.push(f),
        }
    }
    best.sort_by_key(|f| std::cmp::Reverse(f["height"].as_u64()));
    Info {
        thumb: None,
        title: text(&j["title"]),
        uploader: text(&j["uploader"]),
        seconds: j["duration"].as_f64(),
        qualities: best
            .iter()
            .map(|f| {
                let video_only = has(f, "vcodec") && !has(f, "acodec");
                let bytes = size(f).map(|v| v + if video_only { audio.unwrap_or(0.) } else { 0. });
                (f["height"].as_u64().unwrap_or(0) as u32, f["fps"].as_f64(), bytes)
            })
            .collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn req(audio: bool, format: &'static str) -> Request {
        Request { url: "--exec=evil".into(), audio, height: Some(720), format, dir: "/tmp".into() }
    }

    #[test]
    fn command() {
        let s = Settings { codec: "av1", ..Default::default() };
        let a = args(&req(false, "webm"), &s);
        assert_eq!(a[a.len() - 2..], ["--", "--exec=evil"]);
        assert!(a.contains(&"res:720,vcodec:av01,acodec:opus".into()));
        assert!(a.contains(&"webm/mkv".into()));

        let thumb = Settings { embed_thumbnail: true, loudnorm: true, ..Default::default() };
        assert!(!args(&req(false, "webm"), &thumb).contains(&"--embed-thumbnail".into()));
        let mp3 = args(&req(true, "mp3"), &thumb);
        assert!(mp3.contains(&"--embed-thumbnail".into()) && mp3.contains(&"192K".into()) && mp3.contains(&LOUDNORM.into()));
        assert!(!args(&req(true, "original"), &thumb).contains(&LOUDNORM.into()));
        assert!(!args(&req(true, "wav"), &Settings::default()).contains(&"--embed-chapters".into()));

        let subs = args(&req(false, "mp4"), &Settings { subtitles: "tiếng việt", ..Default::default() });
        assert!(subs.contains(&"vi.*,-live_chat".into()));
        let mark = args(&req(false, "mp4"), &Settings { sponsorblock: "mark as chapters", embed_chapters: false, ..Default::default() });
        assert!(mark.contains(&"--sponsorblock-mark".into()) && mark.contains(&"--embed-chapters".into()));
    }

    #[test]
    fn errors() {
        assert_eq!(friendly("WARNING: x\nERROR: [youtube] abc: Sign in to confirm you're not a bot"), "this video needs a sign-in. pick your browser in settings → advanced → sign-in cookies");
        assert_eq!(friendly("ERROR: [generic] x: Unsupported URL: https://a.b"), "this site isn't supported");
        assert_eq!(friendly("ERROR: [vimeo] 123: Requested format is not available"), "Requested format is not available");
    }

    #[test]
    fn qualities() {
        let j = serde_json::json!({"title": "t", "formats": [
            {"vcodec": "none", "acodec": "opus", "tbr": 130, "filesize": 10},
            {"vcodec": "avc1", "acodec": "none", "height": 720, "tbr": 1000, "filesize": 100},
            {"vcodec": "av01", "acodec": "none", "height": 720, "tbr": 2000, "filesize": 200, "fps": 30},
            {"vcodec": "avc1", "acodec": "none", "height": 1080, "tbr": 3000},
        ]});
        let q = parse_info(&j).qualities;
        assert_eq!(q, vec![(1080, None, None), (720, Some(30.), Some(210.))]);
    }
}

/// Real network download: `cargo test -- --ignored`
#[cfg(test)]
#[test]
#[ignore]
fn real_download() {
    ensure_ytdlp().unwrap();
    let dir = std::env::temp_dir().join("lupo-test");
    std::fs::remove_dir_all(&dir).ok(); // an existing file is skipped without progress
    std::fs::create_dir_all(&dir).unwrap();
    for (audio, format) in [(false, "mp4"), (true, "mp3")] {
        let req = Request { url: "https://www.youtube.com/watch?v=jNQXAC9IVRw".into(), audio, height: Some(360), format, dir: dir.clone() };
        let job = Shared::default();
        let _child = start(args(&req, &Settings::default()), job.clone(), false);
        let mut seen_progress = false;
        loop {
            thread::sleep(std::time::Duration::from_millis(200));
            let p = job.lock().unwrap();
            seen_progress |= p.done > 0.;
            match &p.state {
                State::Done(file) => {
                    assert!(file.extension().unwrap() == format && file.exists() && seen_progress);
                    assert_eq!(p.title, "Me at the zoo");
                    println!("{} {:?} {:?}s", file.display(), p.total, p.seconds);
                    break;
                }
                State::Failed(e) => panic!("{e}"),
                _ => {}
            }
        }
    }
    let info = info("https://www.youtube.com/watch?v=jNQXAC9IVRw", "none").unwrap();
    assert!(info.qualities.iter().any(|q| q.0 == 240), "{:?}", info.qualities);
    assert!(info.thumb.is_some_and(|p| p.metadata().unwrap().len() > 1000));
    assert!(thumbnail("../../etc", "file:///etc/passwd").is_none());
}
