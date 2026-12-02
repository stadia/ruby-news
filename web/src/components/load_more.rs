//! 목록 "더 보기". 이전 응답의 `pagination.next_page`가 있을 때만 보인다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::i18n::I18n;

#[component]
pub fn LoadMore(
    #[prop(into)] next_page: Signal<Option<String>>,
    #[prop(into)] pending: Signal<bool>,
    on_load: Callback<String>,
) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let label = i18n.t("load_more");
    view! {
        <Show when=move || next_page.with(Option::is_some)>
            <div class="mt-6 flex justify-center">
                <button
                    id="load-more"
                    type="button"
                    class="min-h-11 rounded-md bg-surface-muted px-4 py-2 text-sm font-medium text-content-secondary transition-colors hover:bg-surface aria-disabled:opacity-60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app"
                    // disabled는 키보드 포커스를 잃게 하므로 aria-disabled로 알리고 클릭만 무시한다.
                    aria-disabled=move || pending.get().to_string()
                    on:click=move |_| {
                        if pending.get_untracked() {
                            return;
                        }
                        if let Some(cursor) = next_page.get_untracked() {
                            on_load.run(cursor);
                        }
                    }
                >
                    {label.clone()}
                </button>
            </div>
        </Show>
    }
}
