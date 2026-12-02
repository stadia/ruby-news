use std::sync::Arc;

use leptos::prelude::*;

use crate::i18n::I18n;

#[component]
pub fn NotFound() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    view! { <p role="alert" class="text-sm text-content-secondary">{i18n.t("error.not_found")}</p> }
}
