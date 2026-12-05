use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_query_map;

use crate::components::search_tabs::SearchSource;
use crate::i18n::I18n;
use crate::pages::article_list::{ArticleList, ListSource};
use crate::pages::article_search::ArticleSearch;

/// Rails `Articles::SearchTerm::MAX_LENGTH`.
const SEARCH_TERM_MAX_LENGTH: usize = 100;

/// Rails 검색어 정규화와 같다: 앞뒤 공백을 지우고 100자로 자른 뒤, 공백뿐이면 `None`.
/// Ruby `strip`처럼 ASCII 공백·NUL·수직 탭만 지우되, 남은 문자가 유니코드 공백(U+3000·NBSP 등)뿐이면
/// 서버의 ActiveSupport `.presence`와 같이 `None`으로 본다.
pub fn normalize_search(search: Option<&str>) -> Option<String> {
    let term: String = search?
        .trim_matches(|c: char| c.is_ascii_whitespace() || c == '\0' || c == '\x0b')
        .chars()
        .take(SEARCH_TERM_MAX_LENGTH)
        .collect();
    (!term.chars().all(char::is_whitespace)).then_some(term)
}

/// 1 이상의 정수가 아니면 1.
pub fn parse_page(page: Option<&str>) -> u32 {
    page.and_then(|p| p.parse::<u32>().ok())
        .filter(|p| *p >= 1)
        .unwrap_or(1)
}

#[component]
pub fn ArticlesIndex() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let query = use_query_map();
    let search = Memo::new(move |_| normalize_search(query.read().get("search").as_deref()));
    let source =
        Memo::new(move |_| SearchSource::from_query(query.read().get("source").as_deref()));
    let page = Memo::new(move |_| parse_page(query.read().get("page").as_deref()));
    // 검색 화면 안에서 검색어·페이지만 바뀌면 화면을 다시 만들지 않는다(사이드바도 그대로).
    let searching = Memo::new(move |_| search.with(Option::is_some));
    let heading = i18n.t("articles.index.heading");
    move || {
        if searching.get() {
            let search = Signal::derive(move || search.get().unwrap_or_default());
            view! { <ArticleSearch search source page /> }.into_any()
        } else {
            let source = Signal::stored(ListSource::Index);
            view! { <ArticleList source heading=Signal::stored(heading.clone()) /> }.into_any()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalizes_search_like_rails() {
        assert_eq!(normalize_search(None), None);
        assert_eq!(normalize_search(Some("   ")), None);
        assert_eq!(normalize_search(Some(" rails ")), Some("rails".into()));
        let long = "가".repeat(150);
        assert_eq!(normalize_search(Some(&long)).unwrap().chars().count(), 100);
    }

    #[test]
    fn strips_only_ruby_strip_whitespace() {
        assert_eq!(normalize_search(Some("\0")), None);
        assert_eq!(normalize_search(Some("\u{3000}")), None);
        assert_eq!(normalize_search(Some("\u{a0}")), None);
        assert_eq!(normalize_search(Some("\x0b rails\0")), Some("rails".into()));
        assert_eq!(
            normalize_search(Some("\u{3000}rails\u{3000}")),
            Some("\u{3000}rails\u{3000}".into())
        );
    }

    #[test]
    fn page_falls_back_to_one() {
        assert_eq!(parse_page(None), 1);
        assert_eq!(parse_page(Some("0")), 1);
        assert_eq!(parse_page(Some("-2")), 1);
        assert_eq!(parse_page(Some("x")), 1);
        assert_eq!(parse_page(Some("3")), 3);
    }
}
