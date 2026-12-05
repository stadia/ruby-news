//! 홈 대표 기사 섹션(DESIGN.md §4 Cards·Article Card의 큰 변형):
//! 히어로 카드 1개(lg 2/3 폭)와 작은 카드 최대 2개. 썸네일이 없는 기사는 이미지 없이 그린다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::encode_component;
use crate::components::article_card::CardMeta;
use crate::components::ui::{Badge, BadgeSize};
use crate::i18n::I18n;
use crate::types::{FeaturedArticle, HERO_SIZES};

const CARD: &str = "relative flex h-full flex-col overflow-hidden rounded-xl border border-border-muted bg-surface text-content shadow transition-all duration-300 hover:border-border-strong";
const TITLE_LINK: &str = "after:absolute after:inset-0 after:rounded-xl focus-visible:outline-none focus-visible:after:inset-ring-2 focus-visible:after:inset-ring-brand";
/// 썸네일은 제목 링크가 덮는 카드 전체 링크 위(z-10)에 둔다.
const THUMBNAIL_LINK: &str = "relative z-10 block overflow-hidden focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-inset";

/// 썸네일 `<img>`가 히어로인지 카드인지에 따라 달라지는 속성.
enum Thumbnail {
    /// 첫 화면 LCP 이미지: 즉시 로드하고 반응형 `srcset`을 쓴다.
    Hero,
    Card,
}

fn thumbnail(article: &FeaturedArticle, kind: Thumbnail) -> Option<impl IntoView + use<>> {
    let hero = matches!(kind, Thumbnail::Hero);
    let src = if hero {
        article.thumbnail_url.clone()
    } else {
        article.thumbnail_card_url.clone()
    }?;
    let href = format!("/articles/{}", encode_component(&article.base.slug));
    let srcset = hero.then(|| article.hero_srcset()).flatten();
    Some(view! {
        <a href=href class=THUMBNAIL_LINK tabindex="-1" aria-hidden="true">
            <img
                src=src
                srcset=srcset
                sizes=(hero).then_some(HERO_SIZES)
                loading=if hero { "eager" } else { "lazy" }
                decoding=if hero { "auto" } else { "async" }
                fetchpriority=if hero { "high" } else { "auto" }
                alt=article.base.display_title.clone()
                class="aspect-video w-full object-cover"
            />
        </a>
    })
}

fn title_block(article: &FeaturedArticle, hero: bool) -> impl IntoView + use<> {
    let href = format!("/articles/{}", encode_component(&article.base.slug));
    let heading = if hero {
        "mb-2 text-2xl font-bold leading-tight"
    } else {
        "mb-2 text-lg font-bold leading-snug"
    };
    view! {
        <div class="mb-3">
            <h3 class=format!("{heading} text-content transition-colors duration-200 hover:text-link-hover")>
                <a href=href class=TITLE_LINK>{article.base.display_title.clone()}</a>
            </h3>
            // 원제는 히어로에만 보인다.
            {hero.then(|| article.base.title.clone().map(|title| {
                view! { <p class="text-base text-content-secondary wrap-break-word">{title}</p> }
            }))}
        </div>
    }
}

#[component]
fn HeroCard(article: FeaturedArticle) -> impl IntoView {
    let summary: Vec<String> = article
        .base
        .summary_key
        .clone()
        .unwrap_or_default()
        .into_iter()
        .take(3)
        .collect();
    let host = article.base.host.clone().unwrap_or_default();
    view! {
        <article class=format!("{CARD} hover:shadow-md")>
            {thumbnail(&article, Thumbnail::Hero)}
            <div class="flex flex-1 flex-col p-6">
                {title_block(&article, true)}
                <Badge size=BadgeSize::Sm class="mb-4 self-start">{host}</Badge>
                {(!summary.is_empty()).then(|| view! {
                    <div class="mb-4 grow space-y-2 text-base leading-relaxed text-content-secondary">
                        <ul class="list-disc space-y-1 pl-5">
                            {summary.into_iter().map(|item| view! { <li><span class="line-clamp-2">{item}</span></li> }).collect_view()}
                        </ul>
                    </div>
                })}
                <CardMeta article=article.base class="pt-3 text-sm text-content-secondary" />
            </div>
        </article>
    }
}

#[component]
fn SmallCard(article: FeaturedArticle) -> impl IntoView {
    let host = article.base.host.clone().unwrap_or_default();
    view! {
        <article class=format!("{CARD} hover:shadow-sm")>
            {thumbnail(&article, Thumbnail::Card)}
            <div class="flex flex-1 flex-col p-4">
                {title_block(&article, false)}
                <Badge size=BadgeSize::Sm class="mb-3 self-start">{host}</Badge>
                <CardMeta article=article.base class="pt-3 text-sm text-content-secondary" />
            </div>
        </article>
    }
}

#[component]
pub fn FeaturedArticles(articles: Vec<FeaturedArticle>) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let mut articles = articles.into_iter();
    let hero = articles.next()?;
    let rest: Vec<FeaturedArticle> = articles.take(2).collect();
    Some(view! {
        <section class="mb-8">
            <h2 class="mb-4 text-2xl font-bold text-content">{i18n.t("home.feature.heading")}</h2>
            <div class="grid grid-cols-1 gap-6 lg:grid-cols-3">
                <div class="lg:col-span-2"><HeroCard article=hero /></div>
                {(!rest.is_empty()).then(|| view! {
                    <div class="grid grid-cols-1 gap-6 sm:grid-cols-2 lg:grid-cols-1">
                        {rest.into_iter().map(|article| view! { <SmallCard article /> }).collect_view()}
                    </div>
                })}
            </div>
        </section>
    })
}
