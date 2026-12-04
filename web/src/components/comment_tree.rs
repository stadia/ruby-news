//! 기사 댓글. API의 평탄화 목록을 트리로 복원해 Rails 댓글 카드 모양으로 그린다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::{self, ApiError, Method};
use crate::components::comment_form::{CommentActions, ReplyForm};
use crate::components::icon::{CHAT_BUBBLE_LEFT, CLOCK, Icon, TRASH};
use crate::components::ui::UserAvatar;
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::{Comment, DeletedComment};

/// ISO8601 시각부터 지금까지 지난 초. 해석하지 못하면 `None`을 돌려줘 원문으로 폴백한다.
fn seconds_since(iso8601: &str) -> Option<i64> {
    let at = js_sys::Date::parse(iso8601);
    if at.is_nan() {
        return None;
    }
    Some(((js_sys::Date::now() - at) / 1000.0) as i64)
}

/// 댓글 하나와 그 답글. Rails `CommentThread.tree`처럼 답글을 부모 아래에 둔다.
#[derive(Debug, PartialEq)]
pub(crate) struct Thread {
    pub(crate) comment: Comment,
    pub(crate) replies: Vec<Thread>,
}

/// API의 평탄화된 목록(표시 순서 + depth)을 트리로 되돌린다.
pub(crate) fn nest(comments: Vec<Comment>) -> Vec<Thread> {
    fn level(
        items: &mut std::iter::Peekable<std::vec::IntoIter<Comment>>,
        depth: u8,
    ) -> Vec<Thread> {
        let mut nodes = Vec::new();
        while let Some(comment) = items.next_if(|c| c.depth >= depth) {
            let replies = level(items, comment.depth.saturating_add(1));
            nodes.push(Thread { comment, replies });
        }
        nodes
    }
    level(&mut comments.into_iter().peekable(), 0)
}

#[component]
pub fn CommentList(comments: Vec<Comment>) -> impl IntoView {
    // Rails 목록은 비어 있을 때 빈 상태 문구를 두지 않는다.
    view! {
        <ol class="space-y-4">
            {nest(comments).into_iter().map(|thread| view! { <CommentItem thread /> }).collect_view()}
        </ol>
    }
}

/// Rails `Components::Comments::Comment` 카드 마크업.
/// 차이는 대비(DESIGN.md §9: `text-content-secondary`)·터치 영역(`min-h-11`)·focus ring·연합 호스트 표기다.
/// 삭제·답글은 `CommentActions` 문맥이 있을 때만 그린다.
#[component]
fn CommentItem(thread: Thread) -> AnyView {
    let i18n = expect_context::<Arc<I18n>>();
    let Thread { comment, replies } = thread;
    let name = comment.author_name.clone().unwrap_or_default();
    let host = comment
        .author_host
        .as_deref()
        .map(|h| {
            h.trim()
                .trim_start_matches('(')
                .trim_end_matches(')')
                .trim()
        })
        .filter(|h| !h.is_empty());
    let author = match host {
        Some(host) if !name.is_empty() => format!("{name} @{host}"),
        _ => name.clone(),
    };
    let depth = comment.depth;
    let actions = use_context::<CommentActions>();
    let id = comment.id;
    let delete_failed = RwSignal::new(false);
    let delete = actions
        .clone()
        .filter(|_| comment.deletable)
        .map(|actions| view! { <DeleteButton id actions delete_failed /> });
    let open_reply = actions.as_ref().map(|a| a.open_reply);
    let reply_open = move || open_reply.is_some_and(|sig| sig.get() == Some(id));
    let replyable = actions.is_some() && comment.replyable;
    let toggle_ref = NodeRef::<leptos::html::Button>::new();
    let actions_for_toggle = actions.clone();
    let reply = replyable.then(|| {
        view! {
            <div class="mt-3 flex items-center justify-between text-sm">
                // Rails 버튼(h-9) 높이는 -my-1로 맞추고 터치 영역은 44px로 둔다.
                <button
                    node_ref=toggle_ref
                    type="button"
                    aria-expanded=move || reply_open().to_string()
                    aria-controls=format!("reply_form_{id}")
                    on:click=move |_| {
                        if let Some(actions) = &actions_for_toggle {
                            actions.toggle_reply(id);
                        }
                    }
                    class="-my-1 inline-flex min-h-11 items-center rounded-md px-4 py-2 text-sm font-medium text-content-secondary transition-colors hover:text-link-hover focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface-muted"
                >
                    <Icon path=CHAT_BUBBLE_LEFT class="mr-1 size-4" />
                    {i18n.t("show.reply")}
                </button>
            </div>
        }
    });
    let actions_for_close = actions.clone();
    let reply_form = move || {
        (replyable && reply_open()).then(|| {
            let actions_for_close = actions_for_close.clone();
            let on_close = Callback::new(move |_| {
                if let Some(actions) = &actions_for_close {
                    actions.close_reply();
                }
                if let Some(button) = toggle_ref.get() {
                    let _ = button.focus();
                }
            });
            view! { <ReplyForm parent_id=id on_close /> }
        })
    };
    // 루트는 Rails처럼 비어 있어도 답글 칸을 두고, 그 외 depth도 자식이 있으면 누락하지 않고 그린다.
    let children = (depth == 0 || !replies.is_empty()).then(|| {
        view! {
            <ol class="ml-8 mr-3 mt-2 space-y-2 pb-3">
                {replies.into_iter().map(|thread| view! { <CommentItem thread /> }).collect_view()}
            </ol>
        }
    });
    view! {
        <li class=(depth > 0).then_some("relative") data-depth=depth>
            <article class="overflow-hidden rounded-lg border border-border-muted bg-surface-muted text-content shadow transition-all duration-200 hover:border-border-strong">
                <div class="p-4 lg:p-5">
                    <header class="mb-3 flex items-center justify-between">
                        <div class="flex items-center space-x-3">
                            <div aria-hidden="true">
                                <UserAvatar name src=comment.author_avatar_url />
                            </div>
                            <div>
                                <div class="text-sm font-medium text-content">
                                    {(depth > 0).then(|| view! { <span class="sr-only">{i18n.t("show.reply")}" "</span> })}
                                    {author}
                                </div>
                                // Rails 댓글처럼 경과 시간(time_ago_in_words)으로 보인다. 해석 실패 시 원문 시각을 그대로 쓴다.
                                // bg-surface-muted 위에서는 DESIGN.md §9 대비 기준을 위해 text-content-secondary를 쓴다.
                                <div class="flex items-center text-xs text-content-secondary">
                                    <Icon path=CLOCK class="mr-1 size-3" />
                                    <time datetime=comment.created_at.clone()>
                                        {seconds_since(&comment.created_at)
                                            .map(|seconds| i18n.time_ago(seconds))
                                            .unwrap_or_else(|| comment.created_at.clone())}
                                    </time>
                                </div>
                            </div>
                        </div>
                        {delete}
                    </header>
                    // body_html은 서버가 sanitize한 HTML이다(계약).
                    <div class="prose prose-sm max-w-none leading-relaxed text-content-secondary wrap-break-word dark:prose-invert" inner_html=comment.body_html></div>
                    <p role="alert" class="mt-2 text-sm text-danger-text empty:hidden">
                        {let message = i18n.t("comments.delete_failed"); move || delete_failed.get().then(|| message.clone())}
                    </p>
                    {reply}
                </div>
                {reply_form}
                {children}
            </article>
        </li>
    }
    // 자기 자신을 그리므로(답글) 반환 타입을 지운다.
    .into_any()
}

/// 내 댓글 삭제. Rails처럼 확인 창을 띄운 뒤 지우고 목록을 다시 불러온다.
#[component]
fn DeleteButton(id: u64, actions: CommentActions, delete_failed: RwSignal<bool>) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let config = expect_context::<Arc<Config>>();
    let path = format!(
        "/articles/{}/posts/{id}",
        api::encode_component(&actions.slug)
    );
    let api_base = config.api_base.clone();
    let delete = Action::new_local(move |_: &()| {
        let (api_base, path) = (api_base.clone(), path.clone());
        async move { api::send::<DeletedComment>(Method::Delete, &api_base, &path).await }
    });
    let login_url = config.login_url.clone();
    let reload = actions.reload;
    Effect::new(move |_| match delete.value().get() {
        Some(Ok(_)) => {
            delete_failed.set(false);
            reload.run(());
        }
        Some(Err(ApiError::Unauthorized)) => api::redirect_to_login(&login_url),
        // 404는 이미 삭제된 상태이므로 성공과 마찬가지로 목록을 동기화한다.
        Some(Err(ApiError::NotFound)) => {
            delete_failed.set(false);
            reload.run(());
        }
        Some(Err(_)) => delete_failed.set(true),
        None => {}
    });
    let confirm = i18n.t("comments.delete_confirm");
    view! {
        // Rails 버튼(24px) 높이는 -my-2.5로 맞추고 터치 영역은 44px로 둔다.
        <button
            type="button"
            aria-disabled=move || delete.pending().get().to_string()
            on:click=move |_| {
                if delete.pending().get_untracked() {
                    return;
                }
                if window().confirm_with_message(&confirm).unwrap_or(false) {
                    delete_failed.set(false);
                    delete.dispatch(());
                }
            }
            class="-my-2.5 inline-flex min-h-11 items-center rounded-md px-3 py-1 text-xs font-medium text-danger-text transition-colors duration-200 hover:bg-danger-solid/10 hover:text-danger-text-hover aria-disabled:opacity-60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface-muted"
        >
            <Icon path=TRASH class="mr-1 size-4" />
            {i18n.t("comments.delete")}
        </button>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(depth: u8, id: u64) -> Comment {
        Comment {
            id,
            body_html: String::new(),
            created_at: String::new(),
            likes_count: 0,
            liked: false,
            author_name: None,
            author_host: None,
            author_avatar_url: None,
            depth,
            deletable: false,
            replyable: false,
        }
    }

    fn node(depth: u8, id: u64, replies: Vec<Thread>) -> Thread {
        Thread {
            comment: at(depth, id),
            replies,
        }
    }

    #[test]
    fn nests_flat_comments_under_their_roots() {
        let flat = vec![
            at(0, 10),
            at(1, 2),
            at(1, 30),
            at(0, 4),
            at(0, 50),
            at(1, 6),
        ];
        assert_eq!(
            nest(flat),
            vec![
                node(0, 10, vec![node(1, 2, vec![]), node(1, 30, vec![])]),
                node(0, 4, vec![]),
                node(0, 50, vec![node(1, 6, vec![])]),
            ]
        );
    }

    #[test]
    fn nests_deeper_and_skipped_depths() {
        assert_eq!(
            nest(vec![at(0, 1), at(1, 2), at(2, 3)]),
            vec![node(0, 1, vec![node(1, 2, vec![node(2, 3, vec![])])])]
        );
        assert_eq!(
            nest(vec![at(0, 1), at(2, 2)]),
            vec![node(0, 1, vec![node(2, 2, vec![])])]
        );
    }

    #[test]
    fn keeps_orphan_replies_at_top_level_preserving_depth() {
        // 루트 없이 시작하는 답글은 버리지 않고 최상위에 그대로 둔다(depth 유지).
        assert_eq!(
            nest(vec![at(1, 7), at(0, 8)]),
            vec![node(1, 7, vec![]), node(0, 8, vec![])]
        );
        assert_eq!(
            nest(vec![at(1, 7), at(1, 8)]),
            vec![node(1, 7, vec![]), node(1, 8, vec![])]
        );
    }

    #[test]
    fn nests_empty_input() {
        assert!(nest(Vec::new()).is_empty());
    }
}
