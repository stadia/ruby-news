//! 홈 최근 댓글 사이드바(DESIGN.md §4 Cards): 제목 → 댓글 카드(작성자, 발췌 2줄, 상대 시각, 기사 링크).

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::components::A;

use crate::components::comment_tree::seconds_since;
use crate::components::icon::{ARROW_TOP_RIGHT_ON_SQUARE, CHAT_BUBBLE_LEFT_RIGHT, CLOCK, Icon};
use crate::components::list_sidebar::{CARD, FOCUS_RING, HEADING};
use crate::components::ui::UserAvatar;
use crate::i18n::I18n;
use crate::types::RecentComment;

#[component]
pub fn RecentCommentsSidebar(comments: Vec<RecentComment>) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    if comments.is_empty() {
        return ().into_any();
    }
    let view_article = i18n.t("recent_comments_sidebar.view_article");
    let cards = comments
        .into_iter()
        .map(|comment| {
            let name = comment.author_name.clone().unwrap_or_default();
            let elapsed = seconds_since(&comment.created_at)
                .map(|seconds| i18n.time_ago(seconds))
                .unwrap_or_else(|| comment.created_at.clone());
            let label = view_article.clone();
            let link = comment.article_url.map(|url| {
                view! {
                    <A href=url attr:class=format!("inline-flex min-h-11 min-w-11 items-center gap-1 text-link transition-colors hover:text-link-hover md:-my-3.5 {FOCUS_RING}")>
                        <Icon path=ARROW_TOP_RIGHT_ON_SQUARE class="size-3" />
                        {label}
                    </A>
                }
            });
            view! {
                <div class=format!("{CARD} p-3")>
                    <div class="mb-2 flex items-center gap-2">
                        <div aria-hidden="true">
                            <UserAvatar name=name.clone() src=comment.author_avatar_url size="size-7" text="text-base" />
                        </div>
                        <span class="truncate text-sm font-medium text-content-secondary">{name}</span>
                        {comment.author_host.map(|host| view! { <span class="shrink-0 text-xs text-content-muted">{host}</span> })}
                    </div>
                    // 서버가 태그를 걷어 낸 텍스트다. HTML이 아니라 텍스트 노드로 그린다.
                    <p class="mb-2 line-clamp-2 text-sm text-content-secondary">{comment.excerpt}</p>
                    <div class="flex items-center justify-between text-xs text-content-muted">
                        <span class="flex items-center gap-1">
                            <Icon path=CLOCK class="size-3" />
                            <time datetime=comment.created_at>{elapsed}</time>
                        </span>
                        {link}
                    </div>
                </div>
            }
        })
        .collect_view();
    view! {
        <aside class="recent-comments-sidebar">
            <h2 class=HEADING>
                <Icon path=CHAT_BUBBLE_LEFT_RIGHT class="size-5 text-accent-text" />
                {i18n.t("recent_comments_sidebar.heading")}
            </h2>
            <div class="space-y-3">{cards}</div>
        </aside>
    }
    .into_any()
}
