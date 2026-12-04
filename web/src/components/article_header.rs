//! 기사 상세 상단(Rails `Components::Articles::Show::Header`와 같은 구성):
//! 히어로 섬네일 → 표시 제목·원제 → 작성자·발행일·좋아요·부스트·마크다운 복사 → 원문 링크 박스.

use std::sync::Arc;

use leptos::prelude::*;
use wasm_bindgen::{JsCast, JsValue};
use wasm_bindgen_futures::{JsFuture, future_to_promise};
use web_sys::js_sys::{Array, Object, Promise, Reflect};
use web_sys::{Blob, BlobPropertyBag, ClipboardItem};

use crate::components::article_card::ArticleUser;
use crate::components::icon::{ARROW_TOP_RIGHT_ON_SQUARE, CALENDAR, Icon, MARKDOWN, USER};
use crate::components::like_boost_buttons::{Reactions, is_http_url};
use crate::i18n::I18n;
use crate::types::ArticleDetail;

/// 카드(600w)·히어로(1200w) 변형으로 srcset을 만든다. 카드 변형이 없으면 srcset을 두지 않는다.
pub fn thumbnail_srcset(card: Option<&str>, hero: &str) -> Option<String> {
    card.map(|card| format!("{card} 600w, {hero} 1200w"))
}

/// 응답이 마크다운일 때만 복사한다. 프록시·SPA 셸이 돌려준 HTML(200 text/html)을 걸러낸다.
pub fn is_markdown(status_ok: bool, content_type: Option<&str>) -> bool {
    status_ok
        && content_type.is_some_and(|ct| {
            ct.split(';')
                .next()
                .is_some_and(|mime| mime.trim().eq_ignore_ascii_case("text/markdown"))
        })
}

async fn fetch_markdown_blob(url: String) -> Result<JsValue, JsValue> {
    let response = crate::api::with_timeout(gloo_net::http::Request::get(&url))
        .header("Accept", "text/markdown")
        .send()
        .await
        .map_err(|error| JsValue::from_str(&error.to_string()))?;
    let content_type = response.headers().get("content-type");
    if !is_markdown(response.ok(), content_type.as_deref()) {
        return Err(JsValue::from_str(&format!(
            "status {} content-type {content_type:?}",
            response.status()
        )));
    }
    let text = response
        .text()
        .await
        .map_err(|error| JsValue::from_str(&error.to_string()))?;
    let parts = Array::of1(&JsValue::from_str(&text));
    let options = BlobPropertyBag::new();
    options.set_type("text/plain");
    Blob::new_with_str_sequence_and_options(&parts, &options).map(Into::into)
}

fn start_markdown_copy(url: String) -> Result<Promise, JsValue> {
    let window = window();
    if !Reflect::has(&window, &JsValue::from_str("ClipboardItem"))? {
        return Err(JsValue::from_str("ClipboardItem unavailable"));
    }
    let data = Object::new();
    let blob = future_to_promise(fetch_markdown_blob(url));
    Reflect::set(&data, &JsValue::from_str("text/plain"), &blob)?;
    let item = ClipboardItem::new_with_record_from_str_to_blob_promise(data.unchecked_ref())?;
    // Safari는 HTTP 요청을 기다리기 전에 클릭 이벤트에서 write를 시작해야 한다.
    Ok(window.navigator().clipboard().write(&Array::of1(&item)))
}

#[component]
fn MarkdownCopyButton(url: String) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let copy = Action::new_local(|started: &Result<Promise, JsValue>| {
        let started = started.clone();
        async move {
            JsFuture::from(started.map_err(|error| format!("{error:?}"))?)
                .await
                .map(|_| ())
                .map_err(|error| format!("{error:?}"))
        }
    });
    Effect::new(move |_| {
        if let Some(Err(error)) = copy.value().get() {
            leptos::logging::warn!("Failed to copy markdown: {error}");
        }
    });
    // 다시 누르면(진행 중엔 value가 아직 이전 값이므로 pending으로) 알림을 지운다.
    let failed = move || !copy.pending().get() && matches!(copy.value().get(), Some(Err(_)));
    let succeeded = move || !copy.pending().get() && matches!(copy.value().get(), Some(Ok(())));
    let label = i18n.t("show.copy_markdown");
    let done = i18n.t("show.copy_markdown_done");
    let done_message = done.clone();
    let failed_message = i18n.t("error.generic");
    view! {
        <button
            type="button"
            // md 이상에서 -my-3로 레이아웃 높이를 Rails 버튼(20px)과 같게 둔다. 모바일은 줄바꿈 시 겹치지 않게 44px.
            class="inline-flex min-h-11 md:-my-3 items-center gap-1 text-sm text-content-muted transition-colors hover:text-brand focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app"
            on:click=move |_| {
                if !copy.pending().get_untracked() {
                    copy.dispatch(start_markdown_copy(url.clone()));
                }
            }
        >
            <Icon path=MARKDOWN />
            <span>{move || if succeeded() { done.clone() } else { label.clone() }}</span>
        </button>
        // 상태 영역은 항상 DOM에 두어(비었을 때 sr-only) 성공·실패 알림이 모두 읽히게 한다.
        <p role="status" class=move || if failed() { "basis-full text-sm text-danger-text" } else { "sr-only" }>
            {move || {
                if failed() {
                    Some(failed_message.clone())
                } else {
                    succeeded().then(|| done_message.clone())
                }
            }}
        </p>
    }
}

#[component]
pub fn ArticleHeader(article: ArticleDetail, markdown_url: String) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let base = article.base;
    let display_title = base.display_title.clone();
    let thumbnail = article.thumbnail_url.map(|hero| {
        let srcset = thumbnail_srcset(article.thumbnail_card_url.as_deref(), &hero);
        view! {
            <div class="w-full overflow-hidden">
                <img
                    src=hero
                    srcset=srcset
                    sizes="(min-width: 768px) 768px, 100vw"
                    loading="eager"
                    decoding="auto"
                    fetchpriority="high"
                    alt=display_title.clone()
                    class="aspect-video w-full object-cover"
                />
            </div>
        }
    });
    let published = base
        .published_at
        .as_deref()
        .filter(|date| !date.is_empty())
        .map(|date| i18n.format_time_short(date))
        .unwrap_or_else(|| i18n.t("show.not_available"));

    view! {
        {thumbnail}
        <header class="p-4 md:p-6 lg:p-8">
            <div class="mb-6">
                <h1 class="mb-4 scroll-m-20 text-2xl leading-tight font-bold tracking-tight text-content lg:text-3xl">{display_title}</h1>
                {base.title.clone().map(|title| view! { <p class="mb-4 text-lg font-medium text-content-secondary wrap-break-word">{title}</p> })}
            </div>
            <div class="flex flex-wrap items-center gap-4 text-sm text-content-secondary md:gap-6">
                <div class="flex items-center">
                    <div class="mr-3 flex size-8 items-center justify-center rounded-full bg-brand-solid">
                        <Icon path=USER class="size-4 text-brand-foreground" />
                    </div>
                    <div>
                        <div class="text-xs text-content-secondary">{i18n.t("show.author")}</div>
                        <div class="font-medium text-content">
                            <ArticleUser name=base.author_name.clone() url=base.author_url.clone() />
                        </div>
                    </div>
                </div>
                <div class="flex items-center">
                    <Icon path=CALENDAR class="mr-2 size-5 text-content-muted" />
                    <div>
                        <div class="text-xs text-content-secondary">{i18n.t("show.published_at")}</div>
                        <div class="font-medium text-content">
                            <time datetime=base.published_at.clone()>{published}</time>
                        </div>
                    </div>
                </div>
                <Reactions
                    slug=base.slug.clone()
                    liked=base.liked
                    likes_count=base.likers_count
                    boosted=base.boosted
                    boosts_count=base.boosts_count
                />
                <MarkdownCopyButton url=markdown_url />
            </div>
            {base.url.filter(|url| is_http_url(url)).map(|url| { let text = url.clone(); view! {
                <div class="mt-6 rounded-lg bg-surface-muted p-4">
                    <div class="flex min-w-0 items-center">
                        <div class="mr-3 flex size-10 shrink-0 items-center justify-center rounded-lg bg-info-solid">
                            <Icon path=ARROW_TOP_RIGHT_ON_SQUARE class="size-5 text-brand-foreground" />
                        </div>
                        <div class="min-w-0 flex-1">
                            <a
                                href=url
                                target="_blank"
                                rel="noopener noreferrer"
                                class="text-sm font-medium text-info-text transition-colors wrap-break-word hover:text-info-text-hover"
                            >
                                {text}
                            </a>
                        </div>
                    </div>
                </div>
            }})}
        </header>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_srcset_from_card_and_hero_variants() {
        assert_eq!(
            thumbnail_srcset(Some("/c.png"), "/h.png").as_deref(),
            Some("/c.png 600w, /h.png 1200w")
        );
        assert_eq!(thumbnail_srcset(None, "/h.png"), None);
    }

    #[test]
    fn accepts_only_ok_markdown_responses() {
        assert!(is_markdown(true, Some("text/markdown; charset=utf-8")));
        assert!(!is_markdown(true, Some("text/html; charset=utf-8")));
        assert!(!is_markdown(true, Some("text/markdown-extra")));
        assert!(!is_markdown(true, None));
        assert!(!is_markdown(false, Some("text/markdown")));
    }
}
