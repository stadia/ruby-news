use std::sync::Arc;

use leptos::prelude::*;

use crate::i18n::I18n;
use crate::pages::article_list::{ArticleList, ListSource};

#[component]
pub fn ArticlesIndex() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let source = Signal::stored(ListSource::Index);
    let heading = i18n.t("articles.index.heading");
    view! { <ArticleList source heading=Signal::stored(heading) /> }
}
