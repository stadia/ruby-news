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
    Effect::new(move |_| {
        if let Some(Ok(page)) = first.get() {
            extra.set(Vec::new());
            next_page.set(page.pagination.next_page);
        }
    });

    let more = Action::new_local(move |cursor: &String| {
        let path = source.get_untracked().path(Some(cursor));
        let api_base = api_base.clone();
        async move { api::get::<ArticlesPage>(&api_base, &path).await }
    });
    Effect::new(move |_| {
        if let Some(Ok(page)) = more.value().get() {
            extra.update(|articles| articles.extend(page.articles));
            next_page.set(page.pagination.next_page);
        }
    });

    let loading = i18n.t("loading");
    let failed = i18n.t("error.generic");
    let empty = i18n.t("articles.empty");

    view! {
        <section aria-labelledby="list-heading">
            <h1 id="list-heading" class="text-3xl md:text-4xl font-bold text-content">{heading}</h1>
            <Transition fallback=move || view! { <p class="mt-6 text-sm text-content-muted">{loading.clone()}</p> }>
                {move || {
                    first
                        .get()
                        .map(|result| match result {
                            Err(_) => view! { <p role="alert" class="mt-6 text-sm text-danger-text">{failed.clone()}</p> }.into_any(),
                            Ok(page) if page.articles.is_empty() => view! { <p class="mt-6 text-sm text-content-muted">{empty.clone()}</p> }.into_any(),
                            Ok(page) => view! {
                                <ul class="mt-6 grid gap-3 md:gap-4">
                                    {page.articles.into_iter().map(|article| view! { <li><ArticleCard article /></li> }).collect_view()}
                                    <For each=move || extra.get() key=|article| article.slug.clone() let:article>
                                        <li><ArticleCard article /></li>
                                    </For>
                                </ul>
                            }.into_any(),
                        })
                }}
            </Transition>
            <LoadMore next_page pending=more.pending() on_load=Callback::new(move |cursor| { more.dispatch(cursor); }) />
        </section>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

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
