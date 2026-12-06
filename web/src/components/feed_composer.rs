//! 피드 맨 위 작성창. Rails `Components::Posts::PostForm`(피드)과 같은 구성: 오류 → 답글 배너 → 본문 → 카운터·"블로그 쓰기"·제출.
//! 답글 배너 미리보기는 bg-surface-muted 위라 DESIGN.md 대비 기준에 맞춰 Rails의 text-content-muted 대신 text-content-secondary를 쓴다.

use std::sync::Arc;

use leptos::html;
use leptos::prelude::*;
use serde::Serialize;

use crate::api::{self, ApiError};
use crate::app::ServerNavigate;
use crate::components::comment_form::{
    CharacterCounter, CommentTarget, MAX_BODY_LENGTH, RootDraft, TEXTAREA, plain_text_to_html,
};
use crate::config::Config;
use crate::i18n::I18n;
use crate::pages::feed::FeedState;
use crate::types::{BlogDraft, CreatedPost, Post};

const FOCUS_RING: &str = "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface";
const BLOG_EDITOR_PATH: &str = "/blog_posts/new";
/// Rails `truncate(…, length: 120)`.
const PREVIEW_LENGTH: usize = 120;

/// 카드의 "답글"로 고른 답글 대상.
#[derive(Clone, Debug, PartialEq)]
pub struct ReplyTarget {
    pub parent_id: u64,
    pub author_name: String,
    pub preview: String,
}

impl ReplyTarget {
    pub fn from_post(post: &Post) -> Self {
        Self {
            parent_id: post.id,
            author_name: post.author_name.clone(),
            preview: reply_preview(&post.body_html),
        }
    }
}

/// 본문 HTML의 태그를 걷고 공백을 접은 뒤 120자로 자른다(Rails `truncate(strip_tags(body).squish, length: 120)`).
/// 문단 사이가 붙지 않도록 태그는 공백으로 바꾼다.
pub fn reply_preview(body_html: &str) -> String {
    let mut text = String::with_capacity(body_html.len());
    let mut in_tag = false;
    for c in body_html.chars() {
        match c {
            '<' => in_tag = true,
            '>' if in_tag => {
                in_tag = false;
                text.push(' ');
            }
            _ if !in_tag => text.push(c),
            _ => {}
        }
    }
    // 서버가 정제한 HTML이라 남는 엔티티는 이 몇 가지다. &amp;는 마지막에 풀어 이중 해석을 막는다.
    let text = text
        .replace("&nbsp;", " ")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&amp;", "&");
    let squished = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if squished.chars().count() <= PREVIEW_LENGTH {
        return squished;
    }
    let mut cut: String = squished.chars().take(PREVIEW_LENGTH - 3).collect();
    cut.push_str("...");
    cut
}

#[derive(Serialize)]
struct NewPost {
    post: NewPostBody,
}

#[derive(Serialize)]
struct NewPostBody {
    body: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    parent_id: Option<u64>,
}

#[derive(Serialize)]
struct NewBlogDraft {
    body: String,
}

fn blog_editor_url(draft_key: Option<&str>) -> String {
    match draft_key {
        Some(key) => format!(
            "{BLOG_EDITOR_PATH}?draft_key={}",
            api::encode_component(key)
        ),
        None => BLOG_EDITOR_PATH.to_string(),
    }
}

fn feed_error_key(key: Option<&'static str>) -> Option<&'static str> {
    match key {
        Some("comments.invalid_parent") => Some("posts.post_form.invalid_parent"),
        Some("comments.submit_uncertain") => Some("posts.post_form.submit_uncertain"),
        Some("comments.submit_failed") => Some("posts.post_form.submit_failed"),
        other => other,
    }
}

#[component]
pub fn FeedComposer(
    reply: RwSignal<Option<ReplyTarget>>,
    on_reload: Callback<()>,
) -> impl IntoView {
    let state = expect_context::<FeedState>();
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    // 이벤트 핸들러에서는 문맥을 찾을 수 없어 미리 받아 둔다.
    let server = use_context::<ServerNavigate>();
    let draft = RootDraft::new();
    let RootDraft {
        text,
        error_key,
        messages,
        uncertain_lock,
    } = draft;

    let api_base = config.api_base.clone();
    let submit = Action::new_local(move |payload: &(String, Option<u64>)| {
        let api_base = api_base.clone();
        let payload = NewPost {
            post: NewPostBody {
                body: payload.0.clone(),
                parent_id: payload.1,
            },
        };
        async move { api::send_json::<CreatedPost, _>(&api_base, "/posts", &payload).await }
    });
    let api_base = config.api_base.clone();
    let stash = Action::new_local(move |body: &String| {
        let api_base = api_base.clone();
        let payload = NewBlogDraft { body: body.clone() };
        async move { api::send_json::<BlogDraft, _>(&api_base, api::BLOG_DRAFTS_PATH, &payload).await }
    });

    let clear_errors = move || {
        error_key.set(None);
        messages.set(Vec::new());
    };
    let submitted_parent = RwSignal::new(None::<u64>);
    let submitted_body = RwSignal::new(None::<String>);
    let uncertain_body = RwSignal::new(None::<String>);
    let clear_matching_reply = move || {
        let target = submitted_parent.get_untracked();
        if target.is_some() && reply.with_untracked(|r| r.as_ref().map(|r| r.parent_id)) == target {
            reply.set(None);
        }
    };
    let login_url = config.login_url.clone();
    Effect::new(move |_| match submit.value().get() {
        // 201 본문을 못 읽어도(Decode) 저장은 끝났으므로 입력을 비운다. 목록에 넣을 글이 없을 뿐이다.
        Some(result @ (Ok(_) | Err(ApiError::Decode(_)))) => {
            if let Ok(created) = result {
                if let Some(parent_id) = created.post.parent_id {
                    state.bump_children(parent_id);
                }
                state.prepend(created.post);
            }
            text.set(String::new());
            clear_matching_reply();
            clear_errors();
            uncertain_body.set(None);
            uncertain_lock.set(false);
        }
        Some(Err(ApiError::Unauthorized)) => api::redirect_to_login(&login_url),
        Some(Err(error)) => {
            // 글 스레드 답글과 같은 /posts 쓰기라 오류 분류를 재사용하고 피드 문구로 바꾼다(root_id는 분류에 쓰지 않는다).
            let (key, found, should_reload, is_uncertain) =
                CommentTarget::PostThread { root_id: 0 }.classify(&error);
            error_key.set(feed_error_key(key));
            messages.set(found);
            if should_reload {
                clear_matching_reply();
            }
            if is_uncertain {
                uncertain_body.set(submitted_body.get_untracked());
                uncertain_lock.set(true);
            } else {
                uncertain_body.set(None);
                uncertain_lock.set(false);
            }
            if should_reload || is_uncertain {
                on_reload.run(());
            }
        }
        None => {}
    });
    // 보관이 끝나 이동을 시작한 뒤에는 페이지가 내려갈 때까지 버튼·입력을 다시 열지 않는다(같은 본문이 짧은 글로 올라가는 것을 막는다).
    // 브라우저 뒤로 가기(bfcache 복원)로 돌아오면 pageshow(persisted)에서 잠금을 푼다.
    let leaving = RwSignal::new(false);
    let pageshow = window_event_listener(leptos::ev::pageshow, move |event| {
        if event.persisted() {
            leaving.set(false);
        }
    });
    on_cleanup(move || pageshow.remove());
    let login_url = config.login_url.clone();
    Effect::new(move |_| match stash.value().get() {
        Some(Ok(draft)) => {
            leaving.set(true);
            assign_blog(server, Some(&draft.draft_key));
        }
        Some(Err(ApiError::Unauthorized)) => api::redirect_to_login(&login_url),
        // 서버 문구는 같은 번역 키(`posts.blog.draft_stash_failed`)라 SPA 문구로 보인다.
        Some(Err(_)) => {
            messages.set(Vec::new());
            error_key.set(Some("posts.blog.draft_stash_failed"));
        }
        None => {}
    });

    let pending = submit.pending();
    let stashing = stash.pending();
    let on_submit = move |event: leptos::ev::SubmitEvent| {
        event.prevent_default();
        let body = plain_text_to_html(&text.get_untracked());
        if body.is_empty()
            || pending.get_untracked()
            || stashing.get_untracked()
            || leaving.get_untracked()
            || uncertain_lock.get_untracked()
        {
            return;
        }
        clear_errors();
        let parent_id = reply.with_untracked(|r| r.as_ref().map(|r| r.parent_id));
        submitted_parent.set(parent_id);
        submitted_body.set(Some(body.clone()));
        submit.dispatch((body, parent_id));
    };
    let on_blog = move |_| {
        if pending.get_untracked() || stashing.get_untracked() || leaving.get_untracked() {
            return;
        }
        let body = plain_text_to_html(&text.get_untracked());
        if body.is_empty() {
            assign_blog(server, None);
            return;
        }
        clear_errors();
        stash.dispatch(body);
    };

    let wrapper = NodeRef::<html::Div>::new();
    let textarea = NodeRef::<html::Textarea>::new();
    // 카드에서 답글 대상을 고르면(바꾸면) Rails post-form#activateReply처럼 작성창으로 옮겨 간다.
    Effect::new(move |_| {
        if reply.with(Option::is_none) {
            return;
        }
        if let Some(area) = textarea.get_untracked() {
            let _ = area.focus();
        }
        if let Some(wrapper) = wrapper.get_untracked() {
            let options = web_sys::ScrollIntoViewOptions::new();
            options.set_block(web_sys::ScrollLogicalPosition::Center);
            options.set_behavior(scroll_behavior());
            wrapper.scroll_into_view_with_scroll_into_view_options(&options);
        }
    });

    let banner = {
        let replying_to = i18n.t("posts.post_form.replying_to");
        let cancel = i18n.t("posts.post_form.cancel");
        move || {
            reply.get().map(|target| {
                view! {
                    <div id="post_reply_banner" class="rounded-lg border border-border-muted bg-surface-muted px-3 py-2">
                        <div class="flex items-center justify-between gap-3">
                            <p class="text-sm text-content-secondary">
                                {replying_to.clone()}": "
                                <span data-reply-label="" class="font-medium text-content">{target.author_name}</span>
                            </p>
                            <button
                                id="post_reply_cancel"
                                type="button"
                                on:click=move |_| reply.set(None)
                                class=format!("-my-2 inline-flex min-h-11 items-center justify-center whitespace-nowrap rounded-md px-3 text-xs font-medium text-content-secondary transition-colors hover:text-content {FOCUS_RING}")
                            >
                                {cancel.clone()}
                            </button>
                        </div>
                        <p data-reply-preview="" class="mt-2 text-sm text-content-secondary wrap-break-word">{target.preview}</p>
                    </div>
                }
            })
        }
    };
    let i18n_err = i18n.clone();
    let i18n_submit = i18n.clone();

    view! {
        <div node_ref=wrapper id="post_form" class="mb-6">
            <div class="rounded-xl border bg-surface text-content border-border-muted shadow-sm">
                <div class="p-4 sm:p-5">
                    <form class="space-y-3" autocomplete="off" on:submit=on_submit>
                        <div role="alert" class="text-sm text-danger-text empty:hidden">
                            {move || error_key.get().map(|key| view! { <p>{i18n_err.t(key)}</p> })}
                            {move || messages.get().into_iter().map(|message| view! { <p>{message}</p> }).collect_view()}
                        </div>
                        {banner}
                        <label for="post_body" class="sr-only">{i18n.t("helpers.placeholder.post.body")}</label>
                        <textarea
                            node_ref=textarea
                            id="post_body"
                            rows="3"
                            required
                            maxlength=MAX_BODY_LENGTH
                            placeholder=i18n.t("helpers.placeholder.post.body")
                            class=TEXTAREA
                            readonly=move || pending.get() || stashing.get() || leaving.get()
                            prop:value=move || text.get()
                            on:input=move |event| {
                                let value = event_target_value(&event);
                                let same_as_uncertain = uncertain_body.with_untracked(|prev| {
                                    prev.as_deref()
                                        .is_some_and(|body| body == plain_text_to_html(&value))
                                });
                                text.set(value);
                                uncertain_lock.set(same_as_uncertain);
                            }
                        ></textarea>
                        <div class="flex items-center justify-between">
                            <CharacterCounter text />
                            <div class="flex items-center gap-2">
                                <button
                                    id="post_blog"
                                    type="button"
                                    aria-disabled=move || (pending.get() || stashing.get() || leaving.get()).to_string()
                                    on:click=on_blog
                                    class=format!("-my-1 inline-flex min-h-11 items-center justify-center whitespace-nowrap rounded-md bg-surface-muted px-4 py-2 text-sm font-medium text-content-secondary transition-colors hover:bg-surface-hover aria-disabled:opacity-60 {FOCUS_RING}")
                                >
                                    {i18n.t("posts.post_form.blog")}
                                </button>
                                <button
                                    type="submit"
                                    aria-disabled=move || (pending.get() || stashing.get() || leaving.get() || uncertain_lock.get()).to_string()
                                    class=format!("-my-1 inline-flex min-h-11 items-center rounded-lg bg-info-solid px-5 py-2 text-sm font-medium text-brand-foreground transition-colors duration-200 hover:bg-info-solid-hover cursor-pointer aria-disabled:opacity-60 {FOCUS_RING}")
                                >
                                    {move || {
                                        let key = if reply.with(Option::is_some) {
                                            "posts.post_form.reply_submit"
                                        } else {
                                            "posts.post_form.post_submit"
                                        };
                                        i18n_submit.t(key)
                                    }}
                                </button>
                            </div>
                        </div>
                    </form>
                </div>
            </div>
        </div>
    }
}

/// 블로그 편집기는 Rails 화면이라 전체 페이지로 이동한다.
fn assign_blog(server: Option<ServerNavigate>, draft_key: Option<&str>) {
    api::assign_location(&blog_editor_url(draft_key), server);
}

/// 감소된 모션을 원하면 바로 옮긴다(Rails `scrollBehavior()`).
fn scroll_behavior() -> web_sys::ScrollBehavior {
    let reduced = window()
        .match_media("(prefers-reduced-motion: reduce)")
        .ok()
        .flatten()
        .is_some_and(|query| query.matches());
    if reduced {
        web_sys::ScrollBehavior::Instant
    } else {
        web_sys::ScrollBehavior::Smooth
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reply_preview_strips_tags_and_squishes() {
        assert_eq!(reply_preview("<p>a</p><p>b</p>"), "a b");
        assert_eq!(reply_preview("<p> x &amp; y\n z </p>"), "x & y z");
    }

    #[test]
    fn reply_preview_truncates_to_120_with_ellipsis() {
        let long = "가".repeat(130);
        let preview = reply_preview(&format!("<p>{long}</p>"));
        assert_eq!(preview.chars().count(), 120);
        assert!(preview.ends_with("..."));
        assert_eq!(reply_preview(&"나".repeat(120)), "나".repeat(120));
    }

    #[test]
    fn serializes_new_post_without_parent_and_blog_url() {
        let new_post = NewPost {
            post: NewPostBody {
                body: "<p>a</p>".into(),
                parent_id: None,
            },
        };
        assert_eq!(
            serde_json::to_value(new_post).unwrap(),
            serde_json::json!({ "post": { "body": "<p>a</p>" } })
        );
        assert_eq!(blog_editor_url(None), "/blog_posts/new");
        assert_eq!(
            blog_editor_url(Some("ab cd")),
            "/blog_posts/new?draft_key=ab%20cd"
        );
    }
}
