//! 상단 내비게이션(Rails `Components::Layout::NavBar`와 같은 구성, DESIGN.md §4 Navigation):
//! 브랜드(서비스 이름 || 부제) → 모바일 메뉴 토글 → 메뉴(링크·검색). 테마 전환은 Rails처럼 푸터에 있다.
//! 로그인 상태 항목(피드·글 등록·사용자 메뉴·로그인 링크)은 `GET /account`의 `links`로 그린다.
//! 경로는 백엔드 고유라 하드코딩하지 않는다. 헤더에서는 피드·글 등록만 클라이언트 라우팅으로 열고, 나머지는 `rel="external"`이다.
//! main 안 링크는 `app.rs`의 `is_spa_path`로 갈린다(계정 편집처럼 셸 head의 meta가 필요한 화면은 전체 로드).
//! 헤더는 main 밖이라 셸의 `mark_server_link`가 닿지 않는다. 피드·글 등록을 다시 서버 화면으로 돌리면
//! 이 링크에 `rel="external"`을 되살려야 한다(글 등록은 없으면 `/articles/:slug` 라우트가 "new"를 slug로 잡는다).

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::components::{A, Form};
use leptos_router::hooks::{use_location, use_query_map};
use wasm_bindgen::JsCast;

use crate::api::{self, ApiError};
use crate::app::ServerNavigate;
use crate::components::icon::{ARROW_RIGHT_ON_RECTANGLE, BARS_3, COG_6_TOOTH, Icon, USER, X_MARK};
use crate::components::ui::UserAvatar;
use crate::config::Config;
use crate::i18n::{I18n, Locale};
use crate::types::Account;

// Rails `nav_link_to`(RubyUI::Link ghost lg)와 같은 크기·여백.
const NAV_LINK: &str = "block min-h-11 whitespace-nowrap rounded-sm px-4 py-2 text-base font-medium text-content-secondary transition-colors duration-150 hover:text-content aria-[current=page]:text-accent-text focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand";
const ICON_BUTTON: &str = "inline-flex size-11 items-center justify-center rounded-lg text-content hover:bg-surface-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface";

// 사용자 메뉴 트리거(아바타). 로딩 자리도 같은 클래스로 같은 폭을 잡는다.
const AVATAR_TRIGGER: &str = "-mx-1.5 -mt-1.5 -mb-px flex min-h-11 min-w-11 w-fit cursor-pointer list-none items-center justify-center rounded-full focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface [&::-webkit-details-marker]:hidden";
const USER_MENU_ITEM: &str = "relative flex items-center px-4 lg:px-0";

/// 메뉴 목록 클래스. 모바일·태블릿(1024px 미만)은 열렸을 때만 보이는 패널, `lg` 이상은 항상 가로 목록이다.
pub fn menu_class(open: bool, locale: Locale) -> String {
    // 일본어는 메뉴 텍스트 폭이 넓어 데스크톱 간격을 좁힌다(Rails NavBar와 같음).
    // 1024~1279px는 로그인 메뉴와 브랜드가 한 줄에 들어가도록 더 좁힌다.
    // 헤더가 고정되어 있어, 열린 모바일 패널은 헤더 윗줄(약 6.5rem)을 뺀 높이 안에서 스크롤한다.
    let spacing = match locale {
        Locale::Ja => "lg:gap-x-2 xl:gap-x-4",
        Locale::Ko => "lg:gap-x-2 xl:gap-x-6",
    };
    let visibility = if open { "flex" } else { "hidden" };
    format!(
        "{visibility} mt-4 max-h-[calc(100dvh-6.5rem)] w-full flex-col gap-y-3 overflow-y-auto rounded-lg border border-border-strong bg-surface-muted p-4 font-medium lg:mt-0 lg:flex lg:max-h-none lg:w-auto lg:flex-row lg:items-center lg:gap-y-0 lg:overflow-visible lg:border-0 lg:bg-surface lg:p-0 {spacing}"
    )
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
        // 검색 화면도 SPA라 전체 페이지를 다시 읽지 않고 클라이언트 라우팅으로 `/articles?search=…`에 간다.
        <Form method="get" action="/articles" attr:role="search" attr:aria-label=form_label attr:class="flex items-center gap-2">
            <input
                type="search"
                name="search"
                prop:value=current
                placeholder=placeholder
                aria-label=label
                class="min-h-11 w-40 rounded-md border border-input bg-app pointer-fine:min-h-0 px-3 py-2 text-sm text-content placeholder:text-content-muted focus:border-transparent focus:outline-none focus:ring-2 focus:ring-brand xl:w-48"
            />
            <button
                type="submit"
                class="min-h-11 shrink-0 whitespace-nowrap rounded-md border border-brand-solid shadow bg-brand-solid px-4 py-2 text-base font-medium text-brand-foreground transition-colors duration-150 hover:bg-brand-solid-hover focus:outline-none focus:ring-2 focus:ring-brand focus:ring-offset-2 focus:ring-offset-surface"
            >
                {submit}
            </button>
        </Form>
    }
}

/// `/account` 조회 결과. 401 외 오류에서는 계정 항목을 그리지 않는다(`Hidden`).
/// 로딩 중에는 셸의 로그인 여부 힌트(`spa-session` meta)에 맞춰 로그인 링크(`Loading`)나
/// 피드·글 등록·아바타(`LoadingUser`) 자리를 보이지 않게 잡아, 정상 응답 뒤에 헤더가 움직이지 않게 한다
/// (401 외 오류나 낡은 셸 복원에서는 잡아 둔 자리가 접히거나 바뀔 수 있다).
// 페이지당 한 번 만드는 값이라 `Account`를 Box로 감싸 호출부·테스트를 바꿀 이득이 없다.
#[allow(clippy::large_enum_variant)]
#[derive(Clone, Debug, PartialEq)]
pub enum AccountState {
    Loading,
    LoadingUser,
    Hidden,
    Anonymous,
    User(Account),
}

impl AccountState {
    pub fn from_result(result: Option<Result<Account, ApiError>>) -> Self {
        match result {
            Some(Ok(account)) => Self::User(account),
            Some(Err(ApiError::Unauthorized)) => Self::Anonymous,
            None => Self::Loading,
            Some(Err(_)) => Self::Hidden,
        }
    }
}

/// 검색 폼 앞의 로그인 전용 링크(피드·글 등록).
#[component]
pub fn AccountPrimaryLinks(state: AccountState) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let feed = expect_context::<Arc<Config>>().features.federation;
    match state {
        AccountState::LoadingUser => view! {
            {feed.then(|| view! { <li aria-hidden="true" class="invisible"><span class=NAV_LINK>{i18n.t("nav.feed")}</span></li> })}
            <li aria-hidden="true" class="invisible"><span class=NAV_LINK>{i18n.t("nav.new_article")}</span></li>
        }
        .into_any(),
        AccountState::User(account) => view! {
            {feed.then(|| view! { <li><a href=account.links.feed class=NAV_LINK>{i18n.t("nav.feed")}</a></li> })}
            <li><a href=account.links.new_article class=NAV_LINK>{i18n.t("nav.new_article")}</a></li>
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
        AccountState::LoadingUser => view! {
            <li aria-hidden="true" class=format!("{USER_MENU_ITEM} invisible")>
                <div><span class=AVATAR_TRIGGER><span class="size-8 shrink-0"></span></span></div>
            </li>
        }
        .into_any(),
        AccountState::Loading => view! {
            <li aria-hidden="true" class="invisible"><span class=NAV_LINK>{i18n.t("nav.login")}</span></li>
        }
        .into_any(),
        AccountState::Anonymous => {
            view! { <li><a href=login_href rel="external" class=NAV_LINK>{i18n.t("nav.login")}</a></li> }
                .into_any()
        }
        AccountState::User(account) => {
            // username을 우선하되 SPA에서는 빈 문자열도 name으로 대체한다.
            let label = Some(account.user.username.clone())
                .filter(|u| !u.is_empty())
                .or(account.user.name.clone())
                .unwrap_or_default();
            // 터치 기기(태블릿 포함)는 44px. 마우스(pointer: fine)는 RubyUI DropdownMenuItem과 같은 32px(세로로 붙은 항목이라 음수 margin을 쓰면 누르는 영역이 겹친다).
            let item = "flex min-h-11 min-w-11 items-center rounded-sm px-2 py-1.5 pointer-fine:min-h-0 text-sm text-content transition-colors hover:bg-surface-hover focus-visible:bg-surface-hover focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface";
            let api_base = expect_context::<Arc<Config>>().api_base.clone();
            // 이벤트 핸들러에서는 문맥을 못 찾으므로 만들 때 받아 둔다.
            let server = use_context::<ServerNavigate>();
            let logging_out = RwSignal::new(false);
            // Rails DropdownMenu처럼 바깥 클릭이나 Esc로 닫는다.
            let details = NodeRef::<leptos::html::Details>::new();
            let outside = window_event_listener(leptos::ev::click, move |event| {
                let Some(el) = details.get_untracked() else { return };
                let target = event.target().and_then(|t| t.dyn_into::<web_sys::Node>().ok());
                if el.open() && !el.contains(target.as_ref()) {
                    el.set_open(false);
                }
            });
            let escape = window_event_listener(leptos::ev::keydown, move |event| {
                let Some(el) = details.get_untracked() else { return };
                if event.key() == "Escape" && el.open() {
                    let focused = el.owner_document().and_then(|doc| doc.active_element());
                    let restore_focus = focused.as_ref().is_some_and(|node| el.contains(Some(node)));
                    el.set_open(false);
                    if restore_focus && let Some(summary) = el.query_selector("summary").ok().flatten() {
                        let _ = summary.unchecked_into::<web_sys::HtmlElement>().focus();
                    }
                }
            });
            on_cleanup(move || {
                outside.remove();
                escape.remove();
            });
            let logout_failed = RwSignal::new(false);
            let logout_error_text = i18n.t("nav.logout_failed");
            view! {
                <li class=USER_MENU_ITEM>
                    <details node_ref=details class="group">
                        // Rails `Components::UserAvatar`와 같은 원형 아바타. 이름은 이미지 alt나 숨긴 글자로 읽힌다.
                        // 누르는 영역은 44px, 음수 margin으로 Rails 트리거(32px, li 37px의 맨 위)와 같은 자리를 차지한다.
                        <summary class=AVATAR_TRIGGER>
                            <UserAvatar name=label.clone() src=account.user.avatar_url.clone() />
                        </summary>
                        // RubyUI DropdownMenuContent(popover → surface-elevated)와 같은 모양.
                        <div class="mt-1 lg:mt-0.75 flex w-56 flex-col rounded-md border border-border-strong bg-surface-elevated p-1 text-content shadow-md lg:absolute lg:right-0 lg:z-50">
                            <p class="px-2 py-1.5 text-sm font-semibold">{label}</p>
                            <div role="separator" class="-mx-1 my-1 h-px bg-surface-muted"></div>
                            <a href=account.links.profile rel="external" class=item>
                                <Icon path=USER class="mr-2 size-4 shrink-0 text-content-secondary" />{i18n.t("nav.profile")}
                            </a>
                            <a href=account.links.settings rel="external" class=item>
                                <Icon path=COG_6_TOOTH class="mr-2 size-4 shrink-0 text-content-secondary" />{i18n.t("nav.settings")}
                            </a>
                            <div role="separator" class="-mx-1 my-1 h-px bg-surface-muted"></div>
                            // 로그아웃은 DELETE만 받아 링크가 아니라 버튼이다. 성공·401(이미 만료)일 때만 홈으로 이동하고,
                            // 그 밖의 실패는 세션이 남아 있을 수 있어 메뉴 안에 오류를 알리고 버튼을 되살린다.
                            <button
                                type="button"
                                class=format!("{item} w-full text-left disabled:opacity-50")
                                disabled=move || logging_out.get()
                                on:click=move |_| {
                                    logging_out.set(true);
                                    logout_failed.set(false);
                                    let api_base = api_base.clone();
                                    leptos::task::spawn_local(async move {
                                        match api::logout(&api_base).await {
                                            Ok(()) | Err(ApiError::Unauthorized) => {
                                                api::assign_location("/", server);
                                            }
                                            Err(_) => {
                                                let _ = logout_failed.try_set(true);
                                                let _ = logging_out.try_set(false);
                                            }
                                        }
                                    });
                                }
                            >
                                <Icon path=ARROW_RIGHT_ON_RECTANGLE class="mr-2 size-4 shrink-0 text-content-secondary" />{i18n.t("nav.logout")}
                            </button>
                            <p role="alert" class="px-2 py-1 text-xs text-danger-text empty:hidden">
                                {move || logout_failed.get().then(|| logout_error_text.clone())}
                            </p>
                        </div>
                    </details>
                </li>
            }
            .into_any()
        }
    }
}

/// 로그인·가입·비밀번호 재설정·확인 메일 재전송 화면과 설정 `login_url`의 경로인지 여부. 이 화면들의 헤더 로그인 링크에는 `return_to`를 붙이지 않는다.
/// 기존 `return_to` 목적지 덮어쓰기와 비밀번호 재설정 토큰이 `return_to` 값에 실리는 문제를 막는다.
fn is_auth_path(pathname: &str, login_url: &str) -> bool {
    let normalized = pathname.trim_end_matches('/');
    let login_path = login_url
        .split(['?', '#'])
        .next()
        .unwrap_or(login_url)
        .trim_end_matches('/');
    (!login_path.is_empty() && normalized == login_path)
        || matches!(
            normalized,
            "/login"
                | "/account/signup"
                | "/account/oauth-signup"
                | "/passwords/new"
                | "/passwords/edit"
                | "/confirmation/new"
        )
}

/// 헤더 "로그인" 링크의 `href`. 일반 화면에서는 현재 경로·쿼리를 `return_to`로 싣고,
/// 인증 화면에서는 `return_to`를 새로 붙이지 않고 `login_url`을 그대로 돌려준다(설정값에는 `return_to`를 넣지 않는다).
#[must_use]
fn header_login_href(login_url: &str, pathname: &str, search: &str) -> String {
    if is_auth_path(pathname, login_url) {
        login_url.to_string()
    } else {
        let return_to = api::router_return_to(pathname, search);
        api::login_redirect_url(login_url, &return_to)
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
    // 로그인한 요청의 셸이면(spa-session) 로딩 자리를 로그인 사용자 기준으로 잡는다.
    let signed_in_hint = api::meta_content("spa-session").as_deref() == Some("user");
    let state = move || match AccountState::from_result(account.get()) {
        AccountState::Loading if signed_in_hint => AccountState::LoadingUser,
        state => state,
    };
    let login_href =
        move || header_login_href(&login_url, &location.pathname.get(), &location.search.get());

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
        <nav aria-label=nav_label class="sticky top-0 z-40 bg-surface border-b border-border-strong border-t-4 border-t-brand">
            <div class="mx-auto flex max-w-350 flex-wrap items-center justify-between p-4 md:px-6 lg:flex-nowrap">
                <A href="/" attr:class="group flex min-h-11 min-w-11 items-center md:min-w-fit">{brand}</A>
                <button
                    type="button"
                    class=format!("{ICON_BUTTON} lg:hidden")
                    aria-controls="site-menu"
                    aria-expanded=move || open.get().to_string()
                    aria-label=toggle_label
                    on:click=move |_| open.update(|o| *o = !*o)
                >
                    {move || if open.get() { view! { <Icon path=X_MARK class="size-5" /> } } else { view! { <Icon path=BARS_3 class="size-5" /> } }}
                </button>
                <ul id="site-menu" class=move || menu_class(open.get(), locale)>
                    <li><A href="/" attr:class=NAV_LINK>{home}</A></li>
                    <li><A href="/articles" attr:class=NAV_LINK>{past}</A></li>
                    <li><A href="/others" attr:class=NAV_LINK>{others}</A></li>
                    {move || view! { <AccountPrimaryLinks state=state() /> }}
                    <li class="flex items-center px-4 lg:px-0"><SearchForm /></li>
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
        assert_eq!(AccountState::from_result(None), AccountState::Loading);
    }

    #[test]
    fn menu_is_a_mobile_panel_only_when_open() {
        let closed = menu_class(false, Locale::Ko);
        let open = menu_class(true, Locale::Ko);
        assert!(closed.split_whitespace().any(|c| c == "hidden"));
        assert!(!open.split_whitespace().any(|c| c == "hidden"));
        // lg 이상은 열림 여부와 무관하게 가로 목록이다.
        assert!(closed.contains("lg:flex") && open.contains("lg:flex"));
        assert!(menu_class(false, Locale::Ja).contains("xl:gap-x-4"));
        // 고정 헤더 아래에서 열린 패널은 남은 화면 높이 안에서 스크롤되고, lg 이상은 계정 드롭다운을 자르지 않는다.
        assert!(open.contains("overflow-y-auto") && open.contains("max-h-[calc(100dvh-6.5rem)]"));
        assert!(open.contains("lg:max-h-none") && open.contains("lg:overflow-visible"));
    }

    #[test]
    fn header_login_href_omits_return_to_on_auth_pages() {
        for (pathname, search) in [
            ("/login", ""),
            ("/login", "return_to=%2Ffeed"),
            ("/login/", "return_to=%2Ffeed"),
            ("/account/signup", ""),
            ("/account/oauth-signup", ""),
            ("/passwords/new", ""),
            ("/passwords/edit", "reset_password_token=secret"),
            ("/passwords/edit/", "reset_password_token=secret"),
            ("/confirmation/new", ""),
        ] {
            let href = header_login_href("/login", pathname, search);
            assert_eq!(href, "/login", "pathname={pathname:?}, search={search:?}");
            assert!(!href.contains("reset_password_token"));
            assert!(!href.contains("return_to"));
        }

        // 설정의 login_url에 쿼리가 있거나 경로가 달라도 인증 화면에서는 그대로 돌려준다.
        assert_eq!(
            header_login_href("/login?locale=ja", "/login", "return_to=%2Ffeed"),
            "/login?locale=ja"
        );
        assert_eq!(
            header_login_href("/sign_in", "/sign_in", "return_to=%2Ffeed"),
            "/sign_in"
        );
    }

    #[test]
    fn header_login_href_keeps_return_to_on_non_auth_pages() {
        assert_eq!(header_login_href("/login", "/", ""), "/login?return_to=%2F");
        assert_eq!(
            header_login_href("/login", "/articles", "q=ruby"),
            "/login?return_to=%2Farticles%3Fq%3Druby"
        );
        assert_eq!(
            header_login_href("/login", "/account/edit", ""),
            "/login?return_to=%2Faccount%2Fedit"
        );
        assert_eq!(
            header_login_href("/login?locale=ja", "/articles", ""),
            "/login?locale=ja&return_to=%2Farticles"
        );
    }
}
