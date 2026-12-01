//! 기사 상세 상단(Rails `Components::Articles::Show::Header`와 같은 구성):
//! 히어로 섬네일 → 표시 제목·원제 → 작성자·발행일·좋아요·부스트·마크다운 복사 → 원문 링크 박스.

use std::sync::Arc;

use leptos::prelude::*;
use wasm_bindgen_futures::JsFuture;

use crate::components::article_card::ArticleUser;
use crate::components::icon::{ARROW_TOP_RIGHT_ON_SQUARE, CALENDAR, Icon, MARKDOWN, USER};
use crate::components::like_boost_buttons::{Reactions, is_http_url};
use crate::i18n::I18n;
use crate::types::ArticleDetail;

/// 카드(600w)·히어로(1200w) 변형으로 srcset을 만든다. 카드 변형이 없으면 srcset을 두지 않는다.
pub fn thumbnail_srcset(card: Option<&str>, hero: &str) -> Option<String> {
    card.map(|card| format!("{card} 600w, {hero} 1200w"))
}

/// 같은 출처의 `/articles/:slug.md`를 받아 클립보드에 쓴다.
async fn copy_markdown(url: String) -> Result<(), String> {
    let response = gloo_net::http::Request::get(&url)
        .header("Accept", "text/markdown")
        .send()
        .await
        .map_err(|e| e.to_string())?;
    if !response.ok() {
        return Err(format!("status {}", response.status()));
    }
    let text = response.text().await.map_err(|e| e.to_string())?;
    let clipboard = web_sys::window()
        .ok_or("no window")?
        .navigator()
        .clipboard();
    JsFuture::from(clipboard.write_text(&text))
        .await
        .map_err(|e| format!("{e:?}"))?;
    Ok(())
}

#[component]
fn MarkdownCopyButton(url: String) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let copy = Action::new_local(move |_: &()| copy_markdown(url.clone()));
    // Rails의 markdown-copy 컨트롤러처럼 실패는 콘솔에만 남긴다.
    Effect::new(move |_| {
        if let Some(Err(error)) = copy.value().get() {
            leptos::logging::warn!("Failed to copy markdown: {error}");
        }
    });
    let label = i18n.t("show.copy_markdown");
    let done = i18n.t("show.copy_markdown_done");
    view! {
        <button
            type="button"
            class="inline-flex min-h-11 items-center gap-1 text-sm text-content-muted transition-colors hover:text-brand focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app"
            on:click=move |_| {
                copy.dispatch(());
            }
        >
            <Icon path=MARKDOWN />
            <span>{move || if matches!(copy.value().get(), Some(Ok(()))) { done.clone() } else { label.clone() }}</span>
        </button>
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
        .map(|date| i18n.format_date(date))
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
}
