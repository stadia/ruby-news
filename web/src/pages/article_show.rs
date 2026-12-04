//! 기사 상세(Rails `Views::Articles::Show`와 같은 구성, DESIGN.md §5 Article Detail Layout):
//! 본문 카드(헤더 → 구분선 → 요약·본문) → 관련 글 카드 → 댓글 카드.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_params_map;

use crate::api::{self, ApiError, encode_component};
use crate::components::article_header::ArticleHeader;
use crate::components::article_summary::ArticleSummary;
use crate::components::comment_tree::CommentList;
use crate::components::icon::{CHAT_BUBBLE_OVAL_LEFT_ELLIPSIS, Icon, NEWSPAPER};
use crate::components::ui::{Badge, BadgeSize, Separator};
use crate::config::Config;
use crate::i18n::I18n;
use crate::pages::not_found::NotFound;
use crate::types::{Article, ArticleDetail, ArticleEnvelope, Comments, SimilarArticles};

/// 기사 API 경로(`api_base` 기준). `suffix`는 `/posts`·`/markdown` 같은 하위 경로다.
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
    let retry = i18n.t("retry");

    view! {
        <Transition fallback=move || view! { <p role="status" class="text-sm text-content-muted">{loading.clone()}</p> }>
            {move || {
                detail
                    .get()
                    .map(|result| match result {
                        Ok(envelope) => view! { <ArticleView article=envelope.article /> }.into_any(),
                        Err(ApiError::NotFound) => view! { <NotFound /> }.into_any(),
                        Err(_) => view! {
                            <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p>
                            <button type="button" class="min-h-11 text-link" on:click=move |_| detail.refetch()>{retry.clone()}</button>
                        }.into_any(),
                    })
            }}
        </Transition>
    }
}

const CARD: &str = "overflow-hidden rounded-xl border border-border-strong bg-surface shadow";
const SECTION_HEADING: &str =
    "mb-6 flex scroll-m-20 items-center text-2xl font-bold tracking-tight text-content";

#[component]
fn ArticleView(article: ArticleDetail) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let slug = article.base.slug.clone();
    let markdown_url = api::api_url(&config.api_base, &article_path(&slug, "/markdown"));
    let summary_key = article.base.summary_key.clone().unwrap_or_default();
    let (introduction, body_html, conclusion) = (
        article.introduction.clone(),
        article.body_html.clone(),
        article.conclusion.clone(),
    );
    let comment_url = article.comment_url.clone();

    view! {
        <div class="mx-auto max-w-6xl space-y-6 lg:space-y-8">
            <article class="overflow-hidden rounded-xl border border-border-strong bg-surface">
                <ArticleHeader article markdown_url />
                <Separator />
                <ArticleSummary summary_key introduction body_html conclusion />
            </article>
            <SimilarSection slug=slug.clone() />
            <CommentsSection slug comment_url />
        </div>
    }
}

/// 관련 글 한 칸(`Components::Articles::Show::SimilarArticles#render_card`). 요약은 첫 항목만 미리 보인다.
#[component]
pub fn SimilarCard(article: Article) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let preview = article
        .summary_key
        .and_then(|items| items.into_iter().next())
        .unwrap_or_default();
    view! {
        <li class="group overflow-hidden rounded-lg border border-border-muted bg-surface-muted transition-all duration-200 hover:border-border-strong hover:shadow-sm">
            <a
                href=article_path(&article.slug, "")
                class="block p-4 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-inset lg:p-6"
            >
                <h3 class="mb-3 line-clamp-2 scroll-m-20 text-xl font-semibold tracking-tight text-content transition-colors duration-200 group-hover:text-link-hover">
                    {article.display_title}
                </h3>
                <Badge size=BadgeSize::Sm class="mb-3">{article.host.unwrap_or_default()}</Badge>
                <p class="mb-4 line-clamp-3 text-sm leading-relaxed text-content-secondary">{preview}</p>
                <div class="flex items-center justify-end text-xs text-content-secondary">
                    <span class="transition-colors duration-200 group-hover:text-link-hover">{i18n.t("show.read_more")}</span>
                </div>
            </a>
        </li>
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
    let heading = i18n.t("show.related_heading");
    let failed = i18n.t("error.generic");
    let retry = i18n.t("retry");
    view! {
        <Transition fallback=|| ()>
            {move || {
                // 성공한 빈 목록은 숨기고, 실패는 빈 결과와 구분해 재시도를 제공한다.
                let found = match similar.get()? {
                    Ok(found) => found,
                    Err(_) => {
                        return Some(view! {
                            <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p>
                            <button type="button" class="min-h-11 text-link" on:click=move |_| similar.refetch()>{retry.clone()}</button>
                        }.into_any());
                    }
                };
                Some(found)
                    .filter(|found| !found.articles.is_empty())
                    .map(|found| view! {
                        <section class=CARD aria-labelledby="similar-heading">
                            <div class="p-4 md:p-6 lg:p-8">
                                <h2 id="similar-heading" class=SECTION_HEADING>
                                    <Icon path=NEWSPAPER class="mr-2 size-6 text-brand" />
                                    {heading.clone()}
                                </h2>
                                <ul class="grid grid-cols-1 gap-4 md:grid-cols-2 lg:gap-6">
                                    {found.articles.into_iter().map(|article| view! { <SimilarCard article /> }).collect_view()}
                                </ul>
                            </div>
                        </section>
                    }.into_any())
            }}
        </Transition>
    }
}

/// "댓글 쓰기" 링크. `comment_url`이 없으면 그리지 않는다. 서버 화면이라 `rel="external"`로 라우터를 거치지 않는다.
#[component]
pub fn CommentWriteLink(url: Option<String>) -> impl IntoView {
    let label = expect_context::<Arc<I18n>>().t("comments.write");
    url.map(|url| {
        view! {
            <a href=url rel="external" class="inline-flex min-h-11 items-center rounded-sm text-link hover:text-link-hover focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app">{label}</a>
        }
    })
}

#[component]
fn CommentsSection(slug: String, comment_url: Option<String>) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let path = article_path(&slug, "/posts");
    let api_base = config.api_base.clone();
    let comments = LocalResource::new(move || {
        let (api_base, path) = (api_base.clone(), path.clone());
        async move { api::get::<Comments>(&api_base, &path).await }
    });
    let failed = i18n.t("error.generic");
    let section = NodeRef::<leptos::html::Section>::new();
    section.on_load(move |element| {
        // HTML 제출 후 #comments로 돌아올 때 브라우저의 최초 앵커 탐색은 셸만 본다.
        let _ = leptos::prelude::request_animation_frame(move || {
            if element.is_connected() && window().location().hash().as_deref() == Ok("#comments") {
                element.scroll_into_view();
            }
        });
    });
    view! {
        <section node_ref=section id="comments" class=CARD aria-labelledby="comments-heading">
            <div class="p-4 md:p-6 lg:p-8">
                <h2 id="comments-heading" class=SECTION_HEADING>
                    <Icon path=CHAT_BUBBLE_OVAL_LEFT_ELLIPSIS class="mr-2 size-6 text-info-text" />
                    {i18n.t("comments.title")}
                    {move || {
                        comments
                            .get()
                            .and_then(Result::ok)
                            .map(|found| view! { <Badge class="ml-2">{found.posts.len()}</Badge> })
                    }}
                </h2>
                <Separator class="mb-4" />
                // 작성 폼은 서버 화면이 맡는다. 링크는 응답의 comment_url을 따른다.
                <CommentWriteLink url=comment_url />
                // Rails CommentsSection의 목록 칸(space-y-4 pt-6)과 같다.
                <div class="pt-6">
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
        assert_eq!(
            article_path("ruby-3-4", "/markdown"),
            "/articles/ruby-3-4/markdown"
        );
    }
}
