//! 상단 내비게이션과 테마 전환(DESIGN.md §4 Navigation, §11 Theme Switching).

use std::sync::Arc;

use leptos::prelude::*;

use crate::components::icon::{Icon, MOON, SUN};
use crate::config::Config;
use crate::i18n::I18n;

const NAV_LINK: &str = "inline-flex min-h-11 items-center rounded-md px-3 py-2 text-sm font-medium text-content-secondary hover:bg-surface-muted hover:text-content focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand";

fn root_class_list() -> Option<web_sys::DomTokenList> {
    web_sys::window()
        .and_then(|w| w.document())
        .and_then(|d| d.document_element())
        .map(|e| e.class_list())
}

/// 셸의 사전 페인트 스크립트와 같은 규칙으로 루트 클래스를 바꾸고 `localStorage.theme`에 저장한다.
fn set_theme(dark: bool) {
    if let Some(classes) = root_class_list() {
        for (name, on) in [
            ("theme-dark", dark),
            ("dark", dark),
            ("theme-light", !dark),
            ("light", !dark),
        ] {
            let _ = classes.toggle_with_force(name, on);
        }
    }
    if let Some(storage) = web_sys::window().and_then(|w| w.local_storage().ok().flatten()) {
        let _ = storage.set_item("theme", if dark { "dark" } else { "light" });
    }
}

#[component]
fn ThemeToggle() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let dark = RwSignal::new(root_class_list().is_some_and(|c| c.contains("theme-dark")));
    let to_dark = i18n.t("theme.to_dark");
    let to_light = i18n.t("theme.to_light");
    view! {
        <button
            type="button"
            class="inline-flex size-11 items-center justify-center rounded-md text-content-secondary hover:bg-surface-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand"
            aria-label=move || if dark.get() { to_light.clone() } else { to_dark.clone() }
            on:click=move |_| {
                let next = !dark.get_untracked();
                set_theme(next);
                dark.set(next);
            }
        >
            {move || if dark.get() { view! { <Icon path=SUN class="size-5" /> } } else { view! { <Icon path=MOON class="size-5" /> } }}
        </button>
    }
}

#[component]
pub fn SiteHeader() -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let brand = match config.logo_url.clone() {
        Some(src) => view! { <img src=src alt=config.service_name.clone() class="h-7 w-auto" /> }.into_any(),
        None => view! { <span class="text-lg font-bold text-content">{config.service_name.clone()}</span> }.into_any(),
    };
    view! {
        <header class="bg-surface border-b border-border-strong border-t-4 border-t-brand">
            <nav aria-label=i18n.t("nav.aria_label") class="mx-auto flex max-w-5xl items-center gap-2 px-4 py-2">
                // 홈은 아직 SPA가 대체하지 않은 서버 화면이다.
                <a href="/" rel="external" class="mr-2 flex items-center">{brand}</a>
                <a href="/" rel="external" class=NAV_LINK>{i18n.t("nav.home")}</a>
                <a href="/articles" class=NAV_LINK>{i18n.t("nav.past_articles")}</a>
                <a href="/others" class=NAV_LINK>{i18n.t("nav.other_news")}</a>
                <div class="ml-auto">
                    <ThemeToggle />
                </div>
            </nav>
        </header>
    }
}
