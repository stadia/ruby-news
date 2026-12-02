//! 목록 화면 공용 본체(지난 글·그 밖의 뉴스·태그). 첫 페이지는 Resource, "더 보기"는 Action으로 읽는다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_query_map;
use wasm_bindgen::JsCast;

use crate::api::{self, encode_component};
use crate::components::article_card::ArticleCard;
use crate::components::load_more::LoadMore;
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::{Article, ArticlesPage};

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum ListSource {
    Index { search: Option<String> },
    Others,
    Tag(String),
}

impl ListSource {
    /// 계약의 목록 엔드포인트 경로. `page`는 이전 응답의 `pagination.next_page` 값이다.
    pub fn path(&self, page: Option<&str>) -> String {
        let (base, mut query) = match self {
            Self::Index { search } => (
                "/articles".to_string(),
                search
                    .iter()
                    .filter(|s| !s.is_empty())
                    .map(|s| format!("search={}", encode_component(s)))
                    .collect::<Vec<_>>(),
            ),
            Self::Others => ("/articles/others".to_string(), Vec::new()),
            Self::Tag(keyword) => (
                format!("/articles/tag/{}", encode_component(keyword)),
                Vec::new(),
            ),
        };
        if let Some(page) = page {
            query.push(format!("page={}", encode_component(page)));
        }
        if query.is_empty() {
            base
        } else {
            format!("{base}?{}", query.join("&"))
        }
    }
}

/// URL의 `?page=N`(예전 Rails 목록 링크)을 첫 요청에 쓸 값으로 거른다. 양의 정수가 아니면 무시한다.
fn initial_page(raw: Option<String>) -> Option<String> {
    raw.filter(|page| page.parse::<u32>().is_ok_and(|n| n > 0))
}

/// 목록 개수 문구(`articles.*.count`). 검색어가 있으면 뒤에 붙인다.
pub fn count_text(i18n: &I18n, count: u32, search: Option<&str>) -> String {
    let text = i18n.t_with("articles.count", &[("count", &count.to_string())]);
    match search.filter(|s| !s.is_empty()) {
        Some(search) => format!("{text} {search}"),
        None => text,
    }
}

#[component]
pub fn ArticleList(
    #[prop(into)] source: Signal<ListSource>,
    #[prop(into)] heading: Signal<String>,
) -> impl IntoView {
    view! {
        <section aria-labelledby="list-heading">
            <h1 id="list-heading" tabindex="-1" class="mb-4 scroll-m-20 text-3xl font-bold tracking-tight text-content lg:text-4xl">{heading}</h1>
            // 키가 바뀌면 첫 페이지, 커서, pending을 함께 폐기한다. A → B → A도 새 목록이다.
            <For each=move || [source.get()] key=ListSource::clone let:list_source>
                <ListResults source=list_source />
            </For>
        </section>
    }
}

#[component]
fn ListResults(source: ListSource) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let api_base = config.api_base.clone();
    // 목록이 만들어지는 시점의 URL만 본다. 이후 "더 보기"는 next_page 커서를 따른다.
    let first_path =
        source.path(initial_page(use_query_map().read_untracked().get("page")).as_deref());
    let first = LocalResource::new({
        let api_base = api_base.clone();
        move || {
            let path = first_path.clone();
            let api_base = api_base.clone();
            async move { api::get::<ArticlesPage>(&api_base, &path).await }
        }
    });
    let extra = RwSignal::new(Vec::<Article>::new());
    let next_page = RwSignal::new(None::<String>);
    let more_failed = RwSignal::new(false);
    Effect::new(move |_| match first.get() {
        Some(Ok(page)) => {
            extra.set(Vec::new());
            next_page.set(page.pagination.next_page);
        }
        Some(Err(_)) => next_page.set(None),
        None => {}
    });

    let more = Action::new_local({
        let source = source.clone();
        move |cursor: &String| {
            let path = source.path(Some(cursor));
            let api_base = api_base.clone();
            async move { api::get::<ArticlesPage>(&api_base, &path).await }
        }
    });
    Effect::new(move |_| {
        let Some(result) = more.value().get() else {
            return;
        };
        match result {
            Ok(page) => {
                extra.update(|articles| articles.extend(page.articles));
                if page.pagination.next_page.is_none()
                    && document()
                        .active_element()
                        .is_some_and(|element| element.id() == "load-more")
                    && let Some(heading) = document().get_element_by_id("list-heading")
                    && let Ok(heading) = heading.dyn_into::<web_sys::HtmlElement>()
                {
                    let _ = heading.focus();
                }
                next_page.set(page.pagination.next_page);
            }
            Err(_) => more_failed.set(true),
        }
    });

    let loading = i18n.t("loading");
    let failed = i18n.t("error.generic");
    let more_error = failed.clone();
    let retry = i18n.t("retry");

    view! {
        <Transition fallback=move || view! { <p role="status" class="text-sm text-content-muted">{loading.clone()}</p> }>
                {move || {
                    first
                        .get()
                        .map(|result| match result {
                            Err(_) => view! {
                                <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p>
                                <button type="button" class="min-h-11 text-link" on:click=move |_| first.refetch()>{retry.clone()}</button>
                            }.into_any(),
                            Ok(page) => {
                                let search = match &source {
                                    ListSource::Index { search } => search.as_deref(),
                                    _ => None,
                                };
                                view! {
                                    <p class="mb-8 text-lg text-content-secondary">
                                        {count_text(&i18n, page.pagination.count, search)}
                                    </p>
                                    <ul class="space-y-6 lg:space-y-8">
                                        {page.articles.into_iter().map(|article| view! { <li><ArticleCard article /></li> }).collect_view()}
                                        <For each=move || extra.get() key=|article| article.slug.clone() let:article>
                                            <li><ArticleCard article /></li>
                                        </For>
                                    </ul>
                                }
                                .into_any()
                            }
                        })
                }}
            </Transition>
            <LoadMore
                next_page
                pending=more.pending()
                on_load=Callback::new(move |cursor| {
                    more_failed.set(false);
                    more.dispatch(cursor);
                })
            />
            <p role="status" class="mt-2 text-center text-sm text-danger-text">
                {move || more_failed.get().then(|| more_error.clone())}
            </p>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn count_text_appends_search_term() {
        let ko = I18n::new(crate::i18n::Locale::Ko);
        assert_eq!(count_text(&ko, 3, None), "3개의 글이 있습니다");
        assert_eq!(count_text(&ko, 0, Some("")), "0개의 글이 있습니다");
        assert_eq!(
            count_text(&ko, 12, Some("rails")),
            "12개의 글이 있습니다 rails"
        );
    }

    #[test]
    fn initial_page_accepts_only_positive_integers() {
        let page = |s: &str| initial_page(Some(s.to_string()));
        assert_eq!(page("3").as_deref(), Some("3"));
        for bad in ["0", "-1", "abc", "", "2x", "1.5"] {
            assert_eq!(page(bad), None, "{bad}");
        }
        assert_eq!(initial_page(None), None);
        assert_eq!(
            ListSource::Tag("ruby".into()).path(page("2").as_deref()),
            "/articles/tag/ruby?page=2"
        );
    }

    #[test]
    fn builds_list_paths_with_encoded_query() {
        assert_eq!(ListSource::Index { search: None }.path(None), "/articles");
        assert_eq!(
            ListSource::Index {
                search: Some("rails 8".into())
            }
            .path(Some("c1")),
            "/articles?search=rails%208&page=c1"
        );
        assert_eq!(
            ListSource::Index {
                search: Some(String::new())
            }
            .path(None),
            "/articles"
        );
        assert_eq!(
            ListSource::Others.path(Some("x")),
            "/articles/others?page=x"
        );
        assert_eq!(
            ListSource::Tag("루비".into()).path(None),
            "/articles/tag/%EB%A3%A8%EB%B9%84"
        );
    }
}
