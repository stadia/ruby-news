//! 목록 화면 사이드바. 예전 Rails 사이드바 컴포넌트(태그·최근 블로그 글, 지금은 삭제됨)의 마크업을 옮겼다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::encode_component;
use crate::components::icon::{CLOCK, Icon, PENCIL_SQUARE, TAG};
use crate::components::ui::UserAvatar;
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::SidebarBlogPost;

/// `RubyUI::Card`에 사이드바 호출부 class를 합친 결과(tailwind_merge 후).
pub(crate) const CARD: &str = "rounded-lg border border-border-strong bg-surface text-content shadow transition-colors hover:border-border-muted";
/// DESIGN.md "Visible focus styles".
pub(crate) const FOCUS_RING: &str = "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";
pub(crate) const HEADING: &str = "mb-4 flex items-center gap-2 text-lg font-semibold text-content";

#[component]
pub fn TagsSidebar(tags: Vec<String>, current_tag: Option<String>) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let body = if tags.is_empty() {
        view! { <p class="text-sm text-content-muted">{i18n.t("tags_sidebar.empty")}</p> }
            .into_any()
    } else {
        let links = tags
            .into_iter()
            .map(|tag| {
                let active = current_tag.as_deref() == Some(tag.as_str());
                let state = if active {
                    // 색 외의 단서로 굵기를 더한다(DESIGN.md: Don't rely on color alone).
                    "border-brand font-semibold text-content"
                } else {
                    "border-border-strong text-content-secondary hover:border-brand/60 hover:bg-surface-muted hover:text-content"
                };
                view! {
                    <a
                        href=format!("/tag/{}", encode_component(&tag))
                        aria-current=active.then_some("page")
                        class=format!("inline-flex min-h-11 min-w-11 items-center justify-center rounded-full border px-3 py-1.5 text-sm transition-colors {FOCUS_RING} {state}")
                    >
                        {format!("#{tag}")}
                    </a>
                }
            })
            .collect_view();
        view! { <div class="flex flex-wrap gap-2">{links}</div> }.into_any()
    };
    view! {
        <aside>
            <h2 class=HEADING>
                <Icon path=TAG class="size-5 text-accent-text" />
                {i18n.t("tags_sidebar.heading")}
            </h2>
            <div class=format!("{CARD} p-4")>{body}</div>
        </aside>
    }
}

#[component]
pub fn RecentBlogPostsSidebar(posts: Vec<SidebarBlogPost>) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    // 블로그가 꺼진 서비스는 서버가 글을 내려도 그리지 않는다(상세 링크가 NotFound다).
    if posts.is_empty() || !expect_context::<Arc<Config>>().features.blog {
        return ().into_any();
    }
    let cards = posts
        .into_iter()
        .map(|post| {
            let published = post.published_at.clone().map(|at| {
                let label = i18n.format_time_short(&at);
                view! {
                    <div class="flex items-center gap-1 text-xs text-content-muted">
                        <Icon path=CLOCK class="size-3" />
                        <time datetime=at>{label}</time>
                    </div>
                }
            });
            view! {
                <div class=format!("{CARD} p-3")>
                    <a href=post.author.url class=format!("group -mt-2 flex min-h-11 w-fit max-w-full items-center gap-2 {FOCUS_RING}")>
                        <div aria-hidden="true">
                            <UserAvatar name=post.author.name.clone() src=post.author.avatar_url size="size-7" text="text-base" />
                        </div>
                        <span class="truncate text-sm font-medium text-content-secondary transition-colors group-hover:text-link-hover">
                            {post.author.name}
                        </span>
                    </a>
                    <a href=post.url class=format!("flex min-h-11 items-center text-sm font-medium text-content transition-colors hover:text-link-hover {FOCUS_RING}")>
                        <span class="line-clamp-2">{post.title}</span>
                    </a>
                    {published}
                </div>
            }
        })
        .collect_view();
    view! {
        <aside>
            <h2 class=HEADING>
                <Icon path=PENCIL_SQUARE class="size-5 text-accent-text" />
                {i18n.t("recent_blog_posts_sidebar.heading")}
            </h2>
            <div class="space-y-3">{cards}</div>
        </aside>
    }
    .into_any()
}
