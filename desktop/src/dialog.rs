//! The "download video" dialog shown after paste link when smart mode is off.

use gpui_kit::assets::IconName as Lucide;
use gpui_kit::component::{
    ActiveTheme as _, Disableable as _, Icon, Sizable as _,
    button::{Button, ButtonVariants as _},
};
use gpui_kit::{
    Context, Div, FontWeight, InteractiveElement as _, ParentElement as _,
    StatefulInteractiveElement as _, Styled as _, div, prelude::FluentBuilder as _, px,
};

use crate::{AUDIO_FORMATS, KINDS, Kind, Lupo, VIDEO_FORMATS, bytes, download, duration, height, modal, picker};

pub struct Pending {
    pub url: String,
    /// None while yt-dlp is still fetching the video's info
    pub info: Option<Result<download::Info, String>>,
    pub kind: Kind,
    pub height: Option<u32>,
}

impl Lupo {
    pub(crate) fn open_dialog(&mut self, url: String, cx: &mut Context<Self>) {
        self.pending = Some(Pending { url: url.clone(), info: None, kind: self.kind, height: height(self.quality) });
        let cookies = self.settings.cookies_from;
        let fetch = cx.background_executor().spawn({
            let url = url.clone();
            async move { download::info(&url, cookies) }
        });
        cx.spawn(async move |this, cx| {
            let info = fetch.await;
            this.update(cx, |this, cx| {
                // The dialog may have been closed, or reopened for another link
                let Some(p) = this.pending.as_mut().filter(|p| p.url == url) else { return };
                // Keep the toolbar's quality if this video has it, else take the tallest
                if let Ok(i) = &info
                    && !i.qualities.iter().any(|q| Some(q.0) == p.height)
                {
                    p.height = i.qualities.first().map(|q| q.0);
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

        let media = match &p.info {
            None => div().flex_1().min_w_0().child("fetching info…").child(muted(p.url.clone())),
            Some(Err(err)) => div()
                .flex_1()
                .min_w_0()
                .child(div().truncate().child(p.url.clone()))
                .child(div().text_xs().text_color(theme.danger).child(err.clone())),
            Some(Ok(info)) => {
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
        };

        let qualities = match &p.info {
            Some(Ok(info)) if !audio => info.qualities.as_slice(),
            _ => &[],
        };
        let rows = qualities.iter().enumerate().map(|(ix, &(h, fps, size))| {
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
                .child(
                    // Radio dot
                    div()
                        .size(px(14.))
                        .rounded_full()
                        .border_1()
                        .border_color(if on { theme.foreground } else { theme.border })
                        .flex()
                        .items_center()
                        .justify_center()
                        .when(on, |d| d.child(div().size(px(6.)).rounded_full().bg(theme.foreground))),
                )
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

        let header = div()
            .flex()
            .items_center()
            .justify_between()
            .px_5()
            .pt_4()
            .pb_3()
            .border_b_1()
            .border_color(theme.border)
            .child(div().text_lg().font_weight(FontWeight::SEMIBOLD).child(if audio { "download audio" } else { "download video" }))
            .child(Button::new("close-dialog").ghost().small().icon(Lucide::X).on_click(cx.listener(|this, _, _, cx| {
                this.pending = None;
                cx.notify();
            })));

        let thumb = div()
            .w(px(72.))
            .h(px(40.))
            .flex_shrink_0()
            .rounded(theme.radius)
            .bg(theme.secondary)
            .border_1()
            .border_color(theme.border)
            .flex()
            .items_center()
            .justify_center()
            .text_color(theme.muted_foreground)
            .child(Icon::new(if audio { Lucide::Music } else { Lucide::Play }));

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
            ));

        let body = div()
            .id("dialog-body")
            .max_h(px(280.))
            .overflow_y_scroll()
            .px_5()
            .py_3()
            .flex()
            .flex_col()
            .gap_1()
            .when(audio, |b| {
                b.child(muted(if format == "original" {
                    "keeps the original audio stream, no conversion.".into()
                } else {
                    format!("converted to {format} at {} kbps. the bitrate is in settings → downloads.", self.settings.audio_bitrate)
                }))
            })
            .when(!audio && matches!(p.info, Some(Ok(_))) && qualities.is_empty(), |b| {
                b.child(muted("this site lists no qualities; the best one is downloaded.".into()))
            })
            .children(rows);

        let ready = matches!(p.info, Some(Ok(_)));
        let footer = div()
            .flex()
            .items_center()
            .gap_2()
            .px_5()
            .py_3()
            .border_t_1()
            .border_color(theme.border)
            .bg(theme.secondary)
            .child(
                Button::new("dialog-folder")
                    .ghost()
                    .small()
                    .icon(Lucide::Folder)
                    .label(self.folder_name())
                    .tooltip("save to")
                    .on_click(cx.listener(|this, _, _, cx| this.choose_folder(cx))),
            )
            .child(div().flex_1())
            .child(Button::new("dialog-cancel").ghost().label("cancel").on_click(cx.listener(|this, _, _, cx| {
                this.pending = None;
                cx.notify();
            })))
            .child(
                Button::new("dialog-download")
                    .primary()
                    .icon(Lucide::Download)
                    .label("download")
                    .disabled(!ready)
                    .on_click(cx.listener(|this, _, _, cx| {
                        if let Some(p) = this.pending.take() {
                            this.enqueue(p.url, p.kind, p.height.filter(|_| p.kind == Kind::Video));
                        }
                        cx.notify();
                    })),
            );

        modal(
            div()
                .w(px(620.))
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
