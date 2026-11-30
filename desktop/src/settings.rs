use gpui_kit::assets::IconName as Lucide;
use gpui_kit::component::{
    ActiveTheme as _, Icon, Selectable as _, Theme, ThemeMode,
    button::{Button, ButtonVariants as _},
    menu::{DropdownMenu as _, PopupMenu, PopupMenuItem},
    switch::Switch,
};
use gpui_kit::{
    App, Context, Div, FontWeight, InteractiveElement as _, IntoElement, ParentElement as _,
    StatefulInteractiveElement as _, Styled as _, WeakEntity, Window, div, prelude::FluentBuilder as _, px,
};

use crate::{
    Lupo,
    i18n::{self, LANGUAGES, t},
};

/// Same choices as the web app's settings, so both send the same options to yt-dlp.
#[derive(Debug, PartialEq)]
pub struct Settings {
    pub theme: &'static str,
    pub filename: &'static str,
    pub codec: &'static str,
    pub mute_video: bool,
    pub subtitles: &'static str,
    pub sponsorblock: &'static str,
    pub audio_bitrate: &'static str,
    pub loudnorm: bool,
    pub embed_metadata: bool,
    pub embed_thumbnail: bool,
    pub embed_chapters: bool,
    pub simultaneous: &'static str,
    pub keep_awake: bool,
    pub cookies_from: &'static str,
    pub notify: bool,
    pub after_download: &'static str,
    pub playlist_folder: bool,
    pub speed_limit: &'static str,
    pub fragments: &'static str,
    pub ip_version: &'static str,
    pub file_date: &'static str,
    pub write_thumbnail: bool,
    pub update_ytdlp: bool,
    pub language: &'static str,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            theme: "auto",
            filename: "title",
            codec: "h264",
            mute_video: false,
            subtitles: "none",
            sponsorblock: "keep",
            audio_bitrate: "192",
            loudnorm: false,
            embed_metadata: true,
            embed_thumbnail: false,
            embed_chapters: true,
            simultaneous: "2",
            keep_awake: true,
            cookies_from: "none",
            notify: true,
            after_download: "nothing",
            playlist_folder: true,
            speed_limit: "no limit",
            fragments: "1",
            ip_version: "auto",
            file_date: "download time",
            write_thumbnail: false,
            update_ytdlp: true,
            language: "english",
        }
    }
}

const SECTIONS: [&str; 4] = ["general", "downloads", "metadata", "advanced"];
const THEMES: [&str; 3] = ["auto", "light", "dark"];
const FILENAMES: [&str; 4] = ["title", "uploader - title", "date - title", "title [id]"];
const AFTER: [&str; 2] = ["nothing", "show in folder"];
const LIMITS: [&str; 5] = ["no limit", "1 MB/s", "5 MB/s", "10 MB/s", "50 MB/s"];
const FRAGMENTS: [&str; 4] = ["1", "4", "8", "16"];
const IPS: [&str; 3] = ["auto", "ipv4", "ipv6"];
const DATES: [&str; 2] = ["download time", "upload date"];
const CODECS: [&str; 4] = ["h264", "h265", "av1", "vp9"];
const SPONSOR: [&str; 3] = ["keep", "mark as chapters", "remove"];
const BITRATES: [&str; 5] = ["320", "256", "192", "128", "96"];
const SIMULTANEOUS: [&str; 5] = ["1", "2", "4", "6", "8"];
const SUBTITLES: [&str; 16] = [
    "none", "all", "english", "tiếng việt", "español", "français", "deutsch", "português",
    "русский", "日本語", "한국어", "中文", "indonesia", "ไทย", "हिन्दी", "العربية",
];
/// yt-dlp language codes, in the same order as SUBTITLES
const SUBTITLE_CODES: [&str; 16] = [
    "none", "all", "en", "vi", "es", "fr", "de", "pt", "ru", "ja", "ko", "zh", "id", "th", "hi", "ar",
];
const BROWSERS: [&str; 6] = ["none", "chrome", "safari", "firefox", "edge", "brave"];

pub fn subtitle_code(name: &str) -> &'static str {
    SUBTITLES.iter().position(|s| *s == name).map_or("none", |i| SUBTITLE_CODES[i])
}

/// The saved file is `key=value` lines; values are only ever matched against the tables above.
pub type Saved = std::collections::HashMap<String, String>;

/// Where Lupo keeps its settings and its own copy of yt-dlp.
pub fn app_dir() -> Option<std::path::PathBuf> {
    // On Windows a HOME set by Git or MSYS must not move the app folder
    let home = std::path::PathBuf::from(std::env::var_os(if cfg!(windows) { "APPDATA" } else { "HOME" })?);
    Some(if cfg!(target_os = "macos") {
        home.join("Library/Application Support/Lupo")
    } else if cfg!(windows) {
        home.join("Lupo")
    } else {
        home.join(".config/lupo")
    })
}

fn settings_path() -> Option<std::path::PathBuf> {
    Some(app_dir()?.join("settings.txt"))
}

pub fn load() -> Saved {
    parse(&settings_path().and_then(|p| std::fs::read_to_string(p).ok()).unwrap_or_default())
}

/// The saved value if it is one of `choices`, else `default`.
pub fn pick(saved: &Saved, key: &str, choices: &[&'static str], default: &'static str) -> &'static str {
    saved.get(key).and_then(|v| choices.iter().find(|c| *c == v)).copied().unwrap_or(default)
}

fn flag(saved: &Saved, key: &str, default: bool) -> bool {
    saved.get(key).map_or(default, |v| v == "true")
}

impl Settings {
    pub fn from_saved(saved: &Saved) -> Self {
        let d = Self::default();
        Self {
            theme: pick(saved, "theme", &THEMES, d.theme),
            filename: pick(saved, "filename", &FILENAMES, d.filename),
            codec: pick(saved, "codec", &CODECS, d.codec),
            mute_video: flag(saved, "mute_video", d.mute_video),
            subtitles: pick(saved, "subtitles", &SUBTITLES, d.subtitles),
            sponsorblock: pick(saved, "sponsorblock", &SPONSOR, d.sponsorblock),
            audio_bitrate: pick(saved, "audio_bitrate", &BITRATES, d.audio_bitrate),
            loudnorm: flag(saved, "loudnorm", d.loudnorm),
            embed_metadata: flag(saved, "embed_metadata", d.embed_metadata),
            embed_thumbnail: flag(saved, "embed_thumbnail", d.embed_thumbnail),
            embed_chapters: flag(saved, "embed_chapters", d.embed_chapters),
            simultaneous: pick(saved, "simultaneous", &SIMULTANEOUS, d.simultaneous),
            keep_awake: flag(saved, "keep_awake", d.keep_awake),
            cookies_from: pick(saved, "cookies_from", &BROWSERS, d.cookies_from),
            notify: flag(saved, "notify", d.notify),
            after_download: pick(saved, "after_download", &AFTER, d.after_download),
            playlist_folder: flag(saved, "playlist_folder", d.playlist_folder),
            speed_limit: pick(saved, "speed_limit", &LIMITS, d.speed_limit),
            fragments: pick(saved, "fragments", &FRAGMENTS, d.fragments),
            ip_version: pick(saved, "ip_version", &IPS, d.ip_version),
            file_date: pick(saved, "file_date", &DATES, d.file_date),
            write_thumbnail: flag(saved, "write_thumbnail", d.write_thumbnail),
            update_ytdlp: flag(saved, "update_ytdlp", d.update_ytdlp),
            language: pick(saved, "language", &LANGUAGES, d.language),
        }
    }
}

impl Settings {
    /// The `key=value` lines `from_saved` reads back.
    fn text(&self) -> String {
        let s = self;
        format!(
            "theme={}\nfilename={}\ncodec={}\nmute_video={}\nsubtitles={}\nsponsorblock={}\naudio_bitrate={}\nloudnorm={}\nembed_metadata={}\nembed_thumbnail={}\nembed_chapters={}\nsimultaneous={}\nkeep_awake={}\ncookies_from={}\nnotify={}\nafter_download={}\nplaylist_folder={}\nspeed_limit={}\nfragments={}\nip_version={}\nfile_date={}\nwrite_thumbnail={}\nupdate_ytdlp={}\nlanguage={}\n",
            s.theme, s.filename, s.codec, s.mute_video, s.subtitles, s.sponsorblock, s.audio_bitrate, s.loudnorm,
            s.embed_metadata, s.embed_thumbnail, s.embed_chapters, s.simultaneous, s.keep_awake,
            s.cookies_from, s.notify, s.after_download, s.playlist_folder, s.speed_limit, s.fragments,
            s.ip_version, s.file_date, s.write_thumbnail, s.update_ytdlp, s.language,
        )
    }
}

fn parse(text: &str) -> Saved {
    text.lines().filter_map(|l| l.split_once('=')).map(|(k, v)| (k.into(), v.into())).collect()
}

impl Lupo {
    /// Writes the settings and the toolbar choices; called after every change.
    pub fn save(&self) {
        // A folder name with a line break would split its line and could set other keys
        let save_to = self.save_to.to_string_lossy();
        let save_to = if save_to.contains(['\n', '\r']) { "".into() } else { save_to };
        let text = format!(
            "{}one_click={}\nkind={}\nquality={}\nvideo_format={}\naudio_format={}\nsave_to={save_to}\n",
            self.settings.text(),
            self.one_click,
            self.kind.label(),
            self.quality,
            self.video_format,
            self.audio_format,
        );
        if let Some(path) = settings_path() {
            if let Some(dir) = path.parent() {
                std::fs::create_dir_all(dir).ok();
            }
            std::fs::write(path, text).ok();
        }
    }
}

fn section_icon(ix: usize) -> Icon {
    Icon::new(match ix {
        0 => Lucide::SunMoon,
        1 => Lucide::Download,
        2 => Lucide::Tag,
        _ => Lucide::SlidersHorizontal,
    })
}

/// IBM Plex Mono and flat corners on top of whichever light or dark palette is active.
pub fn style_theme(cx: &mut App) {
    let theme = Theme::global_mut(cx);
    theme.font_family = "IBM Plex Mono".into();
    theme.mono_font_family = "IBM Plex Mono".into();
    theme.font_size = px(13.);
    // At 4px and up gpui draws the switches as pills
    theme.radius = px(4.);
    theme.radius_lg = px(6.);
    theme.shadow = false;
}

pub fn apply_theme(choice: &str, window: &mut Window, cx: &mut App) {
    match choice {
        "light" => Theme::change(ThemeMode::Light, Some(window), cx),
        "dark" => Theme::change(ThemeMode::Dark, Some(window), cx),
        _ => Theme::sync_system_appearance(Some(window), cx),
    }
    style_theme(cx);
    window.refresh();
}

type Apply = fn(&mut Lupo, &'static str, &mut Window, &mut Context<Lupo>);

/// A bordered dropdown showing the current value.
fn select(
    id: &'static str,
    choices: &'static [&'static str],
    current: &'static str,
    view: WeakEntity<Lupo>,
    apply: Apply,
) -> impl IntoElement {
    Button::new(id)
        .outline()
        .dropdown_caret(true)
        .label(t(current))
        .min_w(px(160.))
        .dropdown_menu(move |mut menu: PopupMenu, _, _| {
            for &choice in choices {
                let view = view.clone();
                menu = menu.item(PopupMenuItem::new(t(choice)).checked(choice == current).on_click(move |_, window, cx| {
                    view.update(cx, |this, cx| {
                        apply(this, choice, window, cx);
                        this.save();
                        cx.notify();
                    })
                    .ok();
                }));
            }
            menu
        })
}

/// Bold label, the control under it, then a muted hint.
fn field(title: &str, hint: &str, control: impl IntoElement, cx: &App) -> Div {
    div()
        .flex()
        .flex_col()
        .items_start()
        .gap_2()
        .child(div().font_weight(FontWeight::SEMIBOLD).child(title.to_string()))
        .child(control)
        .when(!hint.is_empty(), |b| {
            b.child(div().text_xs().line_height(px(18.)).text_color(cx.theme().muted_foreground).child(hint.to_string()))
        })
}

/// Switch first, then its label, like the reference design.
fn toggle(id: &'static str, label: &str, on: bool, view: WeakEntity<Lupo>, apply: fn(&mut Lupo, bool)) -> Div {
    div().flex().items_center().gap_3().child(Switch::new(id).checked(on).on_change(move |on: &bool, _, cx| {
        let on = *on;
        view.update(cx, |this, cx| {
            apply(this, on);
            this.save();
            cx.notify();
        })
        .ok();
    }))
    .child(div().text_sm().child(label.to_string()))
}

fn column() -> Div {
    div().flex_1().min_w_0().flex().flex_col().gap_6()
}

impl Lupo {
    /// Everything redraws in the new language; the search box keeps its own placeholder text.
    fn apply_language(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        i18n::set(self.settings.language);
        self.search.update(cx, |search, cx| search.set_placeholder(t("search"), window, cx));
    }

    fn section_columns(&self, cx: &mut Context<Self>) -> (Div, Div) {
        let view = cx.entity().downgrade();
        let s = &self.settings;
        match self.section {
            0 => (
                column()
                    .child(field(
                        t("language"),
                        t("the app's language. video titles stay as the site wrote them."),
                        select("language", &LANGUAGES, s.language, view.clone(), |this, v, window, cx| {
                            this.settings.language = v;
                            this.apply_language(window, cx);
                        }),
                        cx,
                    ))
                    .child(field(
                        t("theme"),
                        t("auto follows your computer's light or dark mode."),
                        select("theme", &THEMES, s.theme, view.clone(), |this, v, window, cx| {
                            this.settings.theme = v;
                            apply_theme(v, window, cx);
                        }),
                        cx,
                    ))
                    // Left: the app and where files go. Right: how they are named and what happens after
                    .child(field(
                        t("download folder"),
                        "",
                        div()
                            .w_full()
                            .flex()
                            .flex_col()
                            .gap_4()
                            .child(
                                div()
                                    .flex()
                                    .gap_2()
                                    .child(
                                        div()
                                            .flex_1()
                                            .min_w_0()
                                            .text_sm()
                                            .px_3()
                                            .py_1p5()
                                            .rounded(cx.theme().radius)
                                            .border_1()
                                            .border_color(cx.theme().border)
                                            .truncate()
                                            .child(self.save_to.display().to_string()),
                                    )
                                    .child(
                                        Button::new("browse")
                                            .outline()
                                            .icon(Lucide::FolderOpen)
                                            .label(t("browse"))
                                            .on_click(cx.listener(|this, _, _, cx| this.choose_folder(cx))),
                                    ),
                            )
                            .child(toggle("playlist-folder", t("put each playlist in its own folder"), s.playlist_folder, view.clone(), |this, on| this.settings.playlist_folder = on)),
                        cx,
                    )),
                column()
                    .child(field(
                        t("file name"),
                        &format!(
                            "{}: Never Gonna Give You Up.mp4\n{}: Rick Astley - Never Gonna Give You Up.mp4\n{}: 2009-10-25 - Never Gonna Give You Up.mp4\n{}: Never Gonna Give You Up [dQw4w9WgXcQ].mp4",
                            t("title"), t("uploader - title"), t("date - title"), t("title [id]"),
                        ),
                        select("filename", &FILENAMES, s.filename, view.clone(), |this, v, _, _| this.settings.filename = v),
                        cx,
                    ))
                    .child(field(
                        t("when a download finishes"),
                        t("show in folder opens the file's folder with the file selected."),
                        select("after", &AFTER, s.after_download, view.clone(), |this, v, _, _| this.settings.after_download = v),
                        cx,
                    ))
                    .child(toggle("notify", t("notify me when a download finishes"), s.notify, view, |this, on| this.settings.notify = on)),
            ),
            1 => (
                column()
                    .child(field(
                        t("video codec"),
                        t("h264 plays everywhere (youtube offers it up to 1080p). h265 makes smaller files. av1 gives the best quality per size. vp9 is close to av1. if a video isn't offered in your codec, the next one is used."),
                        select("codec", &CODECS, s.codec, view.clone(), |this, v, _, _| this.settings.codec = v),
                        cx,
                    ))
                    .child(field(
                        t("sound"),
                        t("videos are saved without their sound track. audio downloads aren't affected."),
                        toggle("mute", t("mute videos"), s.mute_video, view.clone(), |this, on| this.settings.mute_video = on),
                        cx,
                    ))
                    .child(field(
                        t("subtitles"),
                        t("embeds the uploader's subtitles in this language, if the video has them."),
                        select("subtitles", &SUBTITLES, s.subtitles, view.clone(), |this, v, _, _| this.settings.subtitles = v),
                        cx,
                    )),
                column()
                    .child(field(
                        t("audio bitrate"),
                        t("used when converting to mp3, m4a or opus. a higher bitrate can't add detail the source doesn't have."),
                        select("bitrate", &BITRATES, s.audio_bitrate, view.clone(), |this, v, _, _| this.settings.audio_bitrate = v),
                        cx,
                    ))
                    .child(field(
                        t("loudness"),
                        t("brings every track to the loudness streaming apps use (-14 LUFS)."),
                        toggle("loudnorm", t("even out loudness"), s.loudnorm, view.clone(), |this, on| this.settings.loudnorm = on),
                        cx,
                    ))
                    .child(field(
                        t("sponsor segments"),
                        t("youtube only. paid promotions, self-promotion and subscribe reminders, from the community sponsorblock list."),
                        select("sponsorblock", &SPONSOR, s.sponsorblock, view, |this, v, _, _| this.settings.sponsorblock = v),
                        cx,
                    )),
            ),
            2 => (
                column().child(field(
                    t("embed in the file"),
                    t("cover art is skipped for webm and wav files, and chapters for wav files, because those formats can't hold them."),
                    div()
                        .flex()
                        .flex_col()
                        .gap_4()
                        .child(toggle("metadata", t("title, uploader and date"), s.embed_metadata, view.clone(), |this, on| this.settings.embed_metadata = on))
                        .child(toggle("thumbnail", t("thumbnail as cover art"), s.embed_thumbnail, view.clone(), |this, on| this.settings.embed_thumbnail = on))
                        .child(toggle("chapters", t("chapters"), s.embed_chapters, view.clone(), |this, on| this.settings.embed_chapters = on)),
                    cx,
                )),
                column()
                    .child(field(
                        t("file date"),
                        t("the date your file browser shows for the file."),
                        select("file-date", &DATES, s.file_date, view.clone(), |this, v, _, _| this.settings.file_date = v),
                        cx,
                    ))
                    .child(field(
                        t("also save"),
                        "",
                        toggle("write-thumbnail", t("the thumbnail as a .jpg next to the file"), s.write_thumbnail, view, |this, on| this.settings.write_thumbnail = on),
                        cx,
                    )),
            ),
            _ => (
                column()
                    .child(field(
                        t("downloads at once"),
                        t("more at once can be faster, but youtube may block your connection for a while if you go too high."),
                        select("simultaneous", &SIMULTANEOUS, s.simultaneous, view.clone(), |this, v, _, _| this.settings.simultaneous = v),
                        cx,
                    ))
                    .child(field(
                        t("sign-in cookies"),
                        t("uses your browser's logged-in cookies, so private, age-restricted and members-only videos work. they never leave this computer."),
                        select("cookies", &BROWSERS, s.cookies_from, view.clone(), |this, v, _, _| this.settings.cookies_from = v),
                        cx,
                    ))
                    .child(field(
                        t("speed limit"),
                        t("per download. leaves room for everything else on your connection."),
                        select("speed", &LIMITS, s.speed_limit, view.clone(), |this, v, _, _| this.settings.speed_limit = v),
                        cx,
                    )),
                column()
                    .child(field(
                        t("parts at once"),
                        t("for sites that send video in small parts. more parts can make those downloads faster."),
                        select("fragments", &FRAGMENTS, s.fragments, view.clone(), |this, v, _, _| this.settings.fragments = v),
                        cx,
                    ))
                    .child(field(
                        t("connection"),
                        t("if youtube blocks your downloads, try forcing ipv4 or ipv6."),
                        select("ip", &IPS, s.ip_version, view.clone(), |this, v, _, _| this.settings.ip_version = v),
                        cx,
                    ))
                    .child(field(
                        t("system"),
                        t("sites change often, so old dependencies stop working. turn this off only if an update broke something."),
                        div()
                            .flex()
                            .flex_col()
                            .gap_4()
                            // Only macOS has caffeinate; hide the switch where it would do nothing
                            .when(cfg!(target_os = "macos"), |col| {
                                col.child(toggle("awake", t("keep the computer awake while downloading"), s.keep_awake, view.clone(), |this, on| this.settings.keep_awake = on))
                            })
                            .child(toggle("update", t("update lupo and its dependencies on start"), s.update_ytdlp, view, |this, on| this.settings.update_ytdlp = on)),
                        cx,
                    )),
            ),
        }
    }

    pub fn settings_page(&self, cx: &mut Context<Self>) -> Div {
        let theme = cx.theme();
        let tabs = div()
            .flex()
            .gap_1()
            .pb_2()
            .border_b_1()
            .border_color(theme.border)
            .children(SECTIONS.iter().enumerate().map(|(ix, name)| {
                Button::new(("section", ix))
                    .ghost()
                    .icon(section_icon(ix))
                    .label(t(name))
                    .selected(ix == self.section)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.section = ix;
                        cx.notify();
                    }))
            }));
        let header = div()
            .flex()
            .items_center()
            .child(div().flex_1().text_2xl().font_weight(FontWeight::SEMIBOLD).child(t("settings")))
            .child(
                Button::new("reset")
                    .outline()
                    .icon(Lucide::RotateCcw)
                    .label(t("reset to default"))
                    .on_click(cx.listener(|this, _, window, cx| {
                        this.settings = Settings::default();
                        apply_theme(this.settings.theme, window, cx);
                        this.apply_language(window, cx);
                        this.save();
                        cx.notify();
                    })),
            );
        let (left, right) = self.section_columns(cx);
        let theme = cx.theme();
        let options = div()
            .id("settings-page")
            .flex_1()
            .min_h_0()
            .overflow_y_scroll()
            .px_10()
            .py_8()
            .flex()
            .flex_col()
            .gap_6()
            .child(header)
            .child(tabs)
            .child(div().flex().gap_10().child(left).child(div().w(px(1.)).bg(theme.border)).child(right));
        // Pinned to the bottom of the window, not trailing after the last option
        let footer = div()
            .flex_shrink_0()
            .flex()
            .justify_between()
            .px_10()
            .py_3()
            .border_t_1()
            .border_color(theme.border)
            .text_xs()
            .text_color(theme.muted_foreground)
            .child(t("changes save automatically"))
            .child(concat!("lupo v", env!("CARGO_PKG_VERSION")));
        div().size_full().flex().flex_col().child(options).child(footer)
    }
}

/// Every saved key and the values it accepts (`None` = true/false).
#[cfg(test)]
pub(crate) const CHOICES: &[(&str, Option<&[&str]>)] = &[
    ("theme", Some(&THEMES)),
    ("filename", Some(&FILENAMES)),
    ("codec", Some(&CODECS)),
    ("subtitles", Some(&SUBTITLES)),
    ("sponsorblock", Some(&SPONSOR)),
    ("mute_video", None),
    ("audio_bitrate", Some(&BITRATES)),
    ("loudnorm", None),
    ("embed_metadata", None),
    ("embed_thumbnail", None),
    ("embed_chapters", None),
    ("simultaneous", Some(&SIMULTANEOUS)),
    ("keep_awake", None),
    ("cookies_from", Some(&BROWSERS)),
    ("notify", None),
    ("after_download", Some(&AFTER)),
    ("playlist_folder", None),
    ("speed_limit", Some(&LIMITS)),
    ("fragments", Some(&FRAGMENTS)),
    ("ip_version", Some(&IPS)),
    ("file_date", Some(&DATES)),
    ("write_thumbnail", None),
    ("update_ytdlp", None),
    ("language", Some(&LANGUAGES)),
];

/// The setting values shown through `t`, for the translation test.
#[cfg(test)]
pub(crate) fn translated_choices() -> Vec<&'static str> {
    let words = ["no limit", "none", "all", "auto"];
    THEMES.into_iter().chain(FILENAMES).chain(AFTER).chain(DATES).chain(SPONSOR).chain(SECTIONS).chain(words).collect()
}

/// Any valid combination of settings.
#[cfg(test)]
pub(crate) fn random(rng: &mut crate::check::Rng) -> Settings {
    let saved = CHOICES
        .iter()
        .map(|(key, choices)| {
            let value = match choices {
                Some(c) => rng.pick(c).to_string(),
                None => rng.coin().to_string(),
            };
            (key.to_string(), value)
        })
        .collect();
    Settings::from_saved(&saved)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::check::cases;

    #[test]
    fn saved_file_round_trips() {
        cases(2000, |rng| {
            let s = random(rng);
            assert_eq!(Settings::from_saved(&parse(&s.text())), s);
        });
    }

    /// Whatever the file holds (edited by hand, from an older version, garbage), every value
    /// that comes out is one of the choices.
    #[test]
    fn values_are_always_choices() {
        let keys: Vec<&str> = CHOICES.iter().map(|(k, _)| *k).collect();
        cases(2000, |rng| {
            let mut text = String::new();
            for _ in 0..rng.below(40) {
                let key = if rng.coin() { rng.pick(&keys).to_string() } else { rng.string(8) };
                text += &format!("{key}={}\n", rng.string(12));
            }
            let saved = parse(&Settings::from_saved(&parse(&text)).text());
            assert_eq!(saved.len(), CHOICES.len(), "every key written once");
            for (key, choices) in CHOICES {
                let v = &saved[*key];
                match choices {
                    Some(c) => assert!(c.contains(&v.as_str()), "{key}={v:?}"),
                    None => assert!(v == "true" || v == "false", "{key}={v:?}"),
                }
            }
        });
    }

    #[test]
    fn defaults() {
        assert_eq!(Settings::from_saved(&Saved::new()), Settings::default());
        assert_eq!(Settings::from_saved(&parse(&Settings::default().text())), Settings::default());
    }
}
