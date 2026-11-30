//! yt-dlp, ffmpeg/ffprobe and Deno, downloaded into Lupo's folder on first run so the app
//! works on a fresh macOS, Windows or Linux machine. yt-dlp updates itself on every start,
//! because YouTube changes often break older versions (HTTP 403).
//!
//! Each tool is unpacked into its own folder. yt-dlp uses its unpacked ("onedir") build:
//! the single-file build re-extracts itself on every run, and macOS re-scans that copy
//! each time (about 20 s per call instead of 0.5 s).

use std::{
    fs,
    path::{Path, PathBuf},
    process::Command,
};

const EXE: &str = if cfg!(windows) { ".exe" } else { "" };
const ARM: bool = cfg!(target_arch = "aarch64");
const OS: &str = if cfg!(windows) { "win" } else if cfg!(target_os = "macos") { "macos" } else { "linux" };

/// The yt-dlp program inside its unpacked folder.
const YTDLP: &str = match (OS.as_bytes()[0], ARM) {
    (b'w', true) => "yt-dlp_arm64.exe",
    (b'w', false) => "yt-dlp.exe",
    (b'm', _) => "yt-dlp_macos",
    (_, true) => "yt-dlp_linux_aarch64",
    _ => "yt-dlp_linux",
};

fn dir() -> Option<PathBuf> {
    Some(crate::settings::app_dir()?.join("tools"))
}

/// A program inside an installed tool's folder.
fn binary(tool: &str, file: &str) -> Option<PathBuf> {
    find(&dir()?.join(tool), file)
}

/// yt-dlp with Lupo's ffmpeg and Deno, falling back to whatever is on PATH.
pub fn ytdlp() -> Command {
    let mut cmd = Command::new(binary("yt-dlp", YTDLP).unwrap_or("yt-dlp".into()));
    if let Some(ffmpeg) = binary("ffmpeg", &format!("ffmpeg{EXE}")) {
        cmd.arg("--ffmpeg-location").arg(ffmpeg.parent().unwrap());
    }
    if let Some(deno) = binary("deno", &format!("deno{EXE}")) {
        cmd.arg("--js-runtimes").arg(format!("deno:{}", deno.display()));
    }
    // Apps opened from Finder get a short PATH without Homebrew
    let mut path: Vec<PathBuf> = std::env::split_paths(&std::env::var_os("PATH").unwrap_or_default()).collect();
    path.extend(["/opt/homebrew/bin".into(), "/usr/local/bin".into()]);
    cmd.env("PATH", std::env::join_paths(path).unwrap_or_default());
    cmd
}

pub fn fetch(url: &str, to: &Path) -> bool {
    // ponytail: curl ships with macOS, Windows 10+ and most Linux installs; swap for an HTTP crate if that bites
    Command::new("curl").args(["-fsSL", "--max-time", "600", "-o"]).arg(to).arg(url).status().is_ok_and(|s| s.success())
}

/// Each tool: its folder name, the programs it must contain, and the archives to unpack.
fn sources() -> [(&'static str, Vec<String>, Vec<String>); 3] {
    let ytdlp_zip = match (OS, ARM) {
        ("win", true) => "yt-dlp_win_arm64.zip",
        ("win", false) => "yt-dlp_win.zip",
        ("macos", _) => "yt-dlp_macos.zip",
        (_, true) => "yt-dlp_linux_aarch64.zip",
        _ => "yt-dlp_linux.zip",
    };
    let ffmpeg = if OS == "macos" {
        // yt-dlp's own builds have no macOS version
        let arch = if ARM { "arm64" } else { "amd64" };
        ["ffmpeg", "ffprobe"].map(|b| format!("https://ffmpeg.martin-riedl.de/redirect/latest/macos/{arch}/release/{b}.zip")).to_vec()
    } else {
        let ext = if OS == "win" { "zip" } else { "tar.xz" };
        let arch = if ARM { "arm64" } else { "64" };
        vec![format!("https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-{OS}{arch}-gpl.{ext}")]
    };
    let deno = match (OS, ARM) {
        ("win", true) => "aarch64-pc-windows-msvc",
        ("win", false) => "x86_64-pc-windows-msvc",
        ("macos", true) => "aarch64-apple-darwin",
        ("macos", false) => "x86_64-apple-darwin",
        (_, true) => "aarch64-unknown-linux-gnu",
        _ => "x86_64-unknown-linux-gnu",
    };
    [
        ("yt-dlp", vec![YTDLP.into()], vec![format!("https://github.com/yt-dlp/yt-dlp/releases/latest/download/{ytdlp_zip}")]),
        ("ffmpeg", vec![format!("ffmpeg{EXE}"), format!("ffprobe{EXE}")], ffmpeg),
        ("deno", vec![format!("deno{EXE}")], vec![format!("https://github.com/denoland/deno/releases/latest/download/deno-{deno}.zip")]),
    ]
}

/// Installs whatever is missing and, if `update`, updates yt-dlp. Blocking; returns one line per failure.
pub fn ensure(update: bool) -> Vec<String> {
    let Some(dir) = dir() else { return vec!["no app folder".into()] };
    let mut errors = Vec::new();
    for (tool, files, urls) in sources() {
        if files.iter().all(|f| binary(tool, f).is_some()) {
            continue;
        }
        if let Err(e) = install(&dir, tool, &files, &urls) {
            errors.push(format!("{tool}: {e}"));
        }
    }
    if let Some(ytdlp) = binary("yt-dlp", YTDLP).filter(|_| update) {
        let _ = Command::new(ytdlp).arg("-U").output();
    }
    errors
}

fn install(dir: &Path, tool: &str, files: &[String], urls: &[String]) -> Result<(), String> {
    let err = |e: std::io::Error| e.to_string();
    let work = dir.join(format!("{tool}.part"));
    let _ = fs::remove_dir_all(&work);
    fs::create_dir_all(&work).map_err(err)?;
    for (i, url) in urls.iter().enumerate() {
        let archive = work.join(format!("download-{i}"));
        if !fetch(url, &archive) {
            return Err(format!("couldn't download {url}"));
        }
        // bsdtar (macOS, Windows 10+) unpacks zip too; Linux only gets tar.xz archives
        if !Command::new("tar").arg("-xf").arg(&archive).arg("-C").arg(&work).status().is_ok_and(|s| s.success()) {
            return Err(format!("couldn't unpack {url}"));
        }
        fs::remove_file(archive).map_err(err)?;
    }
    for file in files {
        let found = find(&work, file).ok_or(format!("{file} not in the download"))?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&found, fs::Permissions::from_mode(0o755)).map_err(err)?;
        }
    }
    let target = dir.join(tool);
    // A single file here is the layout from older builds
    let _ = fs::remove_file(&target).or_else(|_| fs::remove_dir_all(&target));
    fs::rename(work, target).map_err(err)
}

/// Archives keep the programs in different subfolders.
fn find(dir: &Path, file: &str) -> Option<PathBuf> {
    let entries: Vec<_> = fs::read_dir(dir).ok()?.flatten().collect();
    // Check this folder before descending (yt-dlp's _internal holds thousands of files)
    entries.iter().find(|e| e.file_name() == file && e.path().is_file()).map(|e| e.path()).or_else(|| {
        entries.iter().filter(|e| e.path().is_dir() && e.file_name() != "_internal").find_map(|e| find(&e.path(), file))
    })
}
