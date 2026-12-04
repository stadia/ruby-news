//! 기사 댓글. API가 표시 순서대로 평탄화한 목록과 depth를 주므로 들여쓰기만 정한다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::components::icon::{CLOCK, HEART, Icon};
use crate::i18n::I18n;
use crate::types::Comment;

/// ISO8601 시각부터 지금까지 지난 초. 해석하지 못하면 `None`을 돌려줘 원문으로 폴백한다.
fn seconds_since(iso8601: &str) -> Option<i64> {
    let at = js_sys::Date::parse(iso8601);
    if at.is_nan() {
        return None;
    }
    Some(((js_sys::Date::now() - at) / 1000.0) as i64)
}

/// depth 0은 루트, 1 이상은 답글이다(서버가 깊이 상한을 정한다).
pub fn indent_class(depth: u8) -> &'static str {
    if depth == 0 {
        ""
    } else {
        "ml-6 md:ml-10 border-l-2 border-border-strong pl-4"
    }
}

#[component]
pub fn CommentList(comments: Vec<Comment>) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    if comments.is_empty() {
        return view! { <p class="text-sm text-content-muted">{i18n.t("show.no_comments")}</p> }
            .into_any();
    }
    view! {
        <ol class="space-y-3">
            {comments
                .into_iter()
                .map(|comment| view! { <CommentItem comment /> })
                .collect_view()}
        </ol>
    }
    .into_any()
}

#[component]
fn CommentItem(comment: Comment) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let author = match (&comment.author_name, &comment.author_host) {
        (Some(name), Some(host)) => format!("{name} @{host}"),
        (Some(name), None) => name.clone(),
        (None, _) => String::new(),
    };
    view! {
        <li class=indent_class(comment.depth) data-depth=comment.depth>
            <article class="bg-surface rounded-lg p-4">
                <header class="flex items-center justify-between gap-2 text-sm">
                    <span class="font-medium text-content">
                        {(comment.depth > 0).then(|| view! { <span class="sr-only">{i18n.t("show.reply")}" "</span> })}
                        {author}
                    </span>
                    // Rails 댓글처럼 경과 시간(time_ago_in_words)으로 보인다. 해석 실패 시 원문 시각을 그대로 쓴다.
                    <span class="flex items-center text-xs text-content-muted">
                        <Icon path=CLOCK class="mr-1 size-3" />
                        <time datetime=comment.created_at.clone()>
                            {seconds_since(&comment.created_at)
                                .map(|seconds| i18n.time_ago(seconds))
                                .unwrap_or_else(|| comment.created_at.clone())}
                        </time>
                    </span>
                </header>
                // body_html은 서버가 sanitize한 HTML이다(계약).
                <div class="mt-2 text-sm leading-relaxed text-content-secondary wrap-break-word" inner_html=comment.body_html></div>
                <footer class="mt-2 flex items-center gap-4 text-xs text-content-muted">
                    <span class="flex items-center gap-1">
                        <Icon path=HEART />
                        <span class="sr-only">{i18n.t("show.like")}</span>
                        {comment.likes_count}
                    </span>
                    {comment
                        .reply_url
                        .map(|url| {
                            view! {
                                // 답글 작성은 아직 기존 서버 화면이 맡으므로 전체 페이지로 이동한다.
                                <a href=url rel="external" class="inline-flex min-h-11 min-w-11 items-center text-link hover:text-link-hover">
                                    {i18n.t("show.reply")}
                                </a>
                            }
                        })}
                </footer>
            </article>
        </li>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn indents_only_replies() {
        assert_eq!(indent_class(0), "");
        assert!(indent_class(1).contains("ml-6"));
    }
}
