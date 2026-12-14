//! 하단 푸터(Rails `Components::Layout::Footer`와 같은 모양): 서비스 링크 → 저작권 → 약관 링크 → 테마 토글.
//! 링크는 서비스마다 달라 `config.json`의 `footer`에서 읽는다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::components::icon::{Icon, MOON_SOLID, RSS, SUN_SOLID, brand_icon};
use crate::config::{Config, FooterLink};
use crate::i18n::{I18n, Locale};

// md 이상은 링크의 `-my-3`로 줄 높이가 20px이 되므로, 줄바꿈되어도 44px 터치 영역이 겹치지 않게 줄 간격을 24px로 둔다.
const LINK_LIST: &str = "flex flex-wrap justify-center items-center text-sm font-medium text-content-secondary gap-x-4 gap-y-2 md:gap-y-6";

fn root_element() -> Option<web_sys::Element> {
    web_sys::window()
        .and_then(|w| w.document())
        .and_then(|d| d.document_element())
}

/// 셸과 같은 테마 클래스 한 쌍을 한 번에 적용한다. 저장에 실패해도 현재 페이지의 테마는 유지한다.
fn set_theme(root: &web_sys::Element, dark: bool) -> bool {
    let theme = if dark { "dark" } else { "light" };
    let theme_class = if dark { "theme-dark" } else { "theme-light" };
    let previous = root.class_name();
    let mut classes: Vec<_> = previous
        .split_ascii_whitespace()
        .filter(|name| !matches!(*name, "theme-dark" | "dark" | "theme-light" | "light"))
        .collect();
    classes.extend([theme_class, theme]);
    if let Err(error) = root.set_attribute("class", &classes.join(" ")) {
        leptos::logging::warn!("테마 클래스 적용 실패: {error:?}");
        return false;
    }

    match web_sys::window().map(|window| window.local_storage()) {
        Some(Ok(Some(storage))) => {
            if let Err(error) = storage.set_item("theme", theme) {
                leptos::logging::warn!("테마 저장 실패: {error:?}");
            }
        }
        Some(Err(error)) => leptos::logging::warn!("테마 저장소 접근 실패: {error:?}"),
        _ => leptos::logging::warn!("테마 저장소를 사용할 수 없습니다."),
    }
    true
}

/// Rails와 같이 지금 테마의 아이콘(라이트면 해)을 보이고, 이름은 누르면 바뀔 테마다.
#[component]
fn ThemeToggle() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let root = root_element();
    if root.is_none() {
        leptos::logging::warn!("테마를 적용할 루트 요소를 찾을 수 없습니다.");
    }
    let disabled = root.is_none();
    let dark = RwSignal::new(
        root.as_ref()
            .is_some_and(|el| el.class_list().contains("theme-dark")),
    );
    let to_dark = i18n.t("theme.to_dark");
    let to_light = i18n.t("theme.to_light");
    view! {
        <button
            type="button"
            class="-m-1 inline-flex size-11 items-center justify-center rounded-md text-content-secondary transition-colors hover:bg-surface-muted hover:text-content focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand"
            disabled=disabled
            aria-label=move || if dark.get() { to_light.clone() } else { to_dark.clone() }
            on:click=move |_| {
                let next = !dark.get_untracked();
                if root.as_ref().is_some_and(|el| set_theme(el, next)) {
                    dark.set(next);
                }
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
            None => {
                leptos::logging::warn!("알 수 없는 푸터 아이콘: {name}");
                ().into_any()
            }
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
                    // 누르는 영역은 44px(DESIGN.md). md 이상은 한 줄이라(현재 config.json 링크·문구 기준, 늘어나면 다시 확인) 음수 margin으로 줄 높이를 Rails 푸터(20px)와 같게 두고, 줄바꿈되는 모바일은 영역이 겹치지 않게 44px 그대로 둔다.
                    <a href=link.href.clone() target="_blank" rel=social_rel(link) class="flex min-h-11 min-w-11 md:-my-3 items-center justify-center gap-1 hover:underline hover:text-content">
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
                <li><a href=link.href.clone() rel="external" class="inline-flex min-h-11 min-w-11 md:-my-3 items-center justify-center hover:underline hover:text-content">{link.label(locale).to_string()}</a></li>
            }
        })
        .collect_view();

    view! {
        <footer class="bg-surface text-content-secondary rounded-lg shadow-sm m-4 md:mx-auto md:w-[calc(100%-3rem)] md:max-w-338 border border-border-strong border-t-2 border-t-brand">
            <div class="w-full mx-auto max-w-7xl p-4 flex flex-col items-center gap-3">
                <ul class=LINK_LIST>{social}</ul>
                <span class="text-sm text-content-secondary text-center">
                    "© " {year}
                    <a href="/" class="hover:underline hover:text-content transition-colors duration-200">{site_name}</a>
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
