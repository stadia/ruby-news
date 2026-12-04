//! 목록 카드(Rails `Components::Articles::Article`과 같은 구성, DESIGN.md §4 Article Card):
//! 표시 제목·원제 → 출처 배지 → 핵심 항목 전체 → 구분선 → 작성자·좋아요·부스트·댓글 수.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::encode_component;
use crate::components::icon::{CHAT_BUBBLE_LEFT_ELLIPSIS, Icon, USER};
use crate::components::like_boost_buttons::{Reactions, is_http_url};
use crate::components::ui::{Badge, BadgeSize, Separator};
use crate::i18n::I18n;
use crate::types::Article;

/// 작성자 이름. 사이트 주소가 http(s)면 새 창 링크로 건다(`Components::Articles::ArticleUser`).
#[component]
pub fn ArticleUser(name: Option<String>, url: Option<String>) -> impl IntoView {
    let name = name.unwrap_or_default();
    match url.filter(|url| is_http_url(url)) {
        Some(url) => view! {
            // 터치 영역(44px)은 두고 md 이상에서만 -my-3.5로 레이아웃 높이를 16px로 줄인다.
            // 카드 푸터(text-xs)에서는 Rails 링크 높이(16px)와 같고, 상세 헤더에서는 부모 줄 높이(20px)가 남는다.
            // 모바일은 푸터가 줄바꿈될 수 있어 줄이지 않는다(터치 영역 겹침 방지).
            <a href=url target="_blank" rel="noopener noreferrer" class="inline-flex min-h-11 min-w-11 items-center hover:text-link-hover md:-my-3.5 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app">{name}</a>
        }
        .into_any(),
        None => name.into_any(),
    }
}

#[component]
pub fn ArticleCard(article: Article) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let href = format!("/articles/{}", encode_component(&article.slug));
    let summary = article.summary_key.clone().unwrap_or_default();

    view! {
        <article class="relative flex flex-col overflow-hidden rounded-xl border border-border-muted bg-surface p-3 shadow transition-all duration-300 hover:border-border-strong hover:shadow-md md:p-6">
            <div class="mb-3">
                // 제목 링크가 카드 전체를 덮는다. 푸터는 z-10으로 그 위에 둔다.
                <h2 class="text-xl font-semibold text-content transition-colors duration-200 hover:text-link-hover">
                    <a
                        href=href
                        class="after:absolute after:inset-0 after:rounded-xl focus-visible:outline-none focus-visible:after:inset-ring-2 focus-visible:after:inset-ring-brand"
                    >
                        {article.display_title.clone()}
                    </a>
                </h2>
                {article.title.clone().map(|title| view! { <p class="text-content-secondary wrap-break-word">{title}</p> })}
            </div>
            <Badge size=BadgeSize::Sm class="mb-4 self-start">{article.host.clone().unwrap_or_default()}</Badge>
            <div class="mb-4 grow text-sm leading-relaxed text-content-secondary">
                {(!summary.is_empty()).then(|| view! {
                    <ul class="list-disc space-y-1 pl-5">
                        {summary.into_iter().map(|item| view! { <li>{item}</li> }).collect_view()}
                    </ul>
                })}
            </div>
            <Separator class="mt-auto" />
            <div class="relative z-10 flex flex-wrap items-center justify-between gap-y-2 pt-4 text-xs text-content-muted">
                <span class="inline-flex items-center">
                    <Icon path=USER class="mr-1 size-4 text-content-muted" />
                    <ArticleUser name=article.author_name.clone() url=article.author_url.clone() />
                </span>
                <Reactions
                    slug=article.slug.clone()
                    liked=article.liked
                    likes_count=article.likers_count
                    boosted=article.boosted
                    boosts_count=article.boosts_count
                />
                <span class="inline-flex items-center">
                    <Icon path=CHAT_BUBBLE_LEFT_ELLIPSIS class="mr-1 size-4 text-content-muted" />
                    <span class="sr-only">{i18n.t("comments.title")}</span>
                    {article.posts_count}
                </span>
            </div>
        </article>
    }
}
