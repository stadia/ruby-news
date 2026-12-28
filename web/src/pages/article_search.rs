//! 검색 화면(`/articles?search=…`). 예전 Rails 목록 화면(지금은 삭제됨)의 검색 구성(제목 → 탭 → 결과)을 옮겼다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::{self, encode_component};
use crate::components::article_card::ArticleCard;
use crate::components::google_search::GoogleSearch;
use crate::components::list_sidebar::{RecentBlogPostsSidebar, TagsSidebar};
use crate::components::pagination::{Pagination, search_href_base};
use crate::components::search_tabs::{SearchSource, SearchTabs};
use crate::components::ui::LoadingStatus;
use crate::config::Config;
use crate::i18n::I18n;
use crate::pages::article_list::{count_text, loaded_sidebar, provide_sidebar};
use crate::types::SearchPage;

/// 검색 API 경로.
pub fn search_path(q: &str, page: u32) -> String {
    format!("/articles/search?q={}&page={page}", encode_component(q))
}

#[component]
pub fn ArticleSearch(
    #[prop(into)] search: Signal<String>,
    #[prop(into)] source: Signal<SearchSource>,
    #[prop(into)] page: Signal<u32>,
) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let google_enabled =
        use_context::<Arc<Config>>().is_none_or(|config| config.search.google_cse_id().is_some());
    let heading = i18n.t("articles.index.heading");
    view! {
        <section aria-labelledby="list-heading">
            <h1 id="list-heading" tabindex="-1" class="mb-4 scroll-m-20 text-3xl font-bold tracking-tight text-content lg:text-4xl focus:outline-none">{heading}</h1>
            {move || {
                let effective_source = if google_enabled {
                    source.get()
                } else {
                    SearchSource::RubyNews
                };
                view! {
                    <SearchTabs search source=effective_source />
                    // Google 탭은 검색 API를 부르지 않고 Google 프로그래밍 검색을 띄운다.
                    {match effective_source {
                        SearchSource::RubyNews => view! { <RubyNewsResults search page /> }.into_any(),
                        SearchSource::Google => view! { <GoogleSearch query=search.get() /> }.into_any(),
                    }}
                }
            }}
        </section>
    }
}

#[component]
fn RubyNewsResults(search: Signal<String>, page: Signal<u32>) -> impl IntoView {
    provide_sidebar();
    view! {
        <div class="flex flex-col gap-6 lg:flex-row">
            <div class="min-w-0 flex-1">
                // 검색어나 페이지가 바뀌면 이전 결과를 버리고 새로 읽는다.
                <For
                    each=move || [(search.get(), page.get())]
                    key=Clone::clone
                    children=|(search, page)| view! { <SearchResults search page /> }
                />
            </div>
            {move || {
                loaded_sidebar().map(|sidebar| {
                    view! {
                        <div class="w-full lg:w-72 shrink-0 order-last lg:order-0 hidden lg:block space-y-6">
                            <RecentBlogPostsSidebar posts=sidebar.recent_blog_posts />
                            <TagsSidebar tags=sidebar.tags current_tag=None />
                        </div>
                    }
                })
            }}
        </div>
    }
}

#[component]
fn SearchResults(search: String, page: u32) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let path = search_path(&search, page);
    let result = LocalResource::new(move || {
        let api_base = config.api_base.clone();
        let path = path.clone();
        async move { api::get::<SearchPage>(&api_base, &path).await }
    });
    let failed = i18n.t("error.generic");
    let retry = i18n.t("retry");
    view! {
        <Transition fallback=move || view! { <LoadingStatus /> }>
            {move || {
                result.get().map(|response| match response {
                    Err(_) => view! {
                        <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p>
                        <button type="button" class="min-h-11 text-link" on:click=move |_| result.refetch()>{retry.clone()}</button>
                    }
                    .into_any(),
                    Ok(data) => view! { <SearchBody data search=search.clone() page /> }.into_any(),
                })
            }}
        </Transition>
    }
}

/// 페이지 번호는 응답이 아니라 URL 값을 쓴다(범위를 넘은 페이지는 빈 결과로 그린다).
#[component]
fn SearchBody(data: SearchPage, search: String, page: u32) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let suggestions = (data.articles.is_empty() && !data.suggestions.is_empty()).then(|| {
        view! {
            <div class="rounded-lg border border-border-strong p-6">
                <p class="text-content-secondary mb-3">{i18n.t("articles.index.no_results")}</p>
                <p class="text-sm text-content-secondary">
                    {i18n.t("articles.index.try_searching")}
                    {data
                        .suggestions
                        .into_iter()
                        .map(|suggestion| {
                            // Rails의 bg-surface-secondary는 정의되지 않은 토큰이라 surface-muted로 옮겼다. 터치 영역 44px.
                            let href = format!("/articles?search={}", encode_component(&suggestion));
                            view! {
                                <a
                                    href=href
                                    class="inline-flex min-h-11 items-center pointer-fine:min-h-0 px-3 py-1 mx-1 my-1 rounded-full bg-surface-muted text-sm text-content hover:bg-surface-hover transition-colors"
                                >
                                    {suggestion}
                                </a>
                            }
                        })
                        .collect_view()}
                </p>
            </div>
        }
    });
    view! {
        <p class="mb-8 text-lg text-content-secondary">{count_text(&i18n, data.count, Some(&search))}</p>
        {move || {
            loaded_sidebar().map(|sidebar| {
                view! {
                    <div class="mb-6 lg:hidden">
                        <TagsSidebar tags=sidebar.tags current_tag=None />
                    </div>
                }
            })
        }}
        <div id="articlesList" class="space-y-6 lg:space-y-8">
            {suggestions}
            {data.articles.into_iter().map(|article| view! { <ArticleCard article /> }).collect_view()}
            <Pagination href_base=search_href_base(&search) page pages=data.pages />
        </div>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn search_path_encodes_query() {
        assert_eq!(
            search_path("루비 3", 2),
            "/articles/search?q=%EB%A3%A8%EB%B9%84%203&page=2"
        );
    }
}
