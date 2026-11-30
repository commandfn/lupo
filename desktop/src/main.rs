// No console window next to the app on Windows
#![cfg_attr(windows, windows_subsystem = "windows")]

use gpui_kit::assets::IconName as Lucide;
use gpui_kit::component::{
    ActiveTheme as _, Icon, Selectable as _, Sizable as _, Theme, WindowExt as _,
    button::{Button, ButtonVariants as _},
    input::{Input, InputEvent, InputState},
    menu::{DropdownMenu as _, PopupMenu, PopupMenuItem},
    notification::Notification,
    progress::Progress,
    switch::Switch,
    tab::{Tab, TabBar},
};
use std::{borrow::Cow, path::PathBuf, process::Command, time::Duration};

#[cfg(test)]
mod check;
mod dialog;
mod download;
mod settings;
mod tools;

use download::{Handle, Shared, State};
use gpui_kit::{
    App, AppContext as _, Bounds, Context, Div, Entity, Hsla, FontWeight, InteractiveElement as _, IntoElement,
    MouseButton, ParentElement as _, PathPromptOptions, Render, SharedString,
    StatefulInteractiveElement as _, Styled as _, TitlebarOptions, WeakEntity, Window, WindowBounds,
    ObjectFit, StyledImage as _, WindowControlArea, WindowDecorations, WindowOptions, div, img,
    prelude::FluentBuilder as _, px, size,
};

fn main() {
    gpui_kit::application()
        .with_assets(gpui_kit::assets::AllAssets)
        .run(|cx| {
            gpui_kit::init(cx);
            cx.text_system()
                .add_fonts(FONTS.iter().map(|f| Cow::Borrowed(*f)).collect())
                .expect("bundled fonts load");
            Theme::sync_system_appearance(None, cx);
            settings::style_theme(cx);
            let options = WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(Bounds::centered(
                    None,
                    size(px(1040.), px(660.)),
                    cx,
                ))),
                // Narrower than the default width and the title bar runs out of room for its buttons
                window_min_size: Some(size(px(1040.), px(560.))),
                // Linux: no window-manager title bar over ours; gpui-component draws the resize borders
                window_decorations: cfg!(target_os = "linux").then_some(WindowDecorations::Client),
                // Lupo draws its own flat title bar; macOS keeps the rounded corners and shadow
                titlebar: Some(TitlebarOptions {
                    title: Some("Lupo".into()),
                    appears_transparent: true,
                    traffic_light_position: None,
                }),
                ..Default::default()
            };
            gpui_kit::open_window(options, cx, |window, cx| cx.new(|cx| Lupo::new(window, cx)))
                .expect("failed to open window");
        });
}

const FONTS: [&[u8]; 3] = [
    include_bytes!("../assets/fonts/IBMPlexMono-Regular.ttf"),
    include_bytes!("../assets/fonts/IBMPlexMono-Medium.ttf"),
    include_bytes!("../assets/fonts/IBMPlexMono-SemiBold.ttf"),
];

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Video,
    Audio,
}

impl Kind {
    fn label(self) -> &'static str {
        match self {
            Kind::Video => "video",
            Kind::Audio => "audio",
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Page {
    Downloads,
    Settings,
}

const KINDS: [&str; 2] = ["video", "audio"];
const QUALITIES: [&str; 8] = ["best", "2160p", "1440p", "1080p", "720p", "480p", "360p", "240p"];
const VIDEO_FORMATS: [&str; 3] = ["mp4", "webm", "mkv"];
const AUDIO_FORMATS: [&str; 6] = ["mp3", "m4a", "opus", "flac", "wav", "original"];
const TABS: [&str; 4] = ["all", "video", "audio", "playlists"];
const SORTS: [&str; 4] = ["newest", "oldest", "title", "size"];

/// "1080p" -> Some(1080), "best" -> None
fn height(quality: &str) -> Option<u32> {
    quality.trim_end_matches('p').parse().ok()
}

struct Item {
    /// Stays the same while rows are added and removed, unlike the index
    id: u64,
    /// `args` without the saved lookup, for a retry: the lookup's video links expire
    url_args: Vec<String>,
    url: String,
    kind: Kind,
    /// "1080p", "best", "192 kbps"... shown in the row
    quality: String,
    ext: &'static str,
    /// Name of the playlist this came from
    playlist: Option<SharedString>,
    args: Vec<String>,
    job: Shared,
    child: Option<Handle>,
    /// The finished toast was shown
    reported: bool,
}

impl Item {
    fn finished(&self) -> bool {
        matches!(self.job.lock().unwrap().state, State::Done(_) | State::Failed(_) | State::Stopped | State::Paused)
    }
}

pub struct Lupo {
    one_click: bool,
    kind: Kind,
    quality: &'static str,
    video_format: &'static str,
    audio_format: &'static str,
    save_to: PathBuf,
    tab: usize,
    items: Vec<Item>,
    settings: settings::Settings,
    page: Page,
    section: usize,
    pending: Option<dialog::Pending>,
    /// Lupo's yt-dlp copy has been installed or updated (or that failed and PATH is used)
    ytdlp_ready: bool,
    /// Download progress of yt-dlp, ffmpeg and Deno, shown in a toast while it is `Some`
    setup: tools::Report,
    setup_shown: bool,
    next_id: u64,
    search: Entity<InputState>,
    /// Lowercased search text, kept in sync with `search`
    query: String,
    sort: &'static str,
}

impl Lupo {
    fn new(window: &mut Window, cx: &mut Context<Self>) -> Self {
        let saved = settings::load();
        // Lookups from the last run; their video links have expired
        if let Some(dir) = download::info_dir() {
            let _ = std::fs::remove_dir_all(dir);
        }
        let pick = |key, choices: &[&'static str], default| settings::pick(&saved, key, choices, default);
        let home = PathBuf::from(std::env::var_os("HOME").or_else(|| std::env::var_os("USERPROFILE")).unwrap_or_default());
        let search = cx.new(|cx| InputState::new(window, cx).placeholder("search"));
        cx.subscribe_in(&search, window, |this, state, event: &InputEvent, _, cx| {
            if let InputEvent::Change = event {
                this.query = state.read(cx).value().to_lowercase();
                cx.notify();
            }
        })
        .detach();
        let this = Self {
            setup: tools::Report::default(),
            setup_shown: false,
            next_id: 0,
            search,
            query: String::new(),
            sort: "newest",
            one_click: saved.get("one_click").is_some_and(|v| v == "true"),
            kind: if pick("kind", &KINDS, "video") == "audio" { Kind::Audio } else { Kind::Video },
            quality: pick("quality", &QUALITIES, "1080p"),
            video_format: pick("video_format", &VIDEO_FORMATS, "mp4"),
            audio_format: pick("audio_format", &AUDIO_FORMATS, "mp3"),
            save_to: saved.get("save_to").map(PathBuf::from).filter(|p| p.is_dir()).unwrap_or(home.join("Downloads")),
            tab: 0,
            items: Vec::new(),
            settings: settings::Settings::from_saved(&saved),
            page: Page::Downloads,
            section: 0,
            pending: None,
            ytdlp_ready: false,
        };
        let (update_ytdlp, report) = (this.settings.update_ytdlp, this.setup.clone());
        let update = cx.background_executor().spawn(async move { tools::ensure(update_ytdlp, &report) });
        cx.spawn_in(window, async move |this, cx| {
            let outcome = update.await;
            this.update_in(cx, |this, window, cx| {
                this.ytdlp_ready = true;
                this.setup_finished(outcome, window, cx);
                this.pump();
                cx.notify();
            })
            .ok();
        })
        .detach();
        #[cfg(target_os = "macos")]
        window.set_native_titlebar_visibility(false);
        if this.settings.theme != "auto" {
            settings::apply_theme(this.settings.theme, window, cx);
        }
        // Copies download progress from the worker threads into the view
        cx.spawn_in(window, async move |this: WeakEntity<Lupo>, cx| {
            loop {
                cx.background_executor().timer(Duration::from_millis(250)).await;
                if this.update_in(cx, |this, window, cx| this.tick(window, cx)).is_err() {
                    break;
                }
            }
        })
        .detach();
        this
    }

    fn visible(&self) -> impl Iterator<Item = (usize, &Item)> {
        self.items.iter().enumerate().filter(move |(_, item)| match self.tab {
            1 => item.kind == Kind::Video,
            2 => item.kind == Kind::Audio,
            3 => item.playlist.is_some(),
            _ => true,
        } && (self.query.is_empty() || {
            let title = item.job.lock().unwrap().title.to_lowercase();
            title.contains(&self.query) || item.url.to_lowercase().contains(&self.query)
        }))
    }

    fn tick(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.setup.lock().unwrap().is_some() {
            if !self.setup_shown {
                self.setup_shown = true;
                window.push_notification(setup_toast(self.setup.clone()), cx);
            }
            // The toast reads `setup` when it draws
            window.refresh();
        }
        let mut changed = false;
        for item in self.items.iter_mut().filter(|i| i.child.is_some() && !i.reported) {
            changed = true;
            if !item.finished() {
                continue;
            }
            item.reported = true;
            let job = item.job.lock().unwrap();
            let title = if job.title.is_empty() { item.url.clone() } else { job.title.clone() };
            if let (State::Done(path), "show in folder") = (&job.state, self.settings.after_download) {
                reveal(path);
            }
            let note = match &job.state {
                State::Done(_) if self.settings.notify => toast(Lucide::CircleCheck, |t| t.success, Some("downloaded".into()), title),
                State::Failed(err) => toast(Lucide::CircleX, |t| t.danger, Some(title.into()), err.clone()),
                _ => continue,
            };
            // ponytail: in-app toast only; OS notifications need the app bundle (later)
            window.push_notification(note, cx);
        }
        self.pump();
        if changed {
            cx.notify();
        }
    }

    /// Starts queued downloads while fewer than "downloads at once" are running.
    fn pump(&mut self) {
        if !self.ytdlp_ready {
            return;
        }
        let limit: usize = self.settings.simultaneous.parse().unwrap_or(2);
        let mut running = self.items.iter().filter(|i| i.child.is_some() && !i.finished()).count();
        for item in self.items.iter_mut().filter(|i| i.child.is_none()) {
            if running >= limit {
                break;
            }
            item.child = Some(download::start(item.args.clone(), item.job.clone(), self.settings.keep_awake));
            running += 1;
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn enqueue(
        &mut self,
        url: String,
        kind: Kind,
        height: Option<u32>,
        thumb: Option<PathBuf>,
        info_json: Option<PathBuf>,
        playlist: Option<SharedString>,
    ) {
        let job = Shared::default();
        job.lock().unwrap().thumb = thumb;
        let audio = kind == Kind::Audio;
        let format = if audio { self.audio_format } else { self.video_format };
        let dir = match &playlist {
            Some(name) if self.settings.playlist_folder => self.save_to.join(download::safe_folder(name)),
            _ => self.save_to.clone(),
        };
        let mut req = download::Request { url: url.clone(), audio, height, format, dir, info_json: None };
        let url_args = download::args(&req, &self.settings);
        req.info_json = info_json;
        self.next_id += 1;
        self.items.insert(
            0,
            Item {
                quality: match (audio, height) {
                    (true, _) if format == "original" => "original".into(),
                    (true, _) => format!("{} kbps", self.settings.audio_bitrate),
                    (false, Some(h)) => format!("{h}p"),
                    (false, None) => "best".into(),
                },
                ext: format,
                playlist,
                args: download::args(&req, &self.settings),
                url_args,
                id: self.next_id,
                url,
                kind,
                job,
                child: None,
                reported: false,
            },
        );
        self.pump();
    }

    /// Smart mode on: download right away with the toolbar choices. Off: open the dialog first.
    fn paste(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let text = cx.read_from_clipboard().and_then(|c| c.text()).unwrap_or_default();
        let urls: Vec<String> = text
            .split_whitespace()
            .filter(|w| w.starts_with("https://") || w.starts_with("http://"))
            .map(String::from)
            .collect();
        match &urls[..] {
            [] => window.push_notification(toast(Lucide::TriangleAlert, |t| t.warning, None, "copy a video link first, then press paste link"), cx),
            [url] if !self.one_click => self.open_dialog(url.clone(), cx),
            _ => {
                for url in urls {
                    if looks_like_playlist(&url) {
                        self.queue_playlist(url, window, cx);
                    } else {
                        self.enqueue(url, self.kind, height(self.quality).filter(|_| self.kind == Kind::Video), None, None, None);
                    }
                }
            }
        }
        cx.notify();
    }

    /// Smart mode: read the playlist, then queue every entry with the toolbar's choices.
    fn queue_playlist(&mut self, url: String, window: &mut Window, cx: &mut Context<Self>) {
        window.push_notification(toast(Lucide::Info, |t| t.info, None, "reading the playlist…"), cx);
        let cookies = self.settings.cookies_from;
        let fetch = cx.background_executor().spawn(async move { download::lookup(&url, cookies).map(|f| (url, f)) });
        cx.spawn_in(window, async move |this, cx| {
            let result = fetch.await;
            this.update_in(cx, |this, window, cx| {
                let h = height(this.quality).filter(|_| this.kind == Kind::Video);
                match result {
                    Ok((_, download::Fetched::Playlist(list))) => {
                        let name: SharedString = list.title.into();
                        for entry in list.entries.into_iter().rev() {
                            this.enqueue(entry.url, this.kind, h, None, None, Some(name.clone()));
                        }
                    }
                    Ok((url, download::Fetched::Video(v))) => this.enqueue(url, this.kind, h, v.thumb, v.info_json, None),
                    Err(err) => window.push_notification(toast(Lucide::CircleX, |t| t.danger, None, err), cx),
                }
                cx.notify();
            })
            .ok();
        })
        .detach();
    }

    fn choose_folder(&mut self, cx: &mut Context<Self>) {
        let picked = cx.prompt_for_paths(PathPromptOptions {
            files: false,
            directories: true,
            multiple: false,
            prompt: Some("save here".into()),
        });
        cx.spawn(async move |this, cx| {
            if let Ok(Ok(Some(mut dirs))) = picked.await
                && let Some(dir) = dirs.pop()
            {
                this.update(cx, |this, cx| {
                    this.save_to = dir;
                    this.save();
                    cx.notify();
                })
                .ok();
            }
        })
        .detach();
    }

    fn folder_name(&self) -> SharedString {
        self.save_to.file_name().map_or("…".into(), |n| n.to_string_lossy().into_owned().into())
    }
}

/// 16:9 thumbnail, or a play / music icon until one has loaded.
pub(crate) fn thumb_box(thumb: Option<PathBuf>, kind: Kind, width: f32, cx: &App) -> Div {
    let theme = cx.theme();
    div()
        .w(px(width))
        .h(px(width * 9. / 16.))
        .flex_shrink_0()
        .overflow_hidden()
        .rounded(theme.radius)
        .bg(theme.secondary)
        .border_1()
        .border_color(theme.border)
        .flex()
        .items_center()
        .justify_center()
        .text_color(theme.muted_foreground)
        .map(|b| match thumb {
            Some(path) => b.child(img(path).size_full().object_fit(ObjectFit::Cover)),
            None => b.child(Icon::new(match kind {
                Kind::Video => Lucide::Play,
                Kind::Audio => Lucide::Music,
            })),
        })
}

/// Playlist, album or channel links, read before downloading in smart mode.
fn looks_like_playlist(url: &str) -> bool {
    ["list=", "/playlist", "/sets/", "/album/", "/@", "/channel/", "/c/", "/user/"].iter().any(|p| url.contains(p))
}

/// Shows the file in Finder / Explorer.
/// One toast for the whole setup, updated in place while yt-dlp, ffmpeg or Deno download.
fn setup_toast(report: tools::Report) -> Notification {
    Notification::new().id::<tools::Status>().autohide(false).content(move |_, _, cx| {
        let status = report.lock().unwrap().clone().unwrap_or_default();
        let muted = cx.theme().muted_foreground;
        div()
            .flex()
            .flex_col()
            .gap_2()
            .text_sm()
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap_2()
                    .child(Icon::new(Lucide::Download).text_color(muted))
                    .child(status.text)
                    .child(div().flex_1())
                    .children(status.percent.map(|p| div().text_color(muted).child(format!("{p:.0}%")))),
            )
            .children(status.percent.map(|p| Progress::new("setup-progress").value(p)))
            .into_any_element()
    })
}

/// A toast with its icon centered on the first line. The built-in type icons sit at a
/// fixed offset that lands below a single line of text.
fn toast(icon: Lucide, color: fn(&Theme) -> Hsla, title: Option<SharedString>, message: impl Into<SharedString>) -> Notification {
    let message = message.into();
    Notification::new().content(move |_, _, cx| {
        let (first, rest) = match &title {
            Some(t) => (div().font_weight(FontWeight::SEMIBOLD).child(t.clone()), Some(message.clone())),
            None => (div().child(message.clone()), None),
        };
        div()
            .flex()
            .flex_col()
            .text_sm()
            .child(div().flex().items_center().gap_2().child(Icon::new(icon).text_color(color(cx.theme()))).child(first))
            .when_some(rest, |d, m| d.child(div().pl_6().child(m)))
            .into_any_element()
    })
}

fn reveal(path: &std::path::Path) {
    // Deleted since the last render: Finder would follow it into the Trash, so open the folder instead
    let path = if path.exists() { path } else { path.parent().unwrap_or(path) };
    #[cfg(target_os = "macos")]
    let _ = Command::new("open").arg("-R").arg(path).spawn();
    #[cfg(windows)]
    let _ = Command::new("explorer").arg(format!("/select,{}", path.display())).spawn();
    #[cfg(all(unix, not(target_os = "macos")))]
    let _ = Command::new("xdg-open").arg(path.parent().unwrap_or(path)).spawn();
}

/// Dimmed backdrop with a centered panel; a click outside the panel calls `close`.
pub(crate) fn modal(panel: Div, close: fn(&mut Lupo), cx: &mut Context<Lupo>) -> Div {
    let theme = cx.theme();
    div()
        .absolute()
        .inset_0()
        .flex()
        .items_center()
        .justify_center()
        .bg(theme.overlay)
        .on_mouse_down(
            MouseButton::Left,
            cx.listener(move |this, _, _, cx| {
                close(this);
                cx.notify();
            }),
        )
        .child(
            panel
                .max_w_full()
                .overflow_hidden()
                .rounded(theme.radius_lg)
                .border_1()
                .border_color(theme.border)
                .bg(theme.background)
                .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation()),
        )
}

/// A 4K-style toolbar picker: dim label, bright value, caret, popup menu of choices.
#[allow(clippy::too_many_arguments)]
pub(crate) fn picker(
    id: &'static str,
    label: &'static str,
    value: SharedString,
    choices: &'static [&'static str],
    current: &'static str,
    view: WeakEntity<Lupo>,
    apply: fn(&mut Lupo, &'static str),
    cx: &App,
) -> impl IntoElement {
    let muted = cx.theme().muted_foreground;
    Button::new(id)
        .ghost()
        .small()
        .dropdown_caret(true)
        .child(div().text_color(muted).child(label))
        // The button's gap is narrower than a space; ml_1 makes "label value" read as two words
        .child(div().ml_1().child(value))
        .dropdown_menu(move |mut menu: PopupMenu, _, _| {
            for &choice in choices {
                let view = view.clone();
                menu = menu.item(
                    PopupMenuItem::new(choice)
                        .checked(choice == current)
                        .on_click(move |_, _, cx| {
                            view.update(cx, |this, cx| {
                                apply(this, choice);
                                this.save();
                                cx.notify();
                            })
                            .ok();
                        }),
                );
            }
            menu
        })
}

fn duration(seconds: f64) -> String {
    let s = seconds as u64;
    let (h, m, s) = (s / 3600, s / 60 % 60, s % 60);
    if h > 0 { format!("{h}:{m:02}:{s:02}") } else { format!("{m:02}:{s:02}") }
}

fn bytes(b: f64) -> String {
    match b {
        b if b >= 1e9 => format!("{:.1} GB", b / 1e9),
        b if b >= 1e6 => format!("{:.1} MB", b / 1e6),
        b => format!("{:.0} KB", b / 1e3),
    }
}

fn time_left(seconds: f64) -> String {
    match seconds as u64 {
        s if s >= 3600 => format!("{}h {}m left", s / 3600, s / 60 % 60),
        s if s >= 60 => format!("{} min left", s.div_ceil(60)),
        s => format!("{s}s left"),
    }
}

impl Lupo {
    fn toolbar(&self, cx: &mut Context<Self>) -> Div {
        let view = cx.entity().downgrade();
        let (formats, format): (&'static [&'static str], _) = match self.kind {
            Kind::Video => (&VIDEO_FORMATS, self.video_format),
            Kind::Audio => (&AUDIO_FORMATS, self.audio_format),
        };
        div()
            .flex()
            .items_center()
            .gap_1()
            // Lives in the title bar: keep clicks on these from starting a window drag
            // (occlude does it on Windows, stop_propagation on macOS and Linux)
            .occlude()
            .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
            .child(
                Button::new("paste")
                    .outline()
                    .icon(Lucide::ClipboardPaste)
                    .label("paste link")
                    .w(px(140.))
                    .mr_2()
                    .on_click(cx.listener(|this, _, window, cx| this.paste(window, cx))),
            )
            .child(
                Switch::new("one-click")
                    .checked(self.one_click)
                    .tooltip("smart mode: paste link downloads right away with these settings, no dialog")
                    .on_change(cx.listener(|this, on: &bool, _, cx| {
                        this.one_click = *on;
                        this.save();
                        cx.notify();
                    })),
            )
            // Smart mode downloads with these right away; otherwise they are the dialog's starting choices
            .map(|bar| {
                bar.child(picker(
                    "kind",
                    "download",
                    self.kind.label().into(),
                    &KINDS,
                    self.kind.label(),
                    view.clone(),
                    |this, v| this.kind = if v == "audio" { Kind::Audio } else { Kind::Video },
                    cx,
                ))
                .when(self.kind == Kind::Video, |bar| {
                    bar.child(picker(
                        "quality",
                        "quality",
                        self.quality.into(),
                        &QUALITIES,
                        self.quality,
                        view.clone(),
                        |this, v| this.quality = v,
                        cx,
                    ))
                })
                .child(picker(
                    "format",
                    "format",
                    format.into(),
                    formats,
                    format,
                    view.clone(),
                    |this, v| match this.kind {
                        Kind::Video => this.video_format = v,
                        Kind::Audio => this.audio_format = v,
                    },
                    cx,
                ))
            })
            .child(
                Button::new("save-to")
                    .ghost()
                    .small()
                    .icon(Lucide::Folder)
                    .child(div().text_color(cx.theme().muted_foreground).child("save to"))
                    .child(div().ml_1().child(self.folder_name()))
                    .tooltip(self.save_to.display().to_string())
                    .on_click(cx.listener(|this, _, _, cx| this.choose_folder(cx))),
            )
    }

    fn row(&self, ix: usize, item: &Item, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        let job = item.job.lock().unwrap();
        let title = if job.title.is_empty() { item.url.clone() } else { job.title.clone() };
        let (meta, failed) = match &job.state {
            State::Queued if !self.ytdlp_ready => ("getting yt-dlp and ffmpeg ready (first start takes a minute)…".to_string(), false),
            State::Queued => ("waiting for a free slot".to_string(), false),
            State::Running if job.total.is_none() && job.done == 0. => ("starting…".into(), false),
            State::Running => {
                let mut m = vec![match job.total {
                    Some(t) if t > 0. => format!("{:.0}% · {} of {}", job.done / t * 100., bytes(job.done), bytes(t)),
                    _ => bytes(job.done),
                }];
                m.extend(job.eta.map(time_left));
                m.extend(job.speed.map(|s| format!("{}/s", bytes(s))));
                (m.join(" · "), false)
            }
            State::Done(path) if !path.exists() => ("file was moved or deleted".into(), false),
            State::Done(_) => {
                let mut m: Vec<String> = job.seconds.map(duration).into_iter().collect();
                m.extend(job.total.map(bytes));
                m.extend([item.ext.to_uppercase(), item.quality.clone()]);
                if !job.uploader.is_empty() {
                    m.push(job.uploader.clone());
                }
                (m.join(" · "), false)
            }
            State::Failed(err) => (err.clone(), true),
            State::Stopped => ("stopped".into(), false),
            State::Paused => match job.total {
                Some(t) if t > 0. => (format!("paused · {:.0}% · {} of {}", job.done / t * 100., bytes(job.done), bytes(t)), false),
                _ => ("paused".into(), false),
            },
        };
        let progress = match job.state {
            State::Running | State::Paused => Some(job.total.filter(|t| *t > 0.).map_or(0., |t| job.done / t * 100.)),
            _ => None,
        };
        let done_file = match &job.state {
            State::Done(path) => Some(path.clone()).filter(|p| p.exists()),
            _ => None,
        };
        let meta = match (&item.playlist, failed) {
            (Some(name), false) => format!("{meta} · {name}"),
            _ => meta,
        };
        let busy = matches!(job.state, State::Queued | State::Running);
        let id = item.id;
        let running = matches!(job.state, State::Running);
        let paused = matches!(job.state, State::Paused);
        let menu_items = [
            ("cancel", Lucide::CircleX, busy || paused),
            ("pause", Lucide::CirclePause, running),
            ("resume", Lucide::Play, paused || matches!(job.state, State::Stopped)),
            ("stop and save", Lucide::Save, running && job.live && cfg!(unix)),
        ];
        let thumb = job.thumb.clone();
        drop(job);

        let action = if busy {
            Button::new(("stop", ix)).outline().icon(Lucide::Square).label("stop").w(px(140.)).on_click(cx.listener(
                move |this, _, _, cx| {
                    this.job_action(id, "stop");
                    cx.notify();
                },
            ))
        } else if let Some(path) = done_file.clone() {
            Button::new(("show", ix))
                .outline()
                .icon(Lucide::FolderOpen)
                .label("open folder")
                .w(px(140.))
                .on_click(move |_, _, _| reveal(&path))
        } else {
            Button::new(("retry", ix))
                .outline()
                .icon(if paused { Lucide::Play } else { Lucide::RotateCw })
                .label(if paused { "resume" } else { "try again" })
                .w(px(140.))
                .on_click(cx.listener(move |this, _, _, cx| {
                    this.job_action(id, "resume");
                    cx.notify();
                }))
        };
        let view = cx.entity().downgrade();
        let more = Button::new(("more", ix)).ghost().icon(Lucide::EllipsisVertical).dropdown_menu(move |mut menu: PopupMenu, _, _| {
            let item = |label: &'static str, icon: Lucide, on: bool| {
                let view = view.clone();
                PopupMenuItem::new(label).icon(icon).disabled(!on).on_click(move |_, _, cx| {
                    view.update(cx, |this, cx| {
                        this.job_action(id, label);
                        cx.notify();
                    })
                    .ok();
                })
            };
            for (label, icon, on) in menu_items {
                menu = menu.item(item(label, icon, on));
            }
            menu.separator().item(item("remove from list", Lucide::ListX, true))
        });

        div()
            .id(("row", ix))
            .flex()
            .items_center()
            .gap_3()
            .px_3()
            .py_2p5()
            .rounded(theme.radius_lg)
            .border_1()
            .border_color(theme.border)
            .hover(|s| s.bg(theme.secondary))
            .child(thumb_box(thumb, item.kind, 96., cx))
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap_1()
                    .flex_1()
                    .min_w_0()
                    .child(div().text_sm().font_weight(FontWeight::MEDIUM).truncate().child(title))
                    .child(
                        div()
                            .text_xs()
                            .text_color(if failed { theme.danger } else { theme.muted_foreground })
                            .truncate()
                            .child(meta),
                    )
                    .when_some(progress, |col, p| col.child(Progress::new(("progress", ix)).value(p as f32))),
            )
            .child(more)
            .child(action)
    }

    /// Replaces the setup toast with what happened; says nothing when nothing changed.
    fn setup_finished(&mut self, outcome: tools::Outcome, window: &mut Window, cx: &mut Context<Self>) {
        self.setup.lock().unwrap().take();
        for err in &outcome.errors {
            eprintln!("tools: {err}");
        }
        let note = if let Some(err) = outcome.errors.first() {
            toast(Lucide::CircleX, |t| t.danger, Some("couldn't get the download tools".into()), err.clone())
        } else if let Some(v) = outcome.updated_to {
            toast(Lucide::CircleCheck, |t| t.success, None, format!("yt-dlp updated to {v}"))
        } else if !outcome.installed.is_empty() {
            toast(Lucide::CircleCheck, |t| t.success, None, format!("{} ready", outcome.installed.join(", ")))
        } else {
            if self.setup_shown {
                window.remove_notification::<tools::Status>(cx);
            }
            return;
        };
        window.push_notification(note.id::<tools::Status>(), cx);
    }

    /// Starts an item again; yt-dlp continues any partial files.
    fn restart(&mut self, ix: usize) {
        let item = &mut self.items[ix];
        item.args = item.url_args.clone();
        let (thumb, title) = {
            let old = item.job.lock().unwrap();
            (old.thumb.clone(), old.title.clone())
        };
        (item.job, item.child, item.reported) = (Shared::default(), None, false);
        let mut job = item.job.lock().unwrap();
        (job.thumb, job.title) = (thumb, title);
        drop(job);
        self.pump();
    }

    /// The row's buttons and ⋮ menu. Takes the item's id: rows can move between drawing and the click.
    fn job_action(&mut self, id: u64, action: &str) {
        let Some(ix) = self.items.iter().position(|i| i.id == id) else { return };
        let item = &mut self.items[ix];
        match (action, &item.child) {
            ("resume", _) => return self.restart(ix),
            ("remove from list", child) => {
                if let Some(child) = child {
                    download::stop(child, &item.job);
                }
                self.items.remove(ix);
                return;
            }
            ("cancel", Some(child)) => download::cancel(child, &item.job),
            ("stop", Some(child)) => download::stop(child, &item.job),
            ("pause", Some(child)) => download::pause(child, &item.job),
            ("stop and save", Some(child)) => download::stop_and_save(child),
            ("cancel" | "stop", None) => item.job.lock().unwrap().state = State::Stopped,
            _ => {}
        }
        // Keeps pump() from starting it again
        item.child.get_or_insert_default();
    }
}

impl Lupo {
    fn downloads_page(&self, cx: &mut Context<Self>) -> Div {
        let count = self.visible().count();
        let mut ixs: Vec<usize> = self.visible().map(|(ix, _)| ix).collect();
        // Items are stored newest first
        match self.sort {
            "oldest" => ixs.reverse(),
            "title" => ixs.sort_by_cached_key(|&ix| self.items[ix].job.lock().unwrap().title.to_lowercase()),
            "size" => ixs.sort_by(|&a, &b| {
                let size = |ix: usize| self.items[ix].job.lock().unwrap().total.unwrap_or(0.);
                size(b).total_cmp(&size(a))
            }),
            _ => {}
        }
        let rows: Vec<_> = ixs.into_iter().map(|ix| self.row(ix, &self.items[ix], cx).into_any_element()).collect();
        div()
            .size_full()
            .flex()
            .flex_col()
            .child(
                div()
                    .flex()
                    .items_center()
                    .px_4()
                    .pt_1()
                    .child(
                        TabBar::new("tabs")
                            .underline()
                            .selected_index(self.tab)
                            .on_click(cx.listener(|this, ix: &usize, _, cx| {
                                this.tab = *ix;
                                cx.notify();
                            }))
                            .children(TABS.iter().map(|t| Tab::new().label(*t))),
                    )
                    .child(div().flex_1())
                    .child(
                        div()
                            .text_xs()
                            .text_color(cx.theme().muted_foreground)
                            .child(format!("{count} item{}", if count == 1 { "" } else { "s" })),
                    )
                    .child(
                        Input::new(&self.search)
                            .small()
                            .appearance(false)
                            .cleanable(true)
                            .prefix(Icon::new(Lucide::Search).small().text_color(cx.theme().muted_foreground))
                            .w(px(180.))
                            .ml_2(),
                    )
                    .child(picker("sort", "sort", self.sort.into(), &SORTS, self.sort, cx.entity().downgrade(), |this, v| this.sort = v, cx)),
            )
            .child(
                div()
                    .id("list")
                    .flex_1()
                    .overflow_y_scroll()
                    .px_4()
                    .py_3()
                    .flex()
                    .flex_col()
                    .gap_2()
                    .children(rows)
                    .when(count == 0, |list| {
                        list.items_center().justify_center().child(
                            div()
                                .text_base()
                                .text_color(cx.theme().muted_foreground)
                                .child(if !self.query.is_empty() {
                                    "nothing matches the search"
                                } else if self.tab == 3 {
                                    "paste a playlist link to download all of its videos"
                                } else {
                                    "copy a link, then press paste link"
                                }),
                        )
                    }),
            )
    }

    /// Flat title bar: drag area plus minimize, zoom and close.
    /// The only bar: the downloads toolbar (or the settings breadcrumb), a drag area, and window buttons.
    fn title_bar(&self, cx: &mut Context<Self>) -> Div {
        let toolbar = (self.page == Page::Downloads).then(|| self.toolbar(cx));
        let theme = cx.theme();
        // A child icon instead of .icon(), so the icon keeps its own size
        let control = |id: &'static str, icon: Lucide| Button::new(id).ghost().w(px(32.)).h(px(28.)).child(Icon::new(icon).with_size(px(14.)));
        div()
            .h(px(48.))
            .flex_shrink_0()
            .flex()
            .items_center()
            .pl_3()
            .pr_2()
            .border_b_1()
            .border_color(theme.border)
            // Windows moves the window itself from a marked area; macOS and Linux need the call
            .window_control_area(WindowControlArea::Drag)
            .on_mouse_down(MouseButton::Left, |_, window, _| window.start_window_move())
            .when(self.page == Page::Settings, |bar| {
                bar.child(
                    div()
                        .occlude()
                        .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
                        .mr_2()
                        .child(control("back", Lucide::ArrowLeft).tooltip("back to downloads").on_click(cx.listener(|this, _, _, cx| {
                            this.page = Page::Downloads;
                            cx.notify();
                        }))),
                )
            })
            .when(self.page == Page::Settings, |bar| {
                bar.child(div().text_sm().font_weight(FontWeight::SEMIBOLD).child("lupo"))
                    .child(div().text_sm().text_color(theme.muted_foreground).px_2().child("/"))
                    .child(div().text_sm().text_color(theme.muted_foreground).child("settings"))
            })
            .children(toolbar)
            .child(div().flex_1())
            .child(
                div()
                    .flex()
                    .gap_1()
                    // Keep clicks on the buttons from starting a window drag
                    .occlude()
                    .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
                    .child(
                        control("settings", Lucide::SlidersHorizontal)
                            .tooltip("settings")
                            .selected(self.page == Page::Settings)
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.page = if this.page == Page::Settings { Page::Downloads } else { Page::Settings };
                                cx.notify();
                            })),
                    )
                    // The marked areas are for Windows, which handles these three itself
                    // (its zoom_window can maximize but not restore)
                    .child(div().window_control_area(WindowControlArea::Min).child(control("minimize", Lucide::Minus).on_click(|_, window, _| window.minimize_window())))
                    .child(div().window_control_area(WindowControlArea::Max).child(control("zoom", Lucide::Maximize2).on_click(|_, window, _| window.zoom_window())))
                    .child(div().window_control_area(WindowControlArea::Close).child(control("close", Lucide::X).on_click(|_, _, cx| cx.quit()))),
            )
    }
}

impl Render for Lupo {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let title_bar = self.title_bar(cx);
        let page = match self.page {
            Page::Downloads => self.downloads_page(cx),
            Page::Settings => self.settings_page(cx),
        };
        let dialog = self.pending.is_some().then(|| self.dialog(cx));
        div()
            .size_full()
            .relative()
            .flex()
            .bg(cx.theme().background)
            .text_color(cx.theme().foreground)
            .child(div().flex_1().min_w_0().flex().flex_col().child(title_bar).child(div().flex_1().min_h_0().child(page)))
            .children(dialog)
    }
}
