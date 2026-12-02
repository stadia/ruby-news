use std::sync::Arc;

use leptos::prelude::*;

use crate::i18n::I18n;
use crate::pages::article_list::{ArticleList, ListSource};

#[component]
pub fn ArticlesOthers() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let heading = i18n.t("articles.others.heading");
    view! { <ArticleList source=Signal::stored(ListSource::Others) heading=Signal::stored(heading) /> }
}
