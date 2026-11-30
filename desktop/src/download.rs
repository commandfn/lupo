//! Runs the yt-dlp binary, like the web app's backend does.
//! Every value passed to it comes from the fixed choice tables in settings.rs and main.rs.

use std::{
    fs,
    io::{BufRead, BufReader, Read},
    path::{Path, PathBuf},
    process::{Child, Stdio},
    sync::{Arc, Mutex},
    thread,
};

use crate::settings::{Settings, subtitle_code};
use crate::tools::{command, ytdlp};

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
    /// The dialog's lookup, saved: yt-dlp then skips reading the page again (about 4x faster to start)
    pub info_json: Option<PathBuf>,
}

/// Same flags as build_command() in app.py, plus progress output for the list rows.
pub fn args(req: &Request, s: &Settings) -> Vec<String> {
    let name = match s.filename {
        "uploader - title" => "%(uploader).60B - %(title).150B",
        "date - title" => "%(upload_date>%Y-%m-%d)s - %(title).150B",
        "title [id]" => "%(title).150B [%(id)s]",
        _ => "%(title).150B",
    };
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
        "before_dl:@o %(filename)s",
        "--print",
        "before_dl:@l %(is_live)s",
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
    if let Some(rate) = s.speed_limit.strip_suffix(" MB/s") {
        a.extend(["--limit-rate".into(), format!("{rate}M")]);
    }
    if s.fragments != "1" {
        a.extend(["--concurrent-fragments".into(), s.fragments.into()]);
    }
    match s.ip_version {
        "ipv4" => a.push("--force-ipv4".into()),
        "ipv6" => a.push("--force-ipv6".into()),
        _ => {}
    }
    if s.file_date == "download time" {
        a.push("--no-mtime".into());
    }
    if s.write_thumbnail {
        a.extend(["--write-thumbnail".into(), "--convert-thumbnails".into(), "jpg".into()]);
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

    match &req.info_json {
        Some(path) => a.extend(["--load-info-json".into(), path.to_string_lossy().into_owned()]),
        None => a.extend(["--".into(), req.url.clone()]), // "--" stops a URL like "--exec ..." being read as an option
    }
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
    /// Stopped with its partial files kept, so a restart continues them
    Paused,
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
    /// The file yt-dlp is writing; partial files share its name
    pub planned: Option<PathBuf>,
    pub live: bool,
}

pub type Shared = Arc<Mutex<Progress>>;
pub type Handle = Arc<Mutex<Option<Child>>>;

pub(crate) const MISSING: &str = "couldn't start the downloader. check your internet connection and restart lupo";

/// Starts yt-dlp on a thread and keeps `shared` up to date. Kill the handle's child to stop it.
/// A playlist title as one folder name: no path separators, no characters Windows rejects, no ".." escape.
pub fn safe_folder(name: &str) -> String {
    let cleaned: String = name
        .chars()
        .map(|c| if c.is_control() || r#"/\:*?"<>|"#.contains(c) { '_' } else { c })
        .take(100)
        .collect();
    let cleaned = cleaned.trim_matches(|c: char| c == '.' || c.is_whitespace());
    if cleaned.is_empty() { "playlist".into() } else { cleaned.into() }
}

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
    #[cfg(not(target_os = "macos"))]
    let _ = keep_awake;
    #[cfg(target_os = "macos")]
    if keep_awake {
        // caffeinate exits on its own when yt-dlp does
        let _ = command("caffeinate").args(["-i", "-w", &child.id().to_string()]).spawn();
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
            } else if let Some(v) = line.strip_prefix("@o ") {
                p.planned = Some(PathBuf::from(v));
            } else if let Some(v) = line.strip_prefix("@l ") {
                p.live = v == "True";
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
            (State::Paused, ..) => State::Paused,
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
    halt(handle, shared, State::Stopped);
}

/// Stops but keeps the partial files; starting the same command again continues them.
pub fn pause(handle: &Handle, shared: &Shared) {
    halt(handle, shared, State::Paused);
}

fn halt(handle: &Handle, shared: &Shared, state: State) {
    shared.lock().unwrap().state = state;
    // ponytail: kills yt-dlp only; a running ffmpeg merge stays behind
    if let Some(child) = handle.lock().unwrap().as_mut() {
        let _ = child.kill();
    }
}

/// Stops and deletes the partial files.
pub fn cancel(handle: &Handle, shared: &Shared) {
    stop(handle, shared);
    let planned = shared.lock().unwrap().planned.clone();
    let handle = handle.clone();
    thread::spawn(move || {
        // Wait for yt-dlp to exit so it can't write the files again
        if let Some(child) = handle.lock().unwrap().as_mut() {
            let _ = child.wait();
        }
        if let Some(planned) = planned {
            remove_partials(&planned);
        }
    });
}

/// Live streams: yt-dlp stops recording and keeps what it has, like Ctrl+C in a terminal.
pub fn stop_and_save(handle: &Handle) {
    if let Some(child) = handle.lock().unwrap().as_mut() {
        #[cfg(unix)]
        let _ = command("kill").args(["-INT", &child.id().to_string()]).status();
        // ponytail: a child without a console can't get Ctrl+C on Windows; the menu disables this there
        #[cfg(windows)]
        let _ = child.kill();
    }
}

/// yt-dlp's leftovers next to `planned` ("x.mp4"): "x.mp4.part", "x.mp4.ytdl", "x.f137.mp4.part-Frag3",
/// and unmerged "x.f137.mp4". A finished "x.mp4" or another video's "x.y.mp4.part" is left alone.
fn remove_partials(planned: &Path) {
    let (Some(dir), Some(stem), Some(ext)) = (
        planned.parent(),
        planned.file_stem().and_then(|s| s.to_str()),
        planned.extension().and_then(|s| s.to_str()),
    ) else {
        return;
    };
    for entry in fs::read_dir(dir).into_iter().flatten().flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        let Some(rest) = name.strip_prefix(stem).and_then(|r| r.strip_prefix('.')) else { continue };
        let format_file = rest
            .strip_prefix('f')
            .and_then(|r| r.split_once('.'))
            .is_some_and(|(id, _)| !id.is_empty() && id.bytes().all(|b| b.is_ascii_digit()));
        let partial = rest.strip_prefix(ext).is_some_and(|r| r.starts_with(".part") || r == ".ytdl");
        if partial || format_file {
            let _ = fs::remove_file(entry.path());
        }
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
        let message = line.split_once("]: ").or(line.split_once(": ")).filter(|_| line.starts_with('[')).map_or(line, |(_, m)| m);
        // Messages naming the programs underneath ("report this to yt-dlp") only confuse people
        let lower = message.to_lowercase();
        if lower.trim().is_empty() || ["yt-dlp", "ffmpeg", "ffprobe", "deno"].iter().any(|name| lower.contains(name)) {
            "download failed".into()
        } else {
            message.into()
        }
    }
}

/// Where lookups are kept until the next start. In the app folder, not the shared temp folder,
/// because the JSON can hold the browser cookies used for the lookup.
pub fn info_dir() -> Option<PathBuf> {
    Some(crate::settings::app_dir()?.join("info"))
}

fn is_web(url: &str) -> bool {
    url.starts_with("https://") || url.starts_with("http://")
}

/// A video id from the site, safe as a file name.
fn safe_id(id: &str) -> String {
    id.chars().filter(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_')).take(64).collect()
}

fn save_info(id: &str, json: &[u8]) -> Option<PathBuf> {
    let id = safe_id(id);
    let dir = info_dir()?;
    std::fs::create_dir_all(&dir).ok()?;
    let path = dir.join(format!("{}.json", if id.is_empty() { "video" } else { &id }));
    std::fs::write(&path, json).ok().map(|_| path)
}

/// Saves a video's thumbnail next to the lookups (cleared on start) and returns the file.
/// Not the temp folder: on Linux that's shared, and another user could plant a file there.
pub fn thumbnail(id: &str, url: &str) -> Option<PathBuf> {
    // Both come from the video site: keep the id file-name safe, and only fetch web URLs
    let id = safe_id(id);
    if id.is_empty() || !is_web(url) {
        return None;
    }
    let dir = info_dir()?.join("thumbs");
    let path = dir.join(id);
    if path.exists() {
        return Some(path);
    }
    std::fs::create_dir_all(&dir).ok()?;
    let part = path.with_extension("part");
    (crate::tools::fetch(url, &part) && std::fs::rename(&part, &path).is_ok()).then_some(path)
}

pub struct Info {
    pub thumb: Option<PathBuf>,
    pub title: String,
    pub uploader: String,
    pub seconds: Option<f64>,
    /// The lookup's JSON, for `Request::info_json`
    pub info_json: Option<PathBuf>,
    /// (height, fps, approximate bytes with audio), tallest first
    pub qualities: Vec<(u32, Option<f64>, Option<f64>)>,
}

pub struct Entry {
    pub url: String,
    pub title: String,
    pub seconds: Option<f64>,
}

pub struct Playlist {
    pub title: String,
    pub uploader: String,
    pub entries: Vec<Entry>,
}

pub enum Fetched {
    Video(Info),
    Playlist(Playlist),
}

// ponytail: first 300 entries only; page through with --playlist-items if people need more
const PLAYLIST_LIMIT: &str = "1:300";

/// What a link points to: one video (with its qualities) or a playlist (with its entries).
pub fn lookup(url: &str, cookies_from: &str) -> Result<Fetched, String> {
    let mut cmd = ytdlp();
    cmd.args(["-J", "--flat-playlist", "--playlist-items", PLAYLIST_LIMIT]);
    if cookies_from != "none" {
        cmd.args(["--cookies-from-browser", cookies_from]);
    }
    let out = cmd.args(["--", url]).output().map_err(|_| MISSING.to_string())?;
    if !out.status.success() {
        return Err(friendly(&String::from_utf8_lossy(&out.stderr)));
    }
    // Some extractors print several objects; the first is the one asked for
    let first = out.stdout.split(|b| *b == b'\n').next().unwrap_or_default();
    let j: serde_json::Value = serde_json::from_slice(first).map_err(|e| e.to_string())?;
    if j["_type"] == "playlist" {
        return Ok(Fetched::Playlist(parse_playlist(&j)));
    }
    let mut info = parse_info(&j);
    info.thumb = thumbnail(j["id"].as_str().unwrap_or_default(), j["thumbnail"].as_str().unwrap_or_default());
    info.info_json = save_info(j["id"].as_str().unwrap_or_default(), first);
    Ok(Fetched::Video(info))
}

fn parse_playlist(j: &serde_json::Value) -> Playlist {
    let text = |v: &serde_json::Value| v.as_str().unwrap_or_default().to_string();
    let entries = j["entries"].as_array().map(Vec::as_slice).unwrap_or_default();
    Playlist {
        title: text(&j["title"]),
        uploader: text(&j["uploader"]),
        entries: entries
            .iter()
            .filter_map(|e| {
                // Channel pages list their tabs (videos, shorts) as nested playlists; those can't be downloaded one by one
                let url = e["url"].as_str().or(e["webpage_url"].as_str())?;
                (is_web(url) && e["_type"] != "playlist").then(|| Entry {
                    url: url.into(),
                    title: e["title"].as_str().map_or_else(|| url.into(), String::from),
                    seconds: e["duration"].as_f64(),
                })
            })
            .collect(),
    }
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
        info_json: None,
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
        Request { url: "--exec=evil".into(), audio, height: Some(720), format, dir: "/tmp".into(), info_json: None }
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

        let fast = args(&req(false, "mp4"), &Settings { speed_limit: "5 MB/s", fragments: "4", ip_version: "ipv4", file_date: "upload date", ..Default::default() });
        assert!(fast.contains(&"5M".into()) && fast.contains(&"4".into()) && fast.contains(&"--force-ipv4".into()));
        assert!(!fast.contains(&"--no-mtime".into()) && args(&req(false, "mp4"), &Settings::default()).contains(&"--no-mtime".into()));
    }

    #[test]
    fn partials() {
        let dir = std::env::temp_dir().join("lupo-partials-test");
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let names = ["x.mp4.part", "x.mp4.ytdl", "x.f137.mp4.part-Frag3", "x.f140.m4a", "x.mp4", "x.y.mp4.part", "x.final.mp4", "xx.mp4.part"];
        for n in names {
            fs::write(dir.join(n), "").unwrap();
        }
        remove_partials(&dir.join("x.mp4"));
        let mut left: Vec<_> = fs::read_dir(&dir).unwrap().map(|e| e.unwrap().file_name().into_string().unwrap()).collect();
        left.sort();
        assert_eq!(left, ["x.final.mp4", "x.mp4", "x.y.mp4.part", "xx.mp4.part"]);
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn folders() {
        assert_eq!(safe_folder("../../etc"), "_.._etc");
        assert_eq!(safe_folder(".."), "playlist");
        assert_eq!(safe_folder("Mix: a/b?"), "Mix_ a_b_");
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

    #[test]
    fn playlist() {
        let j = serde_json::json!({"_type": "playlist", "title": "mix", "entries": [
            {"url": "https://youtu.be/a", "title": "one", "duration": 61},
            {"url": "https://youtube.com/@x/shorts", "_type": "playlist"},
            {"url": "--exec=evil"},
            {"webpage_url": "https://youtu.be/b"},
        ]});
        let p = parse_playlist(&j);
        assert_eq!(p.title, "mix");
        let urls: Vec<_> = p.entries.iter().map(|e| (e.url.as_str(), e.title.as_str())).collect();
        assert_eq!(urls, [("https://youtu.be/a", "one"), ("https://youtu.be/b", "https://youtu.be/b")]);
    }
}

/// Real network download: `cargo test -- --ignored`
#[cfg(test)]
#[test]
#[ignore]
fn real_download() {
    assert_eq!(crate::tools::ensure(true, &Default::default()).errors, Vec::<String>::new());
    let dir = std::env::temp_dir().join("lupo-test");
    std::fs::remove_dir_all(&dir).ok(); // an existing file is skipped without progress
    std::fs::create_dir_all(&dir).unwrap();
    for (audio, format) in [(false, "mp4"), (true, "mp3")] {
        let req = Request { url: "https://www.youtube.com/watch?v=jNQXAC9IVRw".into(), audio, height: Some(360), format, dir: dir.clone(), info_json: None };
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
    let Ok(Fetched::Video(info)) = lookup("https://www.youtube.com/watch?v=jNQXAC9IVRw", "none") else { panic!("not a video") };
    assert!(info.qualities.iter().any(|q| q.0 == 240), "{:?}", info.qualities);
    assert!(info.thumb.is_some_and(|p| p.metadata().unwrap().len() > 1000));
    let Ok(Fetched::Playlist(list)) = lookup("https://www.youtube.com/@jawed/videos", "none") else { panic!("not a playlist") };
    assert!(list.entries.iter().any(|e| e.title == "Me at the zoo" && e.url.starts_with("https://")));
    assert!(thumbnail("../../etc", "file:///etc/passwd").is_none());

    // Download from the saved lookup vs. from the URL; same file, less time
    let Ok(Fetched::Video(info)) = lookup("https://www.youtube.com/watch?v=jNQXAC9IVRw", "none") else { panic!("not a video") };
    let saved = info.info_json.expect("lookup saved its JSON");
    let mut took = Vec::new();
    for info_json in [None, Some(saved)] {
        std::fs::remove_dir_all(&dir).ok();
        let req = Request { url: "https://www.youtube.com/watch?v=jNQXAC9IVRw".into(), audio: false, height: Some(240), format: "mp4", dir: dir.clone(), info_json };
        let (job, t) = (Shared::default(), std::time::Instant::now());
        let _child = start(args(&req, &Settings::default()), job.clone(), false);
        loop {
            thread::sleep(std::time::Duration::from_millis(50));
            match &job.lock().unwrap().state {
                State::Done(file) => {
                    assert!(file.exists());
                    break;
                }
                State::Failed(e) => panic!("{e}"),
                _ => {}
            }
        }
        took.push(t.elapsed());
    }
    println!("from the url {:?}, from the saved lookup {:?}", took[0], took[1]);
    assert!(took[1] < took[0]);
}

/// Each property is a bug that was fixed, or a rule the code relies on without saying so.
#[cfg(test)]
mod properties {
    use super::*;
    use crate::check::{Rng, cases};

    const FORMATS: [&str; 10] = ["mp4", "mkv", "webm", "mov", "mp3", "m4a", "opus", "flac", "wav", "original"];

    fn request(rng: &mut Rng) -> Request {
        let url = if rng.coin() { format!("--{}", rng.string(20)) } else { format!("https://{}", rng.string(30)) };
        let format = *rng.pick(&FORMATS);
        Request {
            url,
            audio: matches!(format, "mp3" | "m4a" | "opus" | "flac" | "wav" | "original"),
            height: [None, Some(360), Some(1080), Some(4320)][rng.below(4)],
            format,
            dir: PathBuf::from(format!("/tmp/{}", rng.string(10))),
            info_json: rng.coin().then(|| PathBuf::from(format!("/tmp/{}.json", rng.string(8)))),
        }
    }

    /// Bug: a pasted "--exec ..." could be read as an option. The page's URL only ever comes
    /// last, after "--"; a saved lookup replaces it entirely.
    #[test]
    fn url_is_never_an_option() {
        cases(3000, |rng| {
            let (req, s) = (request(rng), crate::settings::random(rng));
            let a = args(&req, &s);
            match &req.info_json {
                Some(json) => {
                    assert_eq!(a[a.len() - 2..], ["--load-info-json".to_string(), json.to_string_lossy().into_owned()]);
                    assert!(!a.contains(&req.url));
                }
                None => {
                    assert_eq!(a[a.len() - 2..], ["--".to_string(), req.url.clone()]);
                    // The first "--" is the separator (the URL itself may be "--")
                    assert_eq!(a.iter().position(|x| x == "--"), Some(a.len() - 2));
                }
            }
        });
    }

    /// Bugs: yt-dlp fails the whole download when asked to put cover art in webm/wav, or
    /// chapters in wav, or to filter a copied ("original") audio stream.
    #[test]
    fn no_flags_the_container_rejects() {
        cases(3000, |rng| {
            let (req, s) = (request(rng), crate::settings::random(rng));
            let a = args(&req, &s);
            let has = |f: &str| a.iter().any(|x| x == f);
            if matches!(req.format, "webm" | "wav") {
                assert!(!has("--embed-thumbnail"), "{}", req.format);
            }
            if req.format == "wav" {
                assert!(!has("--embed-chapters"));
            }
            if req.format == "original" {
                assert!(!has(LOUDNORM) && !has("--audio-format"));
            }
            // Only the URL, the output path and the lookup path carry outside text; every other
            // value comes from the tables
            let outside = |x: &String| {
                *x == req.url || x.starts_with(&*req.dir.to_string_lossy()) || req.info_json.as_ref().is_some_and(|j| *x == j.to_string_lossy())
            };
            assert!(a.iter().filter(|x| !outside(x)).all(|x| !x.contains(['\n', '\r', '\0'])));
        });
    }

    /// Bug class: a playlist title becomes a folder. It must stay one folder inside the
    /// download folder whatever the site calls the playlist.
    #[test]
    fn playlist_folder_stays_inside() {
        cases(5000, |rng| {
            let name = rng.string(150);
            let f = safe_folder(&name);
            assert!(!f.is_empty() && f != "." && f != "..");
            assert!(!f.contains(['/', '\\', ':', '*', '?', '"', '<', '>', '|']), "{f:?}");
            assert!(!f.chars().any(char::is_control), "{f:?}");
            assert!(!f.starts_with('.') && !f.ends_with('.') && f.trim() == f, "{f:?}");
            assert!(f.chars().count() <= 100);
            assert_eq!(safe_folder(&f), f, "idempotent");
            let joined = Path::new("/downloads").join(&f);
            assert_eq!(joined.parent(), Some(Path::new("/downloads")));
        });
    }

    #[test]
    fn ids_are_file_names() {
        cases(3000, |rng| {
            let id = safe_id(&rng.string(100));
            assert!(id.len() <= 64 && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_'), "{id:?}");
        });
    }

    /// Bug fixed in parse_playlist: "httpx:..." passed a `starts_with("http")` check.
    #[test]
    fn playlist_entries_are_web_links() {
        cases(2000, |rng| {
            let entries: Vec<serde_json::Value> = (0..rng.below(20))
                .map(|_| {
                    let url = match rng.below(4) {
                        0 => format!("https://{}", rng.string(10)),
                        1 => format!("http{}", rng.string(10)),
                        2 => rng.string(10),
                        _ => format!("file://{}", rng.string(10)),
                    };
                    let kind = if rng.coin() { "playlist" } else { "url" };
                    serde_json::json!({ "url": url, "_type": kind, "title": rng.string(10) })
                })
                .collect();
            let list = parse_playlist(&serde_json::json!({ "entries": entries }));
            assert!(list.entries.len() <= entries.len());
            for e in &list.entries {
                assert!(is_web(&e.url), "{:?}", e.url);
            }
        });
    }

    #[test]
    fn errors_never_panic_or_go_blank() {
        cases(3000, |rng| {
            let stderr: String = (0..rng.below(6))
                .map(|_| {
                    let name = *rng.pick(&["", "yt-dlp", "ffmpeg", "FFmpeg", "Deno", "ffprobe"]);
                    format!("{}{}{name}{}\n", rng.pick(&["", "ERROR: ", "ERROR: [x] a1: "]), rng.string(40), rng.string(10))
                })
                .collect();
            let shown = friendly(&stderr).to_lowercase();
            assert!(!shown.trim().is_empty());
            assert!(!["yt-dlp", "ffmpeg", "ffprobe", "deno"].iter().any(|n| shown.contains(n)), "{shown}");
        });
    }

    /// Cancel deletes only this download's leftovers: never the finished file, never a file
    /// of a video whose title merely starts the same way.
    #[test]
    fn cancel_keeps_other_files() {
        let root = std::env::temp_dir().join("lupo-partials-property");
        cases(300, |rng| {
            let _ = fs::remove_dir_all(&root);
            fs::create_dir_all(&root).unwrap();
            // Only characters every system allows in a file name, which is all yt-dlp writes
            let file_safe = |s: String| s.chars().filter(|c| !c.is_control() && !r#"/\:*?"<>|"#.contains(*c)).collect::<String>();
            let stem = file_safe(rng.string(12));
            let stem = if stem.trim_matches('.').is_empty() { "x".to_string() } else { stem };
            let ext = *rng.pick(&["mp4", "webm", "mkv", "m4a"]);
            let ours = [
                format!("{stem}.{ext}.part"),
                format!("{stem}.{ext}.ytdl"),
                format!("{stem}.f{}.{ext}.part-Frag{}", rng.below(400), rng.below(9)),
                format!("{stem}.f{}.m4a", rng.below(400)),
            ];
            let other_stem = format!("{stem}.{}", file_safe(rng.string(6)));
            let keep = [
                format!("{stem}.{ext}"),
                format!("{other_stem}.{ext}.part"),
                format!("{stem}x.{ext}.part"),
                format!("{stem}.{ext}.part.mine"),
            ];
            for name in ours.iter().chain(&keep) {
                fs::write(root.join(name), "").unwrap_or_else(|e| panic!("can't create {name:?}: {e}"));
            }
            remove_partials(&root.join(format!("{stem}.{ext}")));
            for name in &ours {
                assert!(!root.join(name).exists(), "left {name:?}");
            }
            for name in &keep {
                // Skip names the stem makes ambiguous: "<stem>.<other>" can itself look like ours
                let looks_ours = name.strip_prefix(&format!("{stem}.")).is_some_and(|r| r.starts_with('f') || r.starts_with(ext));
                if !looks_ours {
                    assert!(root.join(name).exists(), "deleted {name:?}");
                }
            }
        });
        let _ = fs::remove_dir_all(&root);
    }
}
