use gpui_kit::component::{
    ActiveTheme as _, Icon, IconName, Selectable as _, Sizable as _, Theme, ThemeMode,
    button::{Button, ButtonVariants as _},
    switch::Switch,
    tab::{Tab, TabBar},
};
use gpui_kit::{
    App, Context, Div, FontWeight, InteractiveElement as _, IntoElement, MouseButton,
    ParentElement as _, StatefulInteractiveElement as _, Styled as _, WeakEntity, Window, div,
    prelude::FluentBuilder as _, px,
};

use crate::{Lupo, picker};

/// Same choices as the web app's settings, so both send the same options to yt-dlp.
pub struct Settings {
    pub theme: &'static str,
    pub filename: &'static str,
    pub codec: &'static str,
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
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            theme: "auto",
            filename: "title",
            codec: "h264",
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
        }
    }
}

const SECTIONS: [&str; 4] = ["general", "downloads", "metadata", "advanced"];
const SUBTITLES: [&str; 16] = [
    "none", "all", "english", "tiếng việt", "español", "français", "deutsch", "português",
    "русский", "日本語", "한국어", "中文", "indonesia", "ไทย", "हिन्दी", "العربية",
];
const BROWSERS: [&str; 6] = ["none", "chrome", "safari", "firefox", "edge", "brave"];

fn section_icon(ix: usize) -> Icon {
    use gpui_kit::assets::IconName as Lucide;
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

/// A row of mutually exclusive choices (the web app's segmented control).
fn segmented(
    id: &'static str,
    choices: &'static [&'static str],
    current: &'static str,
    view: WeakEntity<Lupo>,
    apply: Apply,
) -> impl IntoElement {
    TabBar::new(id)
        .segmented()
        .w_full()
        .selected_index(choices.iter().position(|c| *c == current).unwrap_or(0))
        .on_click(move |ix: &usize, window, cx| {
            let choice = choices[*ix];
            view.update(cx, |this, cx| {
                apply(this, choice, window, cx);
                cx.notify();
            })
            .ok();
        })
        .children(choices.iter().map(|c| Tab::new().label(*c).flex_1()))
}

fn block(title: &'static str, hint: &'static str, control: impl IntoElement, cx: &App) -> Div {
    div()
        .flex()
        .flex_col()
        .gap_2()
        .child(div().font_weight(FontWeight::SEMIBOLD).child(title))
        .child(control)
        .when(!hint.is_empty(), |b| {
            b.child(
                div()
                    .text_xs()
                    .line_height(px(18.))
                    .text_color(cx.theme().muted_foreground)
                    .child(hint),
            )
        })
}

/// Label on the left, control on the right, in a bordered row.
fn row(label: &'static str, control: impl IntoElement, cx: &App) -> Div {
    div()
        .flex()
        .items_center()
        .justify_between()
        .gap_4()
        .px_3()
        .py_2()
        .min_h(px(44.))
        .rounded(cx.theme().radius_lg)
        .border_1()
        .border_color(cx.theme().border)
        .child(label)
        .child(control)
}

fn toggle(
    id: &'static str,
    label: &'static str,
    on: bool,
    view: WeakEntity<Lupo>,
    apply: fn(&mut Lupo, bool),
    cx: &App,
) -> Div {
    row(
        label,
        Switch::new(id).checked(on).on_change(move |on: &bool, _, cx| {
            let on = *on;
            view.update(cx, |this, cx| {
                apply(this, on);
                cx.notify();
            })
            .ok();
        }),
        cx,
    )
}

impl Lupo {
    fn section_body(&self, view: WeakEntity<Lupo>, cx: &App) -> Div {
        let s = &self.settings;
        let body = div().flex().flex_col().gap_6();
        match self.section {
            0 => body
                .child(block(
                    "theme",
                    "auto follows your computer's light or dark mode.",
                    segmented("theme", &["auto", "light", "dark"], s.theme, view.clone(), |this, v, window, cx| {
                        this.settings.theme = v;
                        apply_theme(v, window, cx);
                    }),
                    cx,
                ))
                .child(block(
                    "file name",
                    "title: \"Never Gonna Give You Up.mp4\"\nuploader - title: \"Rick Astley - Never Gonna Give You Up.mp4\"",
                    segmented("filename", &["title", "uploader - title"], s.filename, view, |this, v, _, _| {
                        this.settings.filename = v
                    }),
                    cx,
                )),
            1 => body
                .child(block(
                    "video codec",
                    "h264 plays everywhere (youtube offers it up to 1080p). h265 makes smaller files. av1 gives the best quality per size. vp9 is close to av1. resolution comes first: if a video isn't offered in your codec, the next one is used.",
                    segmented("codec", &["h264", "h265", "av1", "vp9"], s.codec, view.clone(), |this, v, _, _| {
                        this.settings.codec = v
                    }),
                    cx,
                ))
                .child(block(
                    "subtitles",
                    "embeds the uploader's subtitles in this language, if the video has them.",
                    row(
                        "preferred subtitle language",
                        picker("subtitles", "", s.subtitles.into(), &SUBTITLES, s.subtitles, view.clone(), |this, v| {
                            this.settings.subtitles = v
                        }, cx),
                        cx,
                    ),
                    cx,
                ))
                .child(block(
                    "sponsor segments",
                    "youtube only. finds paid promotions, self-promotion and subscribe reminders in the community sponsorblock list.",
                    segmented("sponsorblock", &["keep", "mark as chapters", "remove"], s.sponsorblock, view.clone(), |this, v, _, _| {
                        this.settings.sponsorblock = v
                    }),
                    cx,
                ))
                .child(block(
                    "audio bitrate",
                    "used when converting to mp3, m4a or opus. a higher bitrate can't add detail the source doesn't have.",
                    segmented("bitrate", &["320", "256", "192", "128", "96"], s.audio_bitrate, view.clone(), |this, v, _, _| {
                        this.settings.audio_bitrate = v
                    }),
                    cx,
                ))
                .child(block(
                    "loudness",
                    "ffmpeg brings every track to the same loudness as streaming apps (-14 LUFS).",
                    toggle("loudnorm", "even out loudness", s.loudnorm, view, |this, on| this.settings.loudnorm = on, cx),
                    cx,
                )),
            2 => body.child(block(
                "file metadata",
                "cover art is skipped for webm and wav files, and chapters for flac and wav files, which can't hold them.",
                div()
                    .flex()
                    .flex_col()
                    .gap_2()
                    .child(toggle("metadata", "embed title, uploader and date", s.embed_metadata, view.clone(), |this, on| this.settings.embed_metadata = on, cx))
                    .child(toggle("thumbnail", "embed thumbnail as cover art", s.embed_thumbnail, view.clone(), |this, on| this.settings.embed_thumbnail = on, cx))
                    .child(toggle("chapters", "embed chapters", s.embed_chapters, view, |this, on| this.settings.embed_chapters = on, cx)),
                cx,
            )),
            _ => body
                .child(block(
                    "downloads at once",
                    "more at once can be faster, but youtube may block your connection for a while if you go too high.",
                    segmented("simultaneous", &["1", "2", "4", "6", "8"], s.simultaneous, view.clone(), |this, v, _, _| {
                        this.settings.simultaneous = v
                    }),
                    cx,
                ))
                .child(block(
                    "sign-in cookies",
                    "uses your browser's logged-in cookies, so private, age-restricted and members-only videos work. they stay on this computer.",
                    row(
                        "use cookies from",
                        picker("cookies", "", s.cookies_from.into(), &BROWSERS, s.cookies_from, view.clone(), |this, v| {
                            this.settings.cookies_from = v
                        }, cx),
                        cx,
                    ),
                    cx,
                ))
                .child(block(
                    "system",
                    "",
                    div()
                        .flex()
                        .flex_col()
                        .gap_2()
                        .child(toggle("awake", "keep the computer awake while downloading", s.keep_awake, view.clone(), |this, on| this.settings.keep_awake = on, cx))
                        .child(toggle("notify", "notify me when a download finishes", s.notify, view, |this, on| this.settings.notify = on, cx)),
                    cx,
                )),
        }
    }

    pub fn settings_overlay(&self, cx: &mut Context<Self>) -> Div {
        let view = cx.entity().downgrade();
        let theme = cx.theme();
        let sidebar = div()
            .w(px(200.))
            .flex_shrink_0()
            .flex()
            .flex_col()
            .gap_1()
            .p_3()
            .bg(theme.secondary)
            .border_r_1()
            .border_color(theme.border)
            .child(
                div()
                    .px_2()
                    .pt_1()
                    .pb_3()
                    .child(div().text_xs().text_color(theme.muted_foreground).child(concat!("v", env!("CARGO_PKG_VERSION"))))
                    .child(div().text_xl().font_weight(FontWeight::SEMIBOLD).child("settings")),
            )
            .children(SECTIONS.iter().enumerate().map(|(ix, name)| {
                Button::new(("section", ix))
                    .ghost()
                    .w_full()
                    // Button centers .icon/.label, so lay them out in a full-width row instead
                    .child(div().w_full().flex().items_center().gap_2().child(section_icon(ix)).child(*name))
                    .selected(ix == self.section)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.section = ix;
                        cx.notify();
                    }))
            }));

        let content = div()
            .flex_1()
            .min_w_0()
            .flex()
            .flex_col()
            .child(
                div()
                    .flex()
                    .items_center()
                    .justify_between()
                    .px_6()
                    .pt_5()
                    .pb_2()
                    .child(div().text_lg().font_weight(FontWeight::SEMIBOLD).child(SECTIONS[self.section]))
                    .child(
                        Button::new("close-settings")
                            .ghost()
                            .small()
                            .icon(IconName::Close)
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.settings_open = false;
                                cx.notify();
                            })),
                    ),
            )
            .child(
                div()
                    .id("settings-body")
                    .flex_1()
                    .overflow_y_scroll()
                    .px_6()
                    .pt_2()
                    .pb_6()
                    .child(self.section_body(view, cx)),
            );

        // Backdrop: a click outside the panel closes it
        div()
            .absolute()
            .inset_0()
            .flex()
            .items_center()
            .justify_center()
            .bg(theme.overlay)
            .on_mouse_down(
                MouseButton::Left,
                cx.listener(|this, _, _, cx| {
                    this.settings_open = false;
                    cx.notify();
                }),
            )
            .child(
                div()
                    .w(px(780.))
                    .h(px(540.))
                    .max_w_full()
                    .flex()
                    .overflow_hidden()
                    .rounded(theme.radius_lg)
                    .border_1()
                    .border_color(theme.border)
                    .bg(theme.background)
                    .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
                    .child(sidebar)
                    .child(content),
            )
    }
}
