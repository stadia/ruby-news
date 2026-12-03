//! 하단 푸터(Rails `Components::Layout::Footer`와 같은 모양): 서비스 링크 → 저작권 → 약관 링크 → 테마 토글.
//! 링크는 서비스마다 달라 `config.json`의 `footer`에서 읽는다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::components::icon::{Icon, MOON_SOLID, RSS, SUN_SOLID, brand_icon};
use crate::config::{Config, FooterLink};
use crate::i18n::{I18n, Locale};

const LINK_LIST: &str = "flex flex-wrap justify-center items-center text-sm font-medium text-content-secondary gap-x-4 gap-y-2";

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

/// Rails와 같이 지금 테마의 아이콘(라이트면 해)을 보이고, 이름은 누르면 바뀔 테마다.
#[component]
fn ThemeToggle() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let dark = RwSignal::new(root_class_list().is_some_and(|c| c.contains("theme-dark")));
    let to_dark = i18n.t("theme.to_dark");
    let to_light = i18n.t("theme.to_light");
    view! {
        <button
            type="button"
            class="inline-flex size-11 items-center justify-center rounded-md text-content-secondary transition-colors hover:bg-surface-muted hover:text-content focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand"
            aria-label=move || if dark.get() { to_light.clone() } else { to_dark.clone() }
            on:click=move |_| {
                let next = !dark.get_untracked();
                set_theme(next);
                dark.set(next);
            }
        >
            {move || {
                let path = if dark.get() { MOON_SOLID } else { SUN_SOLID };
                view! { <Icon path=path class="size-4" solid=true /> }
            }}
        </button>
    }
}

#[component]
fn LinkIcon(name: Option<String>) -> impl IntoView {
    match name.as_deref() {
        Some("rss") => view! { <Icon path=RSS class="size-5" /> }.into_any(),
        Some(name) => match brand_icon(name) {
            Some((view_box, path)) => view! {
                <svg class="size-5" aria-hidden="true" xmlns="http://www.w3.org/2000/svg" fill="currentColor" viewBox=view_box>
                    <path d=path></path>
                </svg>
            }
            .into_any(),
            None => ().into_any(),
        },
        None => ().into_any(),
    }
}

/// 서비스 링크는 새 탭으로 연다. `rel_me`는 Mastodon 프로필 인증용이다.
fn social_rel(link: &FooterLink) -> &'static str {
    if link.rel_me {
        "me noopener noreferrer"
    } else {
        "noopener noreferrer"
    }
}

#[component]
pub fn SiteFooter() -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let locale: Locale = i18n.locale();
    let footer = config.footer.clone();
    let year = footer
        .copyright_year
        .map(|y| format!("{y} "))
        .unwrap_or_default();
    // Rails `layout.site_name`과 같은 "이름 | 부제".
    let site_name = match config.subtitle(locale) {
        Some(subtitle) => format!("{} | {subtitle}", config.service_name),
        None => config.service_name.clone(),
    };

    let social = footer
        .social_links
        .iter()
        .map(|link| {
            view! {
                <li>
                    <a href=link.href.clone() target="_blank" rel=social_rel(link) class="hover:underline hover:text-content flex items-center gap-1">
                        <LinkIcon name=link.icon.clone() />
                        {link.label(locale).to_string()}
                    </a>
                </li>
            }
        })
        .collect_view();
    let legal = footer
        .legal_links
        .iter()
        .map(|link| {
            view! {
                <li><a href=link.href.clone() rel="external" class="hover:underline hover:text-content">{link.label(locale).to_string()}</a></li>
            }
        })
        .collect_view();

    view! {
        <footer class="bg-surface text-content-secondary rounded-lg shadow-sm m-4 border border-border-strong border-t-2 border-t-brand">
            <div class="w-full mx-auto max-w-7xl p-4 flex flex-col items-center gap-3">
                <ul class=LINK_LIST>{social}</ul>
                <span class="text-sm text-content-secondary text-center">
                    "© " {year}
                    <a href="/" rel="external" class="hover:underline hover:text-content transition-colors duration-200">{site_name}</a>
                    ". All Rights Reserved."
                </span>
                <ul class=LINK_LIST>{legal}</ul>
                <div class="flex items-center gap-2 text-sm text-content-secondary">
                    <span>{i18n.t("theme.label")}</span>
                    <ThemeToggle />
                </div>
            </div>
        </footer>
    }
}
