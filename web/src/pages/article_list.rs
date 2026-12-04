//! 목록 화면 공용 본체(지난 글·그 밖의 뉴스·태그). 첫 페이지는 Resource, "더 보기"는 Action으로 읽는다.

use std::sync::Arc;

use leptos::prelude::*;
use wasm_bindgen::JsCast;

use crate::api::ApiError;
use crate::api::{self, encode_component};
use crate::components::article_card::ArticleCard;
use crate::components::list_sidebar::{RecentBlogPostsSidebar, TagsSidebar};
use crate::components::load_more::LoadMore;
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::{Article, ArticlesPage, Sidebar};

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

/// 목록 개수 문구(`articles.*.count`). 검색어가 있으면 뒤에 붙인다.
pub fn count_text(i18n: &I18n, count: u32, search: Option<&str>) -> String {
    let text = i18n.t_with("articles.count", &[("count", &count.to_string())]);
    match search.filter(|s| !s.is_empty()) {
        Some(search) => format!("{text} {search}"),
        None => text,
    }
}

impl ListSource {
    /// 태그 화면이면 사이드바에서 강조할 태그.
    fn current_tag(&self) -> Option<String> {
        match self {
            Self::Tag(keyword) => Some(keyword.clone()),
            _ => None,
        }
    }
}

/// 사이드바 데이터. `RwSignal`로 전달해 `<Transition>`이 사이드바 응답을 기다리지 않게 한다.
#[derive(Clone, Copy)]
struct SidebarData(RwSignal<Option<Sidebar>>);

/// 사이드바는 보조 정보라 불러오지 못하면 그리지 않는다(목록은 그대로 보인다).
fn loaded_sidebar() -> Option<Sidebar> {
    expect_context::<SidebarData>().0.get()
}

#[component]
pub fn ArticleList(
    #[prop(into)] source: Signal<ListSource>,
    #[prop(into)] heading: Signal<String>,
) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let sidebar_resource = LocalResource::new(move || {
        let api_base = config.api_base.clone();
        async move { api::get::<Sidebar>(&api_base, "/sidebar").await }
    });
    let sidebar = RwSignal::new(None::<Sidebar>);
    Effect::new(move |_| match sidebar_resource.get() {
        Some(Ok(data)) => sidebar.set(Some(data)),
        Some(Err(ApiError::NotFound)) => {
            // /sidebar 404는 배포 불일치 등 예기치 않은 오류이므로 로그를 남긴다.
            leptos::logging::error!("API /sidebar: NotFound");
            sidebar.set(None);
        }
        Some(Err(_)) => sidebar.set(None),
        None => {}
    });
    provide_context(SidebarData(sidebar));
    // Rails처럼 지난 글은 제목이 전체 폭, 나머지는 제목이 목록 칸 안에 있다.
    let full_width_heading = move || matches!(source.get(), ListSource::Index { .. });
    let h1 = move || {
        view! { <h1 id="list-heading" tabindex="-1" class="mb-4 scroll-m-20 text-3xl font-bold tracking-tight text-content lg:text-4xl">{heading}</h1> }
    };
    view! {
        <section aria-labelledby="list-heading">
            {move || full_width_heading().then(h1)}
            <div class="flex flex-col gap-6 lg:flex-row">
                <div class="min-w-0 flex-1">
                    {move || (!full_width_heading()).then(h1)}
                    // 키가 바뀌면 첫 페이지, 커서, pending을 함께 폐기한다. A → B → A도 새 목록이다.
                    <For each=move || [source.get()] key=ListSource::clone let:list_source>
                        <ListResults source=list_source />
                    </For>
                </div>
                {move || {
                    let source = source.get();
                    loaded_sidebar().map(|sidebar| {
                        let recent = (source.current_tag().is_none())
                            .then(|| view! { <RecentBlogPostsSidebar posts=sidebar.recent_blog_posts /> });
                        view! {
                            <div class="hidden w-full shrink-0 space-y-6 lg:block lg:w-72">
                                {recent}
                                <TagsSidebar tags=sidebar.tags current_tag=source.current_tag() />
                            </div>
                        }
                    })
                }}
            </div>
        </section>
    }
}

#[component]
fn ListResults(source: ListSource) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let api_base = config.api_base.clone();
    let first_path = source.path(None);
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
                                    {let current_tag = source.current_tag();
                                    move || {
                                        loaded_sidebar().map(|sidebar| {
                                            view! {
                                                <div class="mb-6 lg:hidden">
                                                    <TagsSidebar tags=sidebar.tags current_tag=current_tag.clone() />
                                                </div>
                                            }
                                        })
                                    }}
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

    #[test]
    fn current_tag_returns_keyword_only_for_tag_source() {
        assert_eq!(ListSource::Index { search: None }.current_tag(), None);
        assert_eq!(
            ListSource::Index {
                search: Some("rails".into())
            }
            .current_tag(),
            None
        );
        assert_eq!(ListSource::Others.current_tag(), None);
        assert_eq!(
            ListSource::Tag("rails".into()).current_tag(),
            Some("rails".into())
        );
    }
}
