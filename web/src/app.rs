//! 앱 진입점: config.json → i18n → 라우터.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::components::{Route, Router, Routes};
use leptos_router::path;

use crate::components::site_header::SiteHeader;
use crate::config::Config;
use crate::i18n::{I18n, Locale};
use crate::meta::MetaSync;
use crate::pages::article_show::ArticleShow;
use crate::pages::articles_index::ArticlesIndex;
use crate::pages::articles_others::ArticlesOthers;
use crate::pages::articles_tag::ArticlesTag;
use crate::pages::not_found::NotFound;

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
    provide_context(Arc::new(I18n::new(Locale::from_document())));
    let config = LocalResource::new(Config::load);
    view! {
        <Suspense fallback=|| ()>
            {move || {
                config
                    .get()
                    .map(|result| match result {
                        Ok(config) => view! { <Shell config=Arc::new(config) /> }.into_any(),
                        Err(message) => view! { <p role="alert" class="p-4 text-sm text-danger-text">{message}</p> }.into_any(),
                    })
            }}
        </Suspense>
    }
}

#[component]
fn Shell(config: Arc<Config>) -> impl IntoView {
    if let Some(href) = &config.tokens_css {
        install_tokens_css(href);
    }
    provide_context(config);
    let i18n = expect_context::<Arc<I18n>>();
    let initial_path = current_pathname();
    // 본문·댓글 HTML 안의 같은 출처 링크(/posts/x, /@user 등)는 SPA가 모르는 서버 화면이다.
    // 클라이언트 이동으로 왔으면 서버에 맡기고, 첫 로드면 재로드 루프를 피해 404를 그린다.
    let fallback = move || {
        if current_pathname() != initial_path
            && let Some(window) = web_sys::window()
        {
            let _ = window.location().reload();
        }
        view! { <NotFound /> }
    };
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
            <main id="main" tabindex="-1" class="mx-auto max-w-5xl px-4 py-6 md:py-8">
                <Routes fallback>
                    <Route path=path!("/articles") view=ArticlesIndex />
                    <Route path=path!("/others") view=ArticlesOthers />
                    <Route path=path!("/tag/:keyword") view=ArticlesTag />
                    <Route path=path!("/articles/:slug") view=ArticleShow />
                </Routes>
            </main>
        </Router>
    }
}
