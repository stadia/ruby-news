use leptos::prelude::*;
use leptos_router::hooks::use_params_map;

use crate::pages::article_list::{ArticleList, ListSource};

#[component]
pub fn ArticlesTag() -> impl IntoView {
    let params = use_params_map();
    let keyword = Memo::new(move |_| params.read().get("keyword").unwrap_or_default());
    let source = Signal::derive(move || ListSource::Tag(keyword.get()));
    let heading = Signal::derive(move || format!("#{}", keyword.get()));
    view! { <ArticleList source heading /> }
}
