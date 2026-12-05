//! 검색 소스 탭(Ruby-News·Google). Rails `Components::Articles::SearchTabs`와 같은 마크업이다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::encode_component;
use crate::i18n::I18n;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum SearchSource {
    RubyNews,
    Google,
}

impl SearchSource {
    /// `source` 쿼리 값. `"google"`만 Google이고 나머지는 Ruby-News다.
    pub fn from_query(source: Option<&str>) -> Self {
        match source {
            Some("google") => Self::Google,
            _ => Self::RubyNews,
        }
    }

    fn param(self) -> &'static str {
        match self {
            Self::RubyNews => "ruby_news",
            Self::Google => "google",
        }
    }
}

#[component]
pub fn SearchTabs(#[prop(into)] search: Signal<String>, source: SearchSource) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let tab = move |label: String, tab_source: SearchSource| {
        let active = source == tab_source;
        let state = if active {
            "border-brand text-accent-text"
        } else {
            "border-border-subtle text-content-muted"
        };
        view! {
            <a
                aria-current=active.then_some("page")
                aria-selected=active.to_string()
                class=format!("inline-flex border-b-2 px-4 py-3 text-sm font-medium transition-colors {state}")
                // Rails `articles_path(source:, search:)`와 같은 순서(키 알파벳순)다.
                href=move || format!("/articles?search={}&source={}", encode_component(&search.get()), tab_source.param())
                role="tab"
            >
                {label}
            </a>
        }
    };
    view! {
        <nav aria-label=i18n.t("articles.index.search_source") class="mb-8 border-b border-border-subtle" role="tablist">
            {tab(i18n.t("articles.index.tabs.ruby_news"), SearchSource::RubyNews)}
            {tab(i18n.t("articles.index.tabs.google"), SearchSource::Google)}
        </nav>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_google_query_selects_google() {
        assert_eq!(
            SearchSource::from_query(Some("google")),
            SearchSource::Google
        );
        assert_eq!(SearchSource::from_query(None), SearchSource::RubyNews);
        assert_eq!(SearchSource::from_query(Some("x")), SearchSource::RubyNews);
    }
}
