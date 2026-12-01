//! 기사 상세(DESIGN.md §5 Article Detail Layout):
//! 출처·시간 → 제목 → 행동 버튼 → AI 요약 → 유사 기사 → 댓글. 단일 칼럼, 사이드바 없음.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_params_map;

use crate::api::{self, ApiError, encode_component};
use crate::components::article_card::ArticleCard;
use crate::components::comment_tree::CommentList;
use crate::components::like_boost_buttons::ArticleActions;
use crate::config::Config;
use crate::i18n::I18n;
use crate::pages::not_found::NotFound;
use crate::types::{ArticleDetail, ArticleEnvelope, Comments, SimilarArticles};

pub fn article_path(slug: &str, suffix: &str) -> String {
    format!("/articles/{}{suffix}", encode_component(slug))
}

#[component]
pub fn ArticleShow() -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let params = use_params_map();
    let slug = Memo::new(move |_| params.read().get("slug").unwrap_or_default());
    let api_base = config.api_base.clone();
    let detail = LocalResource::new(move || {
        let path = article_path(&slug.get(), "");
        let api_base = api_base.clone();
        async move { api::get::<ArticleEnvelope>(&api_base, &path).await }
    });
    let loading = i18n.t("loading");
    let failed = i18n.t("error.generic");

    view! {
        <Transition fallback=move || view! { <p class="text-sm text-content-muted">{loading.clone()}</p> }>
            {move || {
                detail
                    .get()
                    .map(|result| match result {
                        Ok(envelope) => view! { <ArticleView article=envelope.article /> }.into_any(),
                        Err(ApiError::NotFound) => view! { <NotFound /> }.into_any(),
                        Err(_) => view! { <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p> }.into_any(),
                    })
            }}
        </Transition>
    }
}

#[component]
fn ArticleView(article: ArticleDetail) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let base = article.base;
    let date = base.date().to_string();
    let summary = base.summary_key.clone().unwrap_or_default();
    let slug = base.slug.clone();
    let ai_summary = i18n.t("show.ai_summary");
    let intro_heading = i18n.t("show.intro_heading");
    let conclusion_heading = i18n.t("show.conclusion_heading");

    view! {
        <article class="mx-auto max-w-2xl">
            <p class="text-sm font-medium text-content-muted">
                {base.host.clone().unwrap_or_default()}
                " · "
                <time datetime=date.clone()>{i18n.format_date(&date)}</time>
            </p>
            <h1 class="mt-2 text-3xl md:text-4xl font-bold leading-tight text-content">{article.display_title}</h1>
            <div class="mt-4">
                <ArticleActions
                    slug=slug.clone()
                    original_url=base.url.clone()
                    liked=base.liked
                    likes_count=base.likers_count
                    boosted=base.boosted
                    boosts_count=base.boosts_count
                />
            </div>
            <Show when={
                let empty = summary.is_empty();
                move || !empty
            }>
                <section class="mt-6 bg-surface-elevated border-l-4 border-brand rounded-lg p-4" aria-labelledby="ai-summary">
                    <h2 id="ai-summary" class="text-xs font-bold text-accent-text">{ai_summary.clone()}</h2>
                    <ul class="mt-2 list-disc space-y-1 pl-5 text-sm leading-relaxed text-content-secondary">
                        {summary.clone().into_iter().map(|item| view! { <li>{item}</li> }).collect_view()}
                    </ul>
                </section>
            </Show>
            <div class="mt-6 prose dark:prose-invert max-w-none prose-headings:text-prose-heading-accent prose-strong:text-prose-strong-accent">
                {article.introduction.map(|text| view! {
                    <h2>{intro_heading}</h2>
                    <p>{text}</p>
                })}
                // body_html은 서버가 sanitize한 HTML이다(계약). id는 JSON-LD speakable 선택자다.
                {article.body_html.map(|html| view! { <div id="article-detail-body" inner_html=html></div> })}
                {article.conclusion.map(|text| view! {
                    <h2>{conclusion_heading}</h2>
                    <p>{text}</p>
                })}
            </div>
            <SimilarSection slug=slug.clone() />
            <CommentsSection slug />
        </article>
    }
}

#[component]
fn SimilarSection(slug: String) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let path = article_path(&slug, "/similar");
    let api_base = config.api_base.clone();
    let similar = LocalResource::new(move || {
        let (api_base, path) = (api_base.clone(), path.clone());
        async move { api::get::<SimilarArticles>(&api_base, &path).await }
    });
    let heading = i18n.t("show.similar_heading");
    view! {
        <Transition fallback=|| ()>
            {move || {
                similar
                    .get()
                    .and_then(Result::ok)
                    .filter(|found| !found.articles.is_empty())
                    .map(|found| view! {
                        <section class="mt-10" aria-labelledby="similar-heading">
                            <h2 id="similar-heading" class="text-lg font-semibold text-content">{heading.clone()}</h2>
                            <ul class="mt-3 grid gap-3 md:grid-cols-2 md:gap-4">
                                {found.articles.into_iter().map(|article| view! { <li><ArticleCard article heading_level=3 /></li> }).collect_view()}
                            </ul>
                        </section>
                    })
            }}
        </Transition>
    }
}

#[component]
fn CommentsSection(slug: String) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let path = article_path(&slug, "/posts");
    let api_base = config.api_base.clone();
    let comments = LocalResource::new(move || {
        let (api_base, path) = (api_base.clone(), path.clone());
        async move { api::get::<Comments>(&api_base, &path).await }
    });
    let failed = i18n.t("error.generic");
    view! {
        <section id="comments" class="mt-10" aria-labelledby="comments-heading">
            <h2 id="comments-heading" class="text-lg font-semibold text-content">{i18n.t("show.comments_heading")}</h2>
            <div class="mt-3">
                <Transition fallback=|| ()>
                    {move || {
                        comments
                            .get()
                            .map(|result| match result {
                                Ok(found) => view! { <CommentList comments=found.posts /> }.into_any(),
                                Err(_) => view! { <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p> }.into_any(),
                            })
                    }}
                </Transition>
            </div>
        </section>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_article_api_paths() {
        assert_eq!(article_path("ruby-3-4", ""), "/articles/ruby-3-4");
        assert_eq!(
            article_path("ruby-3-4", "/posts"),
            "/articles/ruby-3-4/posts"
        );
    }
}
