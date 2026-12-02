//! 상단 내비게이션(Rails `Components::Layout::NavBar`와 같은 구성, DESIGN.md §4 Navigation):
//! 브랜드(서비스 이름 || 부제) → 모바일 메뉴 토글 → 메뉴(링크·검색). 테마 전환은 SPA에 푸터가 없어 헤더에 둔다.
//! 로그인 상태 항목(피드·글 등록·사용자 메뉴·로그인 링크)은 `GET /account`의 `links`로 그린다.
//! 경로는 백엔드 고유라 하드코딩하지 않고, 모두 서버 화면이므로 `rel="external"`이다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::components::A;
use leptos_router::hooks::{use_location, use_query_map};

use crate::api::{self, ApiError};
use crate::components::icon::{BARS_3, Icon, MOON, SUN, X_MARK};
use crate::config::Config;
use crate::i18n::{I18n, Locale};
use crate::types::Account;

const NAV_LINK: &str = "flex min-h-11 items-center rounded-sm px-4 text-content-secondary transition-colors duration-150 hover:text-content aria-[current=page]:text-accent-text focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand md:px-0";
const ICON_BUTTON: &str = "inline-flex size-11 items-center justify-center rounded-lg text-content hover:bg-surface-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface";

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

/// 메뉴 목록 클래스. 모바일은 열렸을 때만 보이는 패널, `md` 이상은 항상 가로 목록이다.
pub fn menu_class(open: bool, locale: Locale) -> String {
    // 일본어는 메뉴 텍스트 폭이 넓어 데스크톱 간격을 좁힌다(Rails NavBar와 같음).
    let spacing = match locale {
        Locale::Ja => "md:gap-x-4",
        Locale::Ko => "md:gap-x-8",
    };
    let visibility = if open { "flex" } else { "hidden" };
    format!(
        "{visibility} mt-4 w-full flex-col gap-y-3 rounded-lg border border-border-strong bg-surface-muted p-4 font-medium md:mt-0 md:flex md:w-auto md:flex-row md:items-center md:gap-y-0 md:border-0 md:bg-surface md:p-0 {spacing}"
    )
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
            class=ICON_BUTTON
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
fn SearchForm() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let query = use_query_map();
    let current = move || query.read().get("search").unwrap_or_default();
    let label = i18n.t("search.aria_label");
    let form_label = label.clone();
    let placeholder = i18n.t("search.placeholder");
    let submit = i18n.t("search.submit");
    view! {
        // 검색 탭과 제안을 제공하는 Rails 화면으로 브라우저가 직접 이동한다.
        <form action="/articles" method="get" role="search" aria-label=form_label class="flex items-center gap-2">
            <input
                type="search"
                name="search"
                prop:value=current
                placeholder=placeholder
                aria-label=label
                class="min-h-11 w-40 rounded-lg border border-input bg-app px-3 py-2 text-sm text-content placeholder:text-content-muted focus:border-transparent focus:outline-none focus:ring-2 focus:ring-brand md:w-48"
            />
            <button
                type="submit"
                class="min-h-11 rounded-lg border border-brand-solid bg-brand-solid px-4 text-sm font-medium text-brand-foreground transition-colors duration-150 hover:bg-brand-solid-hover focus:outline-none focus:ring-2 focus:ring-brand focus:ring-offset-2 focus:ring-offset-surface"
            >
                {submit}
            </button>
        </form>
    }
}

/// `/account` 조회 결과. 로딩 중이나 401 외 오류에서는 계정 항목을 그리지 않는다(`Hidden`).
#[derive(Clone, Debug, PartialEq)]
pub enum AccountState {
    Hidden,
    Anonymous,
    User(Account),
}

impl AccountState {
    fn from_result(result: Option<Result<Account, ApiError>>) -> Self {
        match result {
            Some(Ok(account)) => Self::User(account),
            Some(Err(ApiError::Unauthorized)) => Self::Anonymous,
            _ => Self::Hidden,
        }
    }
}

/// 검색 폼 앞의 로그인 전용 링크(피드·글 등록).
#[component]
pub fn AccountPrimaryLinks(state: AccountState) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    match state {
        AccountState::User(account) => view! {
            <li><a href=account.links.feed rel="external" class=NAV_LINK>{i18n.t("nav.feed")}</a></li>
            <li><a href=account.links.new_article rel="external" class=NAV_LINK>{i18n.t("nav.new_article")}</a></li>
        }
        .into_any(),
        _ => ().into_any(),
    }
}

/// 검색 폼 뒤의 사용자 메뉴(`<details>`로 키보드·JS 없이 열림) 또는 로그인 링크.
#[component]
pub fn AccountMenu(state: AccountState, login_href: String) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    match state {
        AccountState::Hidden => ().into_any(),
        AccountState::Anonymous => {
            view! { <li><a href=login_href rel="external" class=NAV_LINK>{i18n.t("nav.login")}</a></li> }
                .into_any()
        }
        AccountState::User(account) => {
            // Rails NavBar와 같은 우선순위: username, 비어 있으면 name.
            let label = Some(account.user.username.clone())
                .filter(|u| !u.is_empty())
                .or(account.user.name.clone())
                .unwrap_or_default();
            let item = "flex min-h-11 items-center rounded-sm px-4 text-content-secondary hover:bg-surface-muted hover:text-content focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand";
            view! {
                <li class="relative">
                    <details class="group">
                        <summary
                            class="flex min-h-11 cursor-pointer list-none items-center gap-1 rounded-sm px-4 text-content hover:text-link-hover focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand md:px-0 [&::-webkit-details-marker]:hidden"
                        >
                            {label}
                        </summary>
                        <ul class="mt-1 flex flex-col rounded-lg border border-border-strong bg-surface p-1 md:absolute md:right-0 md:z-10 md:min-w-40">
                            <li><a href=account.links.profile rel="external" class=item>{i18n.t("nav.profile")}</a></li>
                            <li><a href=account.links.settings rel="external" class=item>{i18n.t("nav.settings")}</a></li>
                            <li><a href=account.links.logout rel="external" class=item>{i18n.t("nav.logout")}</a></li>
                        </ul>
                    </details>
                </li>
            }
            .into_any()
        }
    }
}

#[component]
pub fn SiteHeader() -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let locale = i18n.locale();
    let open = RwSignal::new(false);
    let (nav_label, toggle_label) = (i18n.t("nav.aria_label"), i18n.t("nav.menu_toggle"));
    let (home, past, others) = (
        i18n.t("nav.home"),
        i18n.t("nav.past_articles"),
        i18n.t("nav.other_news"),
    );

    // 페이지를 옮기면 모바일 메뉴를 닫는다.
    let location = use_location();
    // 첫 실행(마운트 직후 지연 실행)에는 닫지 않는다. 그 사이 열린 메뉴를 덮지 않도록.
    Effect::new(move |previous: Option<()>| {
        location.pathname.track();
        location.search.track();
        if previous.is_some() {
            open.set(false);
        }
    });

    let account = LocalResource::new({
        let api_base = config.api_base.clone();
        move || {
            let api_base = api_base.clone();
            async move {
                let result = api::get::<Account>(&api_base, "/account").await;
                // 공유 API는 정상 흐름인 404를 로깅하지 않지만, 여기서는 계약 오류다.
                if matches!(result, Err(ApiError::NotFound)) {
                    leptos::logging::error!("API /account: unexpected 404");
                }
                result
            }
        }
    });
    let login_url = config.login_url.clone();
    let state = move || AccountState::from_result(account.get());
    let login_href = move || {
        let return_to = format!("{}{}", location.pathname.get(), location.search.get());
        api::login_redirect_url(&login_url, &return_to)
    };

    let brand = match config.logo_url.clone() {
        Some(src) => {
            view! { <img src=src alt=config.service_name.clone() class="h-8 w-auto" /> }.into_any()
        }
        None => {
            let subtitle = config.subtitle(locale).map(str::to_string);
            view! {
                <span class="self-center text-xl font-semibold text-content transition-colors duration-200 group-hover:text-link-hover md:whitespace-nowrap md:text-2xl">
                    {config.service_name.clone()}
                    {subtitle.map(|text| view! { " || " <span class="text-accent-text">{text}</span> })}
                </span>
            }
            .into_any()
        }
    };

    view! {
        <nav aria-label=nav_label class="bg-surface border-b border-border-strong border-t-4 border-t-brand">
            <div class="mx-auto flex max-w-[1400px] flex-wrap items-center justify-between p-4 md:flex-nowrap">
                // 홈은 아직 SPA가 대체하지 않은 서버 화면이다.
                <a href="/" rel="external" class="group flex min-h-11 min-w-11 items-center md:min-w-fit">{brand}</a>
                <div class="flex items-center gap-1 md:order-2">
                    <ThemeToggle />
                    <button
                        type="button"
                        class=format!("{ICON_BUTTON} md:hidden")
                        aria-controls="site-menu"
                        aria-expanded=move || open.get().to_string()
                        aria-label=toggle_label
                        on:click=move |_| open.update(|o| *o = !*o)
                    >
                        {move || if open.get() { view! { <Icon path=X_MARK class="size-5" /> } } else { view! { <Icon path=BARS_3 class="size-5" /> } }}
                    </button>
                </div>
                <ul id="site-menu" class=move || menu_class(open.get(), locale)>
                    <li><a href="/" rel="external" class=NAV_LINK>{home}</a></li>
                    <li><A href="/articles" attr:class=NAV_LINK>{past}</A></li>
                    <li><A href="/others" attr:class=NAV_LINK>{others}</A></li>
                    {move || view! { <AccountPrimaryLinks state=state() /> }}
                    <li class="flex items-center px-4 md:px-0"><SearchForm /></li>
                    {move || view! { <AccountMenu state=state() login_href=login_href() /> }}
                </ul>
            </div>
        </nav>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_unauthorized_is_anonymous() {
        assert_eq!(
            AccountState::from_result(Some(Err(ApiError::Unauthorized))),
            AccountState::Anonymous,
        );
        for error in [
            ApiError::NotFound,
            ApiError::Status(500, None),
            ApiError::Network("offline".into()),
            ApiError::Decode("unexpected payload".into()),
        ] {
            assert_eq!(
                AccountState::from_result(Some(Err(error))),
                AccountState::Hidden
            );
        }
        assert_eq!(AccountState::from_result(None), AccountState::Hidden);
    }

    #[test]
    fn menu_is_a_mobile_panel_only_when_open() {
        let closed = menu_class(false, Locale::Ko);
        let open = menu_class(true, Locale::Ko);
        assert!(closed.split_whitespace().any(|c| c == "hidden"));
        assert!(!open.split_whitespace().any(|c| c == "hidden"));
        // md 이상은 열림 여부와 무관하게 가로 목록이다.
        assert!(closed.contains("md:flex") && open.contains("md:flex"));
        assert!(menu_class(false, Locale::Ja).contains("md:gap-x-4"));
    }
}
