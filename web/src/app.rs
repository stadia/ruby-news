//! 앱 진입점: config.json → i18n → 라우터.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::components::{Route, Router, Routes};
use leptos_router::hooks::use_url;
use leptos_router::path;
use wasm_bindgen::JsCast;
use wasm_bindgen::closure::Closure;

use crate::components::flash_messages::FlashMessages;
use crate::components::site_footer::SiteFooter;
use crate::components::site_header::SiteHeader;
use crate::components::ui::LoadingStatus;
use crate::config::Config;
use crate::i18n::{I18n, Locale};
use crate::meta::MetaSync;
use crate::pages::account_edit::AccountEditPage;
use crate::pages::account_password::AccountPasswordPage;
use crate::pages::article_new::ArticleNew;
use crate::pages::article_show::ArticleShow;
use crate::pages::articles_index::ArticlesIndex;
use crate::pages::articles_others::ArticlesOthers;
use crate::pages::articles_tag::ArticlesTag;
use crate::pages::blog_editor::BlogEditorPage;
use crate::pages::blog_manage::BlogManagePage;
use crate::pages::confirmation_new::ConfirmationNewPage;
use crate::pages::feed::{FeedPage, FeedState};
use crate::pages::home::Home;
use crate::pages::login::LoginPage;
use crate::pages::not_found::NotFound;
use crate::pages::oauth_result::OauthResultPage;
use crate::pages::oauth_signup::OauthSignupPage;
use crate::pages::password_edit::PasswordEditPage;
use crate::pages::password_new::PasswordNewPage;
use crate::pages::post_show::{BlogPostShow, PostShow};
use crate::pages::profile_show::ProfileShow;
use crate::pages::signup::SignupPage;
use crate::pages::static_docs::{AboutPage, PrivacyPolicyPage, TermsPage};
use crate::types::ProfileTab;

pub fn start() {
    leptos::mount::mount_to_body(App);
}

/// 서비스 브랜드 토큰 override(`config.tokens_css`)를 기본 토큰 뒤에 붙인다.
fn install_tokens_css(href: &str) {
    let Some(document) = web_sys::window().and_then(|w| w.document()) else {
        return;
    };
    let (Ok(link), Some(head)) = (document.create_element("link"), document.head()) else {
        return;
    };
    let _ = link.set_attribute("rel", "stylesheet");
    let _ = link.set_attribute("href", href);
    let _ = head.append_child(&link);
}

fn current_pathname() -> String {
    web_sys::window()
        .and_then(|w| w.location().pathname().ok())
        .unwrap_or_default()
}

#[component]
pub fn App() -> impl IntoView {
    let i18n = Arc::new(I18n::new(Locale::from_document()));
    let failed = i18n.t("error.generic");
    let retry = i18n.t("retry");
    provide_context(i18n);
    // 셸에 실린 설정이 있으면 config.json을 기다리지 않고 바로 그린다(#1279).
    match Config::inline() {
        Some(Ok(config)) => return view! { <Shell config=Arc::new(config) /> }.into_any(),
        Some(Err(error)) => {
            leptos::logging::warn!("spa-config meta를 읽지 못해 config.json을 받는다: {error}")
        }
        None => {}
    }
    let config = LocalResource::new(Config::load);
    view! {
        <Suspense fallback=move || view! { <div class="p-4"><LoadingStatus /></div> }>
            {move || {
                config
                    .get()
                    .map(|result| match result {
                        Ok(config) => view! { <Shell config=Arc::new(config) /> }.into_any(),
                        Err(_) => view! {
                            <p role="alert" class="p-4 text-sm text-danger-text">{failed.clone()}</p>
                            <button type="button" class="mx-4 min-h-11 text-link" on:click=move |_| config.refetch()>{retry.clone()}</button>
                        }.into_any(),
                    })
            }}
        </Suspense>
    }
    .into_any()
}

#[component]
fn Shell(config: Arc<Config>) -> impl IntoView {
    if let Some(href) = &config.tokens_css {
        install_tokens_css(href);
    }
    provide_context(config);
    // 라우터가 듣기 전에 등록해야 이동보다 먼저 기록된다.
    provide_context(track_history_navigation());
    let i18n = expect_context::<Arc<I18n>>();
    view! {
        <Router>
            <a
                href="#main"
                rel="external"
                class="sr-only focus:not-sr-only focus:absolute focus:left-4 focus:top-4 focus:z-50 focus:rounded-md focus:bg-surface focus:px-4 focus:py-2 focus:text-content"
            >
                {i18n.t("skip_to_content")}
            </a>
            <SiteHeader />
            <MetaSync />
            <FocusOnNavigation />
            // 1400px(max-w-350). 768px 이상은 좌우 1.5rem·상하 2.25rem(Stitch 시안, #1327·2026-12-14).
            // 건너뛰기 링크(#main)로 이동해도 고정 헤더(약 81px)가 본문 상단을 가리지 않게 한다.
            <main id="main" tabindex="-1" on:click:capture=mark_server_link class="mx-auto w-full max-w-350 grow scroll-mt-24 px-4 py-8 md:px-6 md:py-9 focus:outline-none">
                <FlashMessages />
                <AppRoutes />
            </main>
            <SiteFooter />
        </Router>
    }
}

/// SPA 경로표. leptos_router는 선언 순서대로 맞춰 보므로 프로필(`/:handle/:tab?`)은 맨 끝에 둔다.
#[component]
pub fn AppRoutes() -> impl IntoView {
    provide_context(InitialPath(current_pathname()));
    // 앱 수명 동안 하나: 화면을 떠났다 돌아와도 불러온 피드를 되살린다.
    provide_context(FeedState::new());
    let features = expect_context::<Arc<Config>>().features;
    let fallback = || view! { <ServerFallback /> };
    view! {
        <Routes fallback>
            <Route path=path!("/") view=Home />
            <Route path=path!("/articles") view=ArticlesIndex />
            <Route path=path!("/others") view=ArticlesOthers />
            <Route path=path!("/tag/:keyword") view=ArticlesTag />
            <Route path=path!("/articles/new") view=ArticleNew />
            <Route path=path!("/articles/:slug") view=ArticleShow />
            <Route path=path!("/feed") view=move || gated(features.federation, FeedPage) />
            <Route path=path!("/posts/:slug") view=move || gated(features.federation, PostShow) />
            <Route path=path!("/about") view=AboutPage />
            <Route path=path!("/privacy-policy") view=PrivacyPolicyPage />
            <Route path=path!("/terms") view=TermsPage />
            <Route path=path!("/login") view=LoginPage />
            <Route path=path!("/passwords/new") view=PasswordNewPage />
            <Route path=path!("/passwords/edit") view=PasswordEditPage />
            <Route path=path!("/confirmation/new") view=ConfirmationNewPage />
            <Route path=path!("/account/signup") view=SignupPage />
            // 세션 payload 검사는 셸이 하므로 `is_spa_path`에 두지 않는다(항상 전체 로드).
            <Route path=path!("/account/oauth-signup") view=OauthSignupPage />
            <Route path=path!("/account/blog") view=move || gated(features.blog, BlogManagePage) />
            <Route path=path!("/account/edit") view=AccountEditPage />
            <Route path=path!("/account/password") view=AccountPasswordPage />
            <Route path=path!("/blog_posts/new") view=move || gated(features.blog, BlogEditorPage) />
            <Route path=path!("/blog_posts/:id/edit") view=move || gated(features.blog, BlogEditorPage) />
            // `/:handle/:tab?`(프로필)보다 먼저 맞아야 한다. 결과 화면도 항상 전체 로드한다(`is_spa_path`에 두지 않는다).
            <Route path=path!("/slack/result") view=|| view! { <OauthResultPage provider="slack" /> } />
            <Route path=path!("/discord/result") view=|| view! { <OauthResultPage provider="discord" /> } />
            <Route path=path!("/:handle/blog/:slug") view=move || gated(features.blog, BlogPostShow) />
            // 한 Route로 두어야 `/@u` ↔ `/@u/comments` 이동에서 화면(카드)이 다시 만들어지지 않는다.
            <Route path=path!("/:handle/:tab?") view=ProfileShow />
        </Routes>
    }
}

/// 꺼진 기능(`config.features`)의 화면은 NotFound다. 경로표는 그대로 두어 프로필(`/:handle/:tab?`)이나 `ServerFallback`으로 새지 않게 한다.
fn gated<V: IntoView + 'static>(enabled: bool, page: impl FnOnce() -> V) -> AnyView {
    if enabled {
        page().into_any()
    } else {
        view! { <NotFound /> }.into_any()
    }
}

fn is_spa_path(path: &str) -> bool {
    let path = path.trim_end_matches('/');
    match path.split('/').collect::<Vec<_>>().as_slice() {
        [""] => true,
        [
            "",
            "articles" | "others" | "feed" | "about" | "privacy-policy" | "terms",
        ] => true,
        // account/edit은 제외한다: multipart 저장에 필요한 csrf-token meta가 계정 셸 head에만 있어 전체 로드가 필요하다.
        ["", "account", "blog" | "password"] | ["", "blog_posts", "new"] => true,
        ["", "blog_posts", id, "edit"] => !id.is_empty(),
        ["", "tag", keyword] => !keyword.is_empty(),
        // 점이 든 경로(.md·.json 등)는 서버 응답이다.
        ["", "articles" | "posts", slug] => !slug.is_empty() && !slug.contains('.'),
        ["", handle, "blog", slug] => is_handle(handle) && !slug.is_empty(),
        // 점은 username에 올 수 있다. 본인 전용 탭도 SPA 화면이다(남이면 셸·API가 프로필로 돌려보낸다).
        ["", handle] => is_handle(handle),
        ["", handle, tab] => is_handle(handle) && ProfileTab::from_segment(tab).is_some(),
        _ => false,
    }
}

fn is_handle(segment: &str) -> bool {
    segment.len() > 1 && segment.starts_with('@')
}

fn mark_server_link(event: web_sys::MouseEvent) {
    let Some(anchor) = event
        .target()
        .and_then(|target| target.dyn_into::<web_sys::Element>().ok())
        .and_then(|element| element.closest("a[href]").ok().flatten())
        .and_then(|element| element.dyn_into::<web_sys::HtmlAnchorElement>().ok())
    else {
        return;
    };
    if !is_spa_path(&anchor.pathname()) {
        // Leptos는 rel=external 링크의 기본 동작을 가로채지 않는다.
        let _ = anchor.rel_list().add_1("external");
    }
}

/// 마지막 주소 이동이 history 이동(뒤로·앞으로, popstate)이면 참. 클릭이 일어나면 거짓으로 돌린다.
/// leptos_router의 `is_back`은 다음 이동이 끝날 때에야 풀려, 링크로 연 새 화면이 마운트될 때 아직 참일 수 있어 쓰지 않는다.
#[derive(Clone, Copy)]
pub struct HistoryNavigation(pub RwSignal<bool>);

fn track_history_navigation() -> HistoryNavigation {
    let flag = RwSignal::new(false);
    if let Some(window) = web_sys::window() {
        // 캡처 단계라 라우터의 click·popstate 처리보다 먼저 돈다. 앱 수명 동안 두므로 forget한다.
        for (event, value) in [("popstate", true), ("click", false)] {
            let listener = Closure::<dyn Fn()>::new(move || flag.set(value));
            let _ = window.add_event_listener_with_callback_and_bool(
                event,
                listener.as_ref().unchecked_ref(),
                true,
            );
            listener.forget();
        }
    }
    HistoryNavigation(flag)
}

/// 셸이 처음 받은 경로. 이 경로가 SPA에 없으면 서버도 이미 SPA 셸을 준 것이라 다시 요청하지 않는다.
#[derive(Clone)]
struct InitialPath(String);

/// 서버 화면·로그인으로의 전체 이동을 바꿔 끼운다. 테스트 전용(실제 이동은 테스트 페이지를 떠난다).
/// 없으면 `location.replace`를 쓴다.
#[derive(Clone, Copy)]
pub struct ServerNavigate(pub RwSignal<Option<String>>);

/// SPA 경로표에 없는 주소(또는 프로필 경로 모양이지만 SPA 화면이 아닌 주소)를 서버 화면으로 넘긴다.
#[component]
pub fn ServerFallback() -> impl IntoView {
    let initial_path = use_context::<InitialPath>()
        .map(|path| path.0)
        .unwrap_or_else(current_pathname);
    let location = use_url();
    let destination = location.read_untracked();
    // 주소 표시줄은 아직 이전 경로일 수 있으므로 라우터의 목표 URL을 쓴다.
    // 첫 로드부터 미일치면 다시 요청하지 않는다.
    if destination.path() != initial_path
        && let Some(window) = web_sys::window()
    {
        let search = destination.search();
        let query = if search.is_empty() { "" } else { "?" };
        let target = format!(
            "{}{}{query}{search}{}",
            destination.origin(),
            destination.path(),
            destination.hash()
        );
        // 서버 화면이 뜰 때까지 NotFound 대신 로딩 상태를 보여 준다(취소·지연 시 빈 화면 방지).
        // 이동이 거부되면(SecurityError 등) 원인을 남기고 NotFound로 둔다.
        let replaced = match use_context::<ServerNavigate>() {
            Some(ServerNavigate(target_signal)) => {
                target_signal.set(Some(target.clone()));
                Ok(())
            }
            None => window.location().replace(&target),
        };
        match replaced {
            Ok(()) => {
                let loading = expect_context::<Arc<I18n>>().t("loading");
                return view! { <p role="status" class="text-sm text-content-muted">{loading}</p> }
                    .into_any();
            }
            Err(error) => {
                leptos::logging::warn!("서버 화면으로 이동하지 못했습니다({target}): {error:?}");
            }
        }
    }
    view! { <NotFound /> }.into_any()
}

#[component]
fn FocusOnNavigation() -> impl IntoView {
    let location = use_url();
    Effect::new(move |previous: Option<(String, String)>| {
        let url = location.read();
        let current = (url.path().to_owned(), url.search().to_owned());
        if previous.is_some_and(|previous| previous != current)
            && let Some(main) = document().get_element_by_id("main")
            && let Ok(main) = main.dyn_into::<web_sys::HtmlElement>()
        {
            let _ = main.focus();
        }
        current
    });
}

#[cfg(test)]
mod tests {
    use super::is_spa_path;

    #[test]
    fn keeps_server_paths_out_of_client_navigation() {
        for path in [
            "/",
            "/articles",
            "/others",
            "/feed",
            "/about",
            "/about/",
            "/privacy-policy",
            "/terms",
            "/account/blog",
            "/account/password",
            "/blog_posts/new",
            "/blog_posts/x/edit",
            "/tag/ruby",
            "/articles/ruby-3",
            "/articles/new",
            "/posts/x",
            "/@ruby/blog/hello",
            "/@ruby",
            "/@ruby.kr",
            "/@ruby/posts",
            "/@ruby/comments",
            "/@ruby/blog",
            "/@ruby/boosts",
            "/@ruby/likes",
            "/@ruby/followers",
            "/@ruby/following",
        ] {
            assert!(is_spa_path(path), "{path}");
        }
        for path in [
            "/about/x",
            "/about.json",
            "/posts",
            "/@",
            "/ruby",
            "/@ruby/unknown",
            "/ruby/blog/hello",
            "/@/blog/hello",
            "/articles/new.md",
            "/articles/ruby.md",
            "/posts/x.json",
            "/account",
            // 계정 편집은 multipart 저장에 셸 head의 csrf-token meta가 필요해 전체 로드로 연다.
            "/account/edit",
            "/blog_posts",
            "/blog_posts/x",
            "/blog_posts//edit",
        ] {
            assert!(!is_spa_path(path), "{path}");
        }
    }
}
