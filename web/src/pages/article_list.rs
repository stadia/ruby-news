//! 목록 화면 공용 본체(지난 글·그 밖의 뉴스·태그). 첫 페이지는 Resource, "더 보기"는 Action으로 읽는다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::{self, encode_component};
use crate::components::article_card::ArticleCard;
use crate::components::load_more::LoadMore;
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::{Article, ArticlesPage};

#[derive(Clone, Debug, PartialEq, Eq)]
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

/// "더 보기" 응답은 보낸 시점의 소스가 지금 소스와 같을 때만 목록에 붙인다.
pub fn accepts_more(dispatched: &ListSource, current: &ListSource) -> bool {
    dispatched == current
}

#[component]
pub fn ArticleList(
    #[prop(into)] source: Signal<ListSource>,
    #[prop(into)] heading: Signal<String>,
) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let api_base = config.api_base.clone();

    let first = LocalResource::new({
        let api_base = api_base.clone();
        move || {
            let path = source.get().path(None);
            let api_base = api_base.clone();
            async move { api::get::<ArticlesPage>(&api_base, &path).await }
        }
    });
    let extra = RwSignal::new(Vec::<Article>::new());
    let next_page = RwSignal::new(None::<String>);
    let more_failed = RwSignal::new(false);
    // 소스가 바뀌면 이전 소스의 추가 기사와 커서를 바로 버린다(새 첫 페이지가 올 때까지 더 보기 숨김).
    Effect::new(move |_| {
        source.track();
        extra.set(Vec::new());
        next_page.set(None);
        more_failed.set(false);
    });
    Effect::new(move |_| match first.get() {
        Some(Ok(page)) => {
            extra.set(Vec::new());
            next_page.set(page.pagination.next_page);
        }
        Some(Err(_)) => next_page.set(None),
        None => {}
    });

    let more = Action::new_local(move |(dispatched, cursor): &(ListSource, String)| {
        let path = dispatched.path(Some(cursor));
        let dispatched = dispatched.clone();
        let api_base = api_base.clone();
        async move { (dispatched, api::get::<ArticlesPage>(&api_base, &path).await) }
    });
    Effect::new(move |_| {
        let Some((dispatched, result)) = more.value().get() else {
            return;
        };
        if !accepts_more(&dispatched, &source.get_untracked()) {
            return;
        }
        match result {
            Ok(page) => {
                extra.update(|articles| articles.extend(page.articles));
                next_page.set(page.pagination.next_page);
            }
            Err(_) => more_failed.set(true),
        }
    });

    let loading = i18n.t("loading");
    let failed = i18n.t("error.generic");
    let more_error = failed.clone();

    view! {
        <section aria-labelledby="list-heading">
            <h1 id="list-heading" class="mb-4 scroll-m-20 text-3xl font-bold tracking-tight text-content lg:text-4xl">{heading}</h1>
            <Transition fallback=move || view! { <p class="text-sm text-content-muted">{loading.clone()}</p> }>
                {move || {
                    first
                        .get()
                        .map(|result| match result {
                            Err(_) => view! { <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p> }.into_any(),
                            Ok(page) => {
                                let search = match source.get_untracked() {
                                    ListSource::Index { search } => search,
                                    _ => None,
                                };
                                view! {
                                    <p class="mb-8 text-lg text-content-secondary">
                                        {count_text(&i18n, page.pagination.count, search.as_deref())}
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
                    more.dispatch((source.get_untracked(), cursor));
                })
            />
            <p role="status" class="mt-2 text-center text-sm text-danger-text">
                {move || more_failed.get().then(|| more_error.clone())}
            </p>
        </section>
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
    fn accepts_more_results_only_for_the_current_source() {
        let tag_a = ListSource::Tag("a".into());
        assert!(accepts_more(&tag_a, &ListSource::Tag("a".into())));
        assert!(!accepts_more(&tag_a, &ListSource::Tag("b".into())));
        assert!(!accepts_more(&ListSource::Others, &tag_a));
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
