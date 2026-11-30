use gpui_kit::component::{
    ActiveTheme as _, Icon, IconName, Sizable as _, Theme,
    button::{Button, ButtonVariants as _},
    menu::{DropdownMenu as _, PopupMenu, PopupMenuItem},
    progress::Progress,
    switch::Switch,
    tab::{Tab, TabBar},
};
use std::borrow::Cow;

mod settings;

use gpui_kit::{
    App, AppContext as _, Bounds, FontWeight, Context, Div, InteractiveElement as _, IntoElement,
    ParentElement as _, Render, SharedString, StatefulInteractiveElement as _, Styled as _,
    TitlebarOptions, WeakEntity, Window,
    WindowBounds, WindowOptions, div, prelude::FluentBuilder as _, px, size,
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
                titlebar: Some(TitlebarOptions {
                    title: Some("Lupo".into()),
                    ..Default::default()
                }),
                ..Default::default()
            };
            gpui_kit::open_window(options, cx, |_, cx| cx.new(|_| Lupo::new()))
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

const QUALITIES: [&str; 8] = ["best", "2160p", "1440p", "1080p", "720p", "480p", "360p", "240p"];
const VIDEO_FORMATS: [&str; 3] = ["mp4", "webm", "mkv"];
const AUDIO_FORMATS: [&str; 6] = ["mp3", "m4a", "opus", "flac", "wav", "original"];
const TABS: [&str; 4] = ["all", "video", "audio", "playlists"];

struct Item {
    title: SharedString,
    uploader: SharedString,
    seconds: u32,
    size_mb: f32,
    ext: &'static str,
    quality: &'static str,
    kind: Kind,
    /// None once the download has finished
    progress: Option<f32>,
}

struct Lupo {
    one_click: bool,
    kind: Kind,
    quality: &'static str,
    video_format: &'static str,
    audio_format: &'static str,
    save_to: SharedString,
    tab: usize,
    items: Vec<Item>,
    settings: settings::Settings,
    settings_open: bool,
    section: usize,
}

impl Lupo {
    fn new() -> Self {
        // ponytail: sample rows until the yt-dlp backend is wired in
        let items = vec![
            Item {
                title: "$250,000 Hunger Games In Real Life".into(),
                uploader: "MrBeast".into(),
                seconds: 1253,
                size_mb: 412.7,
                ext: "mp4",
                quality: "1080p",
                kind: Kind::Video,
                progress: Some(0.42),
            },
            Item {
                title: "1 A.M Study Session [lofi hip hop]".into(),
                uploader: "Lofi Girl".into(),
                seconds: 3600,
                size_mb: 82.4,
                ext: "mp3",
                quality: "192kbps",
                kind: Kind::Audio,
                progress: None,
            },
            Item {
                title: "Minecraft Beaten In 53 Seconds [FWR]".into(),
                uploader: "HanabiYaki".into(),
                seconds: 89,
                size_mb: 18.3,
                ext: "mp4",
                quality: "720p",
                kind: Kind::Video,
                progress: None,
            },
        ];
        Self {
            one_click: false,
            kind: Kind::Video,
            quality: "1080p",
            video_format: "mp4",
            audio_format: "mp3",
            save_to: "Downloads".into(),
            tab: 0,
            items,
            settings: settings::Settings::default(),
            settings_open: false,
            section: 0,
        }
    }

    fn visible(&self) -> impl Iterator<Item = (usize, &Item)> {
        self.items.iter().enumerate().filter(move |(_, item)| match self.tab {
            1 => item.kind == Kind::Video,
            2 => item.kind == Kind::Audio,
            3 => false,
            _ => true,
        })
    }
}

/// A 4K-style toolbar picker: dim label, bright value, caret, popup menu of choices.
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
        .child(div().child(value))
        .dropdown_menu(move |mut menu: PopupMenu, _, _| {
            for &choice in choices {
                let view = view.clone();
                menu = menu.item(
                    PopupMenuItem::new(choice)
                        .checked(choice == current)
                        .on_click(move |_, _, cx| {
                            view.update(cx, |this, cx| {
                                apply(this, choice);
                                cx.notify();
                            })
                            .ok();
                        }),
                );
            }
            menu
        })
}

fn duration(seconds: u32) -> String {
    let (h, m, s) = (seconds / 3600, seconds / 60 % 60, seconds % 60);
    if h > 0 { format!("{h}:{m:02}:{s:02}") } else { format!("{m:02}:{s:02}") }
}

impl Lupo {
    fn toolbar(&self, cx: &mut Context<Self>) -> Div {
        let view = cx.entity().downgrade();
        let format = match self.kind {
            Kind::Video => self.video_format,
            Kind::Audio => self.audio_format,
        };
        let (formats, current_format): (&'static [&'static str], _) = match self.kind {
            Kind::Video => (&VIDEO_FORMATS, self.video_format),
            Kind::Audio => (&AUDIO_FORMATS, self.audio_format),
        };
        div()
            .flex()
            .items_center()
            .gap_2()
            .px_4()
            .py_2p5()
            .bg(cx.theme().secondary)
            .border_b_1()
            .border_color(cx.theme().border)
            .child(
                Button::new("paste")
                    .primary()
                    .icon(IconName::Plus)
                    .label("paste link")
                    .w(px(148.)),
            )
            .child(
                Switch::new("one-click")
                    .checked(self.one_click)
                    .tooltip("one-click: download right away with these settings")
                    .on_change(cx.listener(|this, on: &bool, _, cx| {
                        this.one_click = *on;
                        cx.notify();
                    })),
            )
            .child(picker(
                "kind",
                "download",
                self.kind.label().into(),
                &["video", "audio"],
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
                current_format,
                view.clone(),
                |this, v| match this.kind {
                    Kind::Video => this.video_format = v,
                    Kind::Audio => this.audio_format = v,
                },
                cx,
            ))
            .child(
                Button::new("save-to")
                    .ghost()
                    .small()
                    .dropdown_caret(true)
                    .child(div().text_color(cx.theme().muted_foreground).child("save to"))
                    .child(div().child(self.save_to.clone())),
            )
            .child(div().flex_1())
            .child(
                Button::new("settings")
                    .ghost()
                    .icon(IconName::Settings)
                    .on_click(cx.listener(|this, _, _, cx| {
                        this.settings_open = true;
                        cx.notify();
                    })),
            )
    }

    fn row(&self, ix: usize, item: &Item, cx: &App) -> impl IntoElement {
        let theme = cx.theme();
        let mut meta = vec![
            duration(item.seconds),
            format!("{:.1} MB", item.size_mb),
            item.ext.to_uppercase(),
            item.quality.to_string(),
        ];
        if !item.uploader.is_empty() {
            meta.push(item.uploader.to_string());
        }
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
            .child(
                div()
                    .w(px(96.))
                    .h(px(54.))
                    .flex_shrink_0()
                    .rounded(theme.radius)
                    .bg(theme.secondary)
                    .border_1()
                    .border_color(theme.border)
                    .flex()
                    .items_center()
                    .justify_center()
                    .text_color(theme.muted_foreground)
                    .child(Icon::new(match item.kind {
                        Kind::Video => gpui_kit::assets::IconName::Play,
                        Kind::Audio => gpui_kit::assets::IconName::Music,
                    })),
            )
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap_1()
                    .flex_1()
                    .min_w_0()
                    .child(
                        div()
                            .text_sm()
                            .font_weight(FontWeight::MEDIUM)
                            .truncate()
                            .child(item.title.clone()),
                    )
                    .child(
                        div()
                            .text_xs()
                            .text_color(theme.muted_foreground)
                            .truncate()
                            .child(meta.join(" · ")),
                    )
                    .when_some(item.progress, |col, p| {
                        col.child(Progress::new(("progress", ix)).value(p * 100.))
                    }),
            )
    }
}

impl Render for Lupo {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let count = self.visible().count();
        let toolbar = self.toolbar(cx);
        let overlay = self.settings_open.then(|| self.settings_overlay(cx));
        let rows: Vec<_> = self.visible().map(|(ix, item)| self.row(ix, item, cx)).collect();
        div()
            .size_full()
            .relative()
            .flex()
            .flex_col()
            .bg(cx.theme().background)
            .text_color(cx.theme().foreground)
            .child(toolbar)
            .child(
                div()
                    .flex()
                    .items_center()
                    .px_4()
                    .pt_2()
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
                    ),
            )
            .child(
                div()
                    .id("list")
                    .flex_1()
                    .overflow_y_scroll()
                    .p_4()
                    .flex()
                    .flex_col()
                    .gap_2()
                    .children(rows)
                    .when(count == 0, |list| {
                        list.items_center().justify_center().child(
                            div()
                                .text_sm()
                                .text_color(cx.theme().muted_foreground)
                                .child("copy a link, then press paste link"),
                        )
                    }),
            )
            .children(overlay)
    }
}
