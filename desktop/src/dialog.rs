//! The download dialog shown after paste link when smart mode is off:
//! a quality list for one video, or a checklist for a playlist.

use gpui_kit::assets::IconName as Lucide;
use gpui_kit::component::{
    ActiveTheme as _, Disableable as _, Icon, Sizable as _,
    button::{Button, ButtonVariants as _},
};
use gpui_kit::{
    App, Context, Div, FontWeight, InteractiveElement as _, ParentElement as _, SharedString,
    StatefulInteractiveElement as _, Styled as _, div, prelude::FluentBuilder as _, px,
};

use crate::download::{Fetched, lookup};
use crate::i18n::{t, tf};
use crate::{AUDIO_FORMATS, KINDS, Kind, Lupo, QUALITIES, VIDEO_FORMATS, bytes, duration, height, modal, picker};

pub struct Pending {
    pub url: String,
    /// None while yt-dlp is still reading the link
    pub info: Option<Result<Fetched, String>>,
    pub kind: Kind,
    pub height: Option<u32>,
    /// Playlist entries to download, by index
    pub picked: Vec<bool>,
}

/// Radio dot (one choice) or checkbox (many).
fn mark(on: bool, round: bool, cx: &App) -> Div {
    let theme = cx.theme();
    div()
        .size(px(16.))
        .flex_shrink_0()
        .rounded(if round { px(8.) } else { px(3.) })
        .border_1()
        .border_color(if on { theme.foreground } else { theme.border })
        .when(on && !round, |d| d.bg(theme.foreground).text_color(theme.background))
        .flex()
        .items_center()
        .justify_center()
        .when(on && round, |d| d.child(div().size(px(6.)).rounded_full().bg(theme.foreground)))
        .when(on && !round, |d| d.child(Icon::new(Lucide::Check).size(px(12.))))
}

impl Lupo {
    pub(crate) fn open_dialog(&mut self, url: String, cx: &mut Context<Self>) {
        self.pending = Some(Pending { url: url.clone(), info: None, kind: self.kind, height: height(self.quality), picked: Vec::new() });
        let cookies = self.settings.cookies_from;
        let fetch = cx.background_executor().spawn({
            let url = url.clone();
            async move { lookup(&url, cookies) }
        });
        cx.spawn(async move |this, cx| {
            let info = fetch.await;
            this.update(cx, |this, cx| {
                // The dialog may have been closed, or reopened for another link
                let Some(p) = this.pending.as_mut().filter(|p| p.url == url) else { return };
                match &info {
                    // Keep the toolbar's quality if this video has it, else take the tallest
                    Ok(Fetched::Video(i)) if !i.qualities.iter().any(|q| Some(q.0) == p.height) => {
                        p.height = i.qualities.first().map(|q| q.0)
                    }
                    Ok(Fetched::Playlist(list)) => p.picked = vec![true; list.entries.len()],
                    _ => {}
                }
                p.info = Some(info);
                cx.notify();
            })
            .ok();
        })
        .detach();
    }

    pub(crate) fn dialog(&self, cx: &mut Context<Self>) -> Div {
        let p = self.pending.as_ref().expect("dialog without a link");
        let view = cx.entity().downgrade();
        let theme = cx.theme();
        let audio = p.kind == Kind::Audio;
        let (formats, format): (&'static [&'static str], _) =
            if audio { (&AUDIO_FORMATS, self.audio_format) } else { (&VIDEO_FORMATS, self.video_format) };
        let muted = |text: String| div().text_xs().text_color(theme.muted_foreground).truncate().child(text);
        let (video, list) = match &p.info {
            Some(Ok(Fetched::Video(v))) => (Some(v), None),
            Some(Ok(Fetched::Playlist(l))) => (None, Some(l)),
            _ => (None, None),
        };
        let picked = p.picked.iter().filter(|on| **on).count();

        let title = match (list, audio) {
            (Some(l), _) => tf("download playlist: {} of {}", &[&picked, &l.entries.len()]),
            (None, true) => t("download audio").into(),
            (None, false) => t("download video").into(),
        };
        let media = match &p.info {
            None => div().flex_1().min_w_0().child(t("reading the link…")).child(muted(p.url.clone())),
            Some(Err(err)) => div()
                .flex_1()
                .min_w_0()
                .child(div().truncate().child(p.url.clone()))
                .child(div().text_xs().text_color(theme.danger).child(t(err).to_string())),
            Some(Ok(Fetched::Video(info))) => {
                let mut meta: Vec<String> = info.seconds.map(duration).into_iter().collect();
                if !info.uploader.is_empty() {
                    meta.push(info.uploader.clone());
                }
                div()
                    .flex_1()
                    .min_w_0()
                    .child(div().font_weight(FontWeight::MEDIUM).truncate().child(info.title.clone()))
                    .child(muted(meta.join(" · ")))
            }
            Some(Ok(Fetched::Playlist(list))) => {
                let total: f64 = list.entries.iter().filter_map(|e| e.seconds).sum();
                let mut meta = vec![tf("{} videos", &[&list.entries.len()])];
                if total > 0. {
                    meta.push(duration(total));
                }
                if !list.uploader.is_empty() {
                    meta.push(list.uploader.clone());
                }
                div()
                    .flex_1()
                    .min_w_0()
                    .child(div().font_weight(FontWeight::MEDIUM).truncate().child(list.title.clone()))
                    .child(muted(meta.join(" · ")))
            }
        };

        let header = div()
            .flex()
            .items_center()
            .justify_between()
            .px_5()
            .pt_4()
            .pb_3()
            .border_b_1()
            .border_color(theme.border)
            .child(div().text_lg().font_weight(FontWeight::SEMIBOLD).child(title))
            .child(Button::new("close-dialog").ghost().small().icon(Lucide::X).on_click(cx.listener(|this, _, _, cx| {
                this.pending = None;
                cx.notify();
            })));

        let thumb = crate::thumb_box(video.and_then(|v| v.thumb.clone()), p.kind, 96., cx);

        let quality = p.height.map_or("best".to_string(), |h| format!("{h}p"));
        let options = div()
            .flex()
            .items_center()
            .gap_2()
            .child(picker(
                "dialog-kind",
                "download",
                p.kind.label().into(),
                &KINDS,
                p.kind.label(),
                view.clone(),
                |this, v| {
                    if let Some(p) = &mut this.pending {
                        p.kind = if v == "audio" { Kind::Audio } else { Kind::Video };
                    }
                },
                cx,
            ))
            // One video lists its real qualities below; a playlist uses one setting for all
            .when(list.is_some() && !audio, |o| {
                o.child(picker(
                    "dialog-quality",
                    "quality",
                    quality.clone().into(),
                    &QUALITIES,
                    QUALITIES.iter().find(|q| **q == quality).copied().unwrap_or("best"),
                    view.clone(),
                    |this, v| {
                        if let Some(p) = &mut this.pending {
                            p.height = height(v);
                        }
                    },
                    cx,
                ))
            })
            .child(picker(
                "dialog-format",
                "format",
                format.into(),
                formats,
                format,
                view,
                |this, v| match this.pending.as_ref().map(|p| p.kind) {
                    Some(Kind::Audio) => this.audio_format = v,
                    _ => this.video_format = v,
                },
                cx,
            ))
            .when(list.is_some(), |o| {
                let all = picked == p.picked.len();
                o.child(div().flex_1()).child(
                    div()
                        .id("pick-all")
                        .flex()
                        .items_center()
                        .gap_2()
                        .text_sm()
                        .child(mark(all, false, cx))
                        .child(t("select all"))
                        .on_click(cx.listener(move |this, _, _, cx| {
                            if let Some(p) = &mut this.pending {
                                p.picked.fill(!all);
                            }
                            cx.notify();
                        })),
                )
            });

        let qualities = match video {
            Some(v) if !audio => v.qualities.as_slice(),
            _ => &[],
        };
        let quality_rows = qualities.iter().enumerate().map(|(ix, &(h, fps, size))| {
            let on = p.height == Some(h);
            div()
                .id(("quality", ix))
                .flex()
                .items_center()
                .gap_3()
                .px_3()
                .py_2()
                .rounded(theme.radius)
                .when(on, |r| r.bg(theme.secondary))
                .hover(|r| r.bg(theme.secondary))
                .child(mark(on, true, cx))
                .child(div().w(px(80.)).child(format!("{h}p")))
                .child(div().flex_1().text_color(theme.muted_foreground).child(fps.map_or(String::new(), |f| format!("{f:.0}fps"))))
                .child(div().text_color(theme.muted_foreground).child(size.map_or(String::new(), |s| format!("~{}", bytes(s)))))
                .on_click(cx.listener(move |this, _, _, cx| {
                    if let Some(p) = &mut this.pending {
                        p.height = Some(h);
                    }
                    cx.notify();
                }))
        });
        let entry_rows = list.iter().flat_map(|l| l.entries.iter().enumerate()).map(|(ix, entry)| {
            let on = p.picked.get(ix).copied().unwrap_or(false);
            div()
                .id(("entry", ix))
                .flex()
                .items_center()
                .gap_3()
                .px_3()
                .py_1p5()
                .rounded(theme.radius)
                .hover(|r| r.bg(theme.secondary))
                .child(mark(on, false, cx))
                .child(div().w(px(28.)).text_xs().text_color(theme.muted_foreground).child(format!("{}", ix + 1)))
                .child(div().flex_1().min_w_0().text_sm().truncate().child(entry.title.clone()))
                .child(div().text_xs().text_color(theme.muted_foreground).child(entry.seconds.map(duration).unwrap_or_default()))
                .on_click(cx.listener(move |this, _, _, cx| {
                    if let Some(on) = this.pending.as_mut().and_then(|p| p.picked.get_mut(ix)) {
                        *on = !*on;
                    }
                    cx.notify();
                }))
        });

        let body = div()
            .id("dialog-body")
            .max_h(px(300.))
            .overflow_y_scroll()
            .px_5()
            .py_3()
            .flex()
            .flex_col()
            .gap_1()
            .when(audio, |b| {
                b.child(muted(if format == "original" {
                    t("keeps the original audio stream, no conversion.").into()
                } else if crate::lossless(format) {
                    tf("converted to {}, lossless.", &[&format])
                } else {
                    tf("converted to {} at {} kbps. the bitrate is in settings → downloads.", &[&format, &self.settings.audio_bitrate])
                }))
            })
            .when(!audio && format == "srt", |b| {
                b.child(muted(t("saves only the subtitles, as an .srt file. the language is in settings → downloads.").into()))
            })
            .when(!audio && format == "gif", |b| b.child(muted(t("a gif is 480 px wide at most, without sound.").into())))
            .when(!audio && format != "srt" && video.is_some() && qualities.is_empty(), |b| {
                b.child(muted(t("this site lists no qualities; the best one is downloaded.").into()))
            })
            .when(audio || format != "srt", |b| b.children(quality_rows))
            .children(entry_rows);

        let ready = video.is_some() || picked > 0;
        let label = match list {
            Some(_) => tf(if picked == 1 { "download {} item" } else { "download {} items" }, &[&picked]),
            None => t("download").to_string(),
        };
        let footer = div()
            .flex()
            .items_center()
            .gap_2()
            .px_5()
            .py_3()
            .border_t_1()
            .border_color(theme.border)
            .child(
                Button::new("dialog-folder")
                    .ghost()
                    .small()
                    .icon(Lucide::Folder)
                    .label(self.folder_name())
                    .tooltip(t("save to"))
                    .on_click(cx.listener(|this, _, _, cx| this.choose_folder(cx))),
            )
            .child(div().flex_1())
            .child(Button::new("dialog-cancel").ghost().label(t("cancel")).on_click(cx.listener(|this, _, _, cx| {
                this.pending = None;
                cx.notify();
            })))
            .child(
                Button::new("dialog-download")
                    .primary()
                    .icon(Lucide::Download)
                    .label(label)
                    .disabled(!ready)
                    .on_click(cx.listener(|this, _, _, cx| {
                        if let Some(p) = this.pending.take() {
                            let h = p.height.filter(|_| p.kind == Kind::Video);
                            match p.info {
                                Some(Ok(Fetched::Video(v))) => this.enqueue(p.url, p.kind, h, v.thumb, v.info_json, None),
                                Some(Ok(Fetched::Playlist(list))) => {
                                    let name: SharedString = list.title.into();
                                    let entries: Vec<_> = list.entries.into_iter().zip(p.picked).filter(|(_, on)| *on).collect();
                                    // New rows go on top, so add the last entry first to keep the playlist's order
                                    for (entry, _) in entries.into_iter().rev() {
                                        this.enqueue(entry.url, p.kind, h, None, None, Some(name.clone()));
                                    }
                                }
                                _ => {}
                            }
                        }
                        cx.notify();
                    })),
            );

        modal(
            div()
                .w(px(640.))
                .flex()
                .flex_col()
                .child(header)
                .child(div().flex().items_center().gap_3().px_5().py_3().child(thumb).child(media))
                .child(div().px_5().pb_1().child(options))
                .child(body)
                .child(footer),
            |this| this.pending = None,
            cx,
        )
    }
}
