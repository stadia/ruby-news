use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_query_map;

use crate::i18n::I18n;
use crate::pages::article_list::{ArticleList, ListSource};

#[component]
pub fn ArticlesIndex() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let query = use_query_map();
    let source = Signal::derive(move || ListSource::Index {
        search: query.read().get("search"),
    });
    let heading = i18n.t("articles.index.heading");
    view! { <ArticleList source heading=Signal::stored(heading) /> }
}
