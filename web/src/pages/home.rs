//! 홈 화면(`/`): 대표 기사 → 최신 뉴스 → 더 보기 → 모바일 활동 블록, 데스크톱은 우측 사이드바.
//! `/home`과 `/sidebar`는 서로 독립으로 요청한다. 사이드바 실패는 사이드바 쪽만 비운다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::components::A;

use crate::api::{self, ApiError};
use crate::components::article_card::{ArticleCard, CardSize};
use crate::components::featured_articles::FeaturedArticles;
use crate::components::list_sidebar::{RecentBlogPostsSidebar, TagsSidebar};
use crate::components::recent_comments_sidebar::RecentCommentsSidebar;
use crate::components::ui::LoadingStatus;
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::{HomeFeed, Sidebar};

#[component]
pub fn Home() -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let feed = LocalResource::new({
        let api_base = config.api_base.clone();
        move || {
            let api_base = api_base.clone();
            async move { api::get::<HomeFeed>(&api_base, "/home").await }
        }
    });
    let sidebar_resource = LocalResource::new(move || {
        let api_base = config.api_base.clone();
        async move { api::get::<Sidebar>(&api_base, "/sidebar").await }
    });
    // 피드가 그려진 뒤 사이드바가 도착해도 본문이 다시 그려지지 않도록 별도 신호로 둔다.
    let sidebar = RwSignal::new(None::<Sidebar>);
    Effect::new(move |_| match sidebar_resource.get() {
        Some(Ok(data)) => sidebar.set(Some(data)),
        Some(Err(ApiError::NotFound)) => {
            leptos::logging::error!("API /sidebar: NotFound");
            sidebar.set(None);
        }
        Some(Err(_)) => sidebar.set(None),
        None => {}
    });

    let failed = i18n.t("error.generic");
    let retry = i18n.t("retry");
    view! {
        <Transition fallback=move || view! { <LoadingStatus /> }>
            {move || {
                feed.get().map(|result| match result {
                    Ok(feed) => view! { <HomeBody feed sidebar=Signal::from(sidebar) /> }.into_any(),
                    Err(_) => view! {
                        <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p>
                        <button type="button" class="min-h-11 text-link" on:click=move |_| feed.refetch()>{retry.clone()}</button>
                    }.into_any(),
                })
            }}
        </Transition>
    }
}

/// 데이터를 받아 그리기만 하는 본체. `sidebar`가 `None`이면 블로그·태그를 그리지 않는다.
#[component]
pub fn HomeBody(feed: HomeFeed, sidebar: Signal<Option<Sidebar>>) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let heading = use_context::<Arc<Config>>()
        .and_then(|config| config.home_heading(i18n.locale()).map(str::to_string))
        .unwrap_or_else(|| i18n.t("home.index.heading"));
    let HomeFeed {
        featured,
        articles,
        recent_comments,
    } = feed;
    let has_articles = !articles.is_empty();
    let blog_posts = move || {
        sidebar
            .get()
            .map(|s| s.recent_blog_posts)
            .unwrap_or_default()
    };
    // 모바일 블록은 Rails처럼 블로그·댓글을 1개씩만 보여 준다.
    let mobile_comments = recent_comments.iter().take(1).cloned().collect::<Vec<_>>();
    let tags = move || {
        sidebar
            .get()
            .map(|sidebar| view! { <TagsSidebar tags=sidebar.tags current_tag=None /> })
    };
    view! {
        <div class="flex flex-col gap-6 lg:flex-row">
            <div class="min-w-0 flex-1">
                <h1 class="sr-only">{heading}</h1>
                <FeaturedArticles articles=featured />
                <section>
                    <div class="mb-4 flex items-center">
                        <h2 class="text-2xl font-bold text-content">{i18n.t("home.index.latest_news")}</h2>
                    </div>
                    <div id="articlesList" class="grid grid-cols-1 gap-6 md:grid-cols-2 lg:grid-cols-3">
                        {articles.into_iter().map(|article| view! { <ArticleCard article size=CardSize::Home /> }).collect_view()}
                    </div>
                </section>
                {has_articles.then(|| view! {
                    <div class="mt-8 flex justify-center">
                        <A href="/articles" attr:class="inline-flex min-h-11 items-center gap-1 rounded-md border border-border-strong bg-surface px-5 py-2.5 text-sm font-medium text-content transition-colors duration-200 hover:bg-surface-muted hover:text-link-hover">
                            {i18n.t("home.index.more_articles")}
                            <span class="ml-1">"→"</span>
                        </A>
                    </div>
                })}
                // 1024px 미만은 뉴스를 끊김 없이 먼저 읽고 블로그·댓글을 이어서 본다(Stitch 시안 2026-12-14).
                <div class="mt-8 space-y-6 lg:hidden">
                    {move || view! { <RecentBlogPostsSidebar posts=blog_posts().into_iter().take(1).collect() /> }}
                    <RecentCommentsSidebar comments=mobile_comments />
                </div>
            </div>
            <div class="hidden w-72 shrink-0 space-y-6 lg:block">
                {move || view! { <RecentBlogPostsSidebar posts=blog_posts() /> }}
                <RecentCommentsSidebar comments=recent_comments />
                {tags}
            </div>
        </div>
    }
}
