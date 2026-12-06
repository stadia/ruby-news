//! 기사 카드(DESIGN.md §4 Article Card):
//! 표시 제목·원제 → 출처 배지 → 핵심 항목 전체 → 구분선 → 작성자·좋아요·부스트·댓글 수.
//! 목록(`CardSize::List`)과 홈 최신 뉴스(`CardSize::Home`)는 구성이 같고 여백·글자 크기만 다르다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::article_path;
use crate::components::icon::{CHAT_BUBBLE_LEFT_ELLIPSIS, Icon, USER};
use crate::components::like_boost_buttons::{ReactionTarget, Reactions, is_http_url};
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

/// 카드 크기 변형. 홈은 여백과 글자가 한 단계 크다.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum CardSize {
    #[default]
    List,
    Home,
}

/// 크기별로 달라지는 class 모음.
struct SizeClasses {
    card: &'static str,
    header: &'static str,
    title: &'static str,
    subtitle: &'static str,
    summary: &'static str,
    meta: &'static str,
}

impl CardSize {
    fn classes(self) -> SizeClasses {
        match self {
            CardSize::List => SizeClasses {
                card: "p-3 md:p-6",
                header: "mb-3",
                title: "text-xl font-semibold text-content transition-colors duration-200 hover:text-link-hover",
                subtitle: "text-content-secondary wrap-break-word",
                summary: "mb-4 grow text-sm leading-relaxed text-content-secondary",
                meta: "pt-4 text-xs text-content-muted",
            },
            CardSize::Home => SizeClasses {
                card: "p-6",
                header: "mb-4",
                title: "mb-2 text-xl font-bold leading-tight text-content transition-colors duration-200 hover:text-link-hover",
                subtitle: "text-lg font-medium text-content-secondary wrap-break-word",
                summary: "mb-6 grow space-y-2 text-base leading-relaxed text-content-secondary",
                meta: "pt-4 text-sm text-content-secondary",
            },
        }
    }
}

/// 카드 푸터: 작성자·좋아요·부스트·댓글 수. 카드 전체 링크 위에서 눌리도록 `relative z-10`을 둔다.
/// `class`는 줄 위쪽 여백과 글자 크기·색.
#[component]
pub fn CardMeta(article: Article, class: &'static str) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    view! {
        <Separator class="mt-auto" />
        <div class=format!("relative z-10 flex flex-wrap items-center justify-between gap-y-2 {class}")>
            <span class="inline-flex items-center">
                <Icon path=USER class="mr-1 size-4 text-content-muted" />
                <ArticleUser name=article.author_name.clone() url=article.author_url.clone() />
            </span>
            <Reactions
                target=ReactionTarget::Article(article.slug.clone())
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
    }
}

#[component]
pub fn ArticleCard(article: Article, #[prop(optional)] size: CardSize) -> impl IntoView {
    let href = article_path(&article.slug, "");
    let summary = article.summary_key.clone().unwrap_or_default();
    let classes = size.classes();
    let host = article.host.clone().unwrap_or_default();
    // 제목 링크가 카드 전체를 덮는다. 푸터는 z-10으로 그 위에 둔다.
    let link = view! {
        <a
            href=href
            class="after:absolute after:inset-0 after:rounded-xl focus-visible:outline-none focus-visible:after:inset-ring-2 focus-visible:after:inset-ring-brand"
        >
            {article.display_title.clone()}
        </a>
    };
    // 목록 카드는 h2, 홈은 섹션 제목(h2) 아래라 h3이다.
    let title = match size {
        CardSize::List => view! { <h2 class=classes.title>{link}</h2> }.into_any(),
        CardSize::Home => view! { <h3 class=classes.title>{link}</h3> }.into_any(),
    };

    view! {
        <article class=format!("relative flex flex-col overflow-hidden rounded-xl border border-border-muted bg-surface shadow transition-all duration-300 hover:border-border-strong hover:shadow-md {}", classes.card)>
            <div class=classes.header>
                {title}
                {article.title.clone().map(|title| view! { <p class=classes.subtitle>{title}</p> })}
            </div>
            <Badge size=BadgeSize::Sm class="mb-4 self-start">{host}</Badge>
            <div class=classes.summary>
                {(!summary.is_empty()).then(|| view! {
                    <ul class="list-disc space-y-1 pl-5">
                        {summary.into_iter().map(|item| view! { <li>{item}</li> }).collect_view()}
                    </ul>
                })}
            </div>
            <CardMeta article=article class=classes.meta />
        </article>
    }
}
