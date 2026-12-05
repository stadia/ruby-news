//! 댓글 작성·답글 폼. Rails `Components::Comments::CommentForm`·`CommentReplyForm`과 같은 마크업이다.
//! bg-surface-muted 위의 보조 텍스트는 DESIGN.md §9 대비 기준에 맞춰 Rails의 text-content-muted 대신 text-content-secondary를 쓴다.
//! Rails는 lexxy 편집기를 쓰지만 SPA는 textarea로 받고 문단 HTML로 바꿔 보낸다(서버가 저장 시 정제한다).

use std::sync::Arc;

use leptos::prelude::*;
use serde::Serialize;

use crate::api::{self, ApiError, Method};
use crate::components::icon::{ARROW_UTURN_LEFT, INFORMATION_CIRCLE, Icon, PENCIL_SQUARE};
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::{CreatedComment, DeletedComment};

/// Rails `Post::MAX_BODY_LENGTH`. 서버는 길이를 검증하지 않고 화면 카운터만 쓴다.
pub const MAX_BODY_LENGTH: usize = 1000;

/// 댓글 영역이 제공하는 문맥. 작성·답글·삭제 뒤 `reload`로 목록을 다시 불러오고,
/// 답글·삭제 요청 Action과 진행·오류·초안·섹션 알림은 목록 재생성 범위 밖에 두어 재조회 중에도 보존한다.
#[derive(Clone)]
pub struct CommentActions {
    pub slug: String,
    pub reload: Callback<()>,
    pub open_reply: RwSignal<Option<u64>>,
    pub reply_draft: RwSignal<String>,
    pub reply_error: RwSignal<Option<&'static str>>,
    pub reply_uncertain: RwSignal<bool>,
    pub reply_needs_focus: RwSignal<bool>,
    pub section_alert: RwSignal<Option<&'static str>>,
    pub reply_action: Action<(u64, String), Result<CreatedComment, ApiError>>,
    pub deleting_id: RwSignal<Option<u64>>,
    pub delete_failed_id: RwSignal<Option<u64>>,
    pub delete_action: Action<u64, (u64, Result<DeletedComment, ApiError>)>,
}

impl CommentActions {
    pub fn new(slug: String, api_base: String, login_url: String, reload: Callback<()>) -> Self {
        let open_reply = RwSignal::new(None);
        let reply_draft = RwSignal::new(String::new());
        let reply_error = RwSignal::new(None);
        let reply_uncertain = RwSignal::new(false);
        let reply_needs_focus = RwSignal::new(false);
        let section_alert = RwSignal::new(None);
        let deleting_id = RwSignal::new(None);
        let delete_failed_id = RwSignal::new(None);

        let posts_path = api::article_path(&slug, "/posts");
        let reply_path = posts_path.clone();
        let reply_api_base = api_base.clone();
        let reply_action = Action::new_local(move |(parent_id, body): &(u64, String)| {
            let (api_base, path) = (reply_api_base.clone(), reply_path.clone());
            let payload = NewComment {
                post: NewCommentBody {
                    body: body.clone(),
                    parent_id: Some(*parent_id),
                },
            };
            async move { api::send_json::<CreatedComment, _>(&api_base, &path, &payload).await }
        });

        let delete_action = Action::new_local(move |id: &u64| {
            let id = *id;
            let path = format!("{posts_path}/{id}");
            let api_base = api_base.clone();
            async move {
                (
                    id,
                    api::send::<DeletedComment>(Method::Delete, &api_base, &path).await,
                )
            }
        });

        let actions = Self {
            slug,
            reload,
            open_reply,
            reply_draft,
            reply_error,
            reply_uncertain,
            reply_needs_focus,
            section_alert,
            reply_action,
            deleting_id,
            delete_failed_id,
            delete_action,
        };
        let reply_done = actions.clone();
        let reply_login_url = login_url.clone();
        Effect::new(move |_| match reply_action.value().get() {
            // 201 응답 본문 디코드 실패(Decode)도 서버 저장은 끝났으므로 성공과 같이 정리·재조회한다.
            Some(Ok(_) | Err(ApiError::Decode(_))) => {
                reply_done.finish_reply();
                reply_done.section_alert.set(None);
                reply_done.reload.run(());
            }
            Some(Err(ApiError::Unauthorized)) => api::redirect_to_login(&reply_login_url),
            Some(Err(error)) => {
                let (key, should_reload, is_uncertain) = classify_submit_error(&error);
                if key == "comments.invalid_parent" {
                    // 부모 댓글이 사라지면 ReplyForm도 함께 사라지므로 안내를 섹션 배너로 올린다.
                    reply_done.finish_reply();
                    reply_done.section_alert.set(Some(key));
                } else {
                    reply_done.reply_error.set(Some(key));
                    reply_done.reply_uncertain.set(is_uncertain);
                }
                if should_reload {
                    reply_done.reload.run(());
                }
            }
            None => {}
        });
        let delete_done = actions.clone();
        Effect::new(move |_| match delete_action.value().get() {
            // 404는 이미 삭제된 상태이므로 성공과 마찬가지로 목록을 동기화한다.
            Some((_, Ok(_) | Err(ApiError::NotFound))) => {
                delete_done.deleting_id.set(None);
                delete_done.delete_failed_id.set(None);
                delete_done.reload.run(());
            }
            Some((_, Err(ApiError::Unauthorized))) => {
                delete_done.deleting_id.set(None);
                api::redirect_to_login(&login_url);
            }
            Some((id, Err(_))) => {
                delete_done.deleting_id.set(None);
                delete_done.delete_failed_id.set(Some(id));
            }
            None => {}
        });
        actions
    }

    pub fn delete_comment(&self, id: u64) {
        if self.delete_action.pending().get_untracked() {
            return;
        }
        self.deleting_id.set(Some(id));
        self.delete_failed_id.set(None);
        self.delete_action.dispatch(id);
    }

    /// 답글 폼을 열거나 닫거나 다른 댓글로 전환한다.
    /// 답글 전송 중에는 열기·닫기·전환을 모두 무시하며, 실행 시 초안과 오류를 초기화한다.
    pub fn toggle_reply(&self, id: u64) {
        if self.reply_action.pending().get_untracked() {
            return;
        }
        let next = if self.open_reply.get_untracked() == Some(id) {
            None
        } else {
            Some(id)
        };
        self.open_reply.set(next);
        self.reply_draft.set(String::new());
        self.reply_error.set(None);
        self.reply_uncertain.set(false);
        self.reply_needs_focus.set(next.is_some());
    }

    /// 사용자 취소로 답글 폼을 닫는다. 전송 중에는 무시한다.
    pub fn close_reply(&self) {
        if self.reply_action.pending().get_untracked() {
            return;
        }
        self.finish_reply();
    }

    /// 답글 폼 열림·초안·오류·포커스 플래그를 초기화한다(성공 완료·취소·부모 삭제 경로에서 공용).
    pub fn finish_reply(&self) {
        self.open_reply.set(None);
        self.reply_draft.set(String::new());
        self.reply_error.set(None);
        self.reply_uncertain.set(false);
        self.reply_needs_focus.set(false);
    }

    pub fn submit_reply(&self, parent_id: u64, body: String) {
        if body.is_empty()
            || self.reply_action.pending().get_untracked()
            || self.reply_uncertain.get_untracked()
        {
            return;
        }
        self.reply_error.set(None);
        self.section_alert.set(None);
        self.reply_action.dispatch((parent_id, body));
    }
}

const FOCUS_RING: &str = "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface-muted";
/// lexxy 편집기 상자(테두리·반경 10px·안쪽 여백 12px 14px·최소 높이 120px)와 같은 모양.
const TEXTAREA: &str = "block min-h-30.5 w-full resize-y rounded-[10px] border border-border-strong bg-surface px-3.5 py-3 text-sm/6 text-content placeholder:text-content-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface-muted";

/// 입력한 글을 줄마다 `<p>` 문단으로 바꾼다. 빈 줄은 버린다(lexxy는 `<p><br></p>`로 남기는 점이 다르다).
pub fn plain_text_to_html(text: &str) -> String {
    text.lines()
        .map(str::trim_end)
        .filter(|line| !line.trim().is_empty())
        .map(|line| {
            let escaped = line
                .replace('&', "&amp;")
                .replace('<', "&lt;")
                .replace('>', "&gt;")
                .replace('"', "&quot;");
            format!("<p>{escaped}</p>")
        })
        .collect()
}

#[derive(Serialize)]
struct NewComment {
    post: NewCommentBody,
}

#[derive(Serialize)]
struct NewCommentBody {
    body: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    parent_id: Option<u64>,
}

/// 작성 실패를 `(안내 문구 키, 목록 재조회 여부, 중복 방지 잠금 여부)`로 분류한다.
fn classify_submit_error(error: &ApiError) -> (&'static str, bool, bool) {
    match error {
        ApiError::Status(429, _) | ApiError::RateLimited(_) => {
            ("comments.rate_limited", false, false)
        }
        ApiError::Status(422, Some(code)) if code == "invalid_parent" => {
            ("comments.invalid_parent", true, false)
        }
        ApiError::Network(_) | ApiError::Status(408 | 500..=599, _) => {
            ("comments.submit_uncertain", true, true)
        }
        _ => ("comments.submit_failed", false, false),
    }
}

/// 루트 댓글 작성 Action. 성공·201 디코드 실패 시 입력을 비우고 목록을 다시 불러온다.
/// 401은 로그인으로 이동하고, 429·네트워크/5xx·기타 오류는 `classify_submit_error`에 따라 안내한다.
fn submit_root_action(
    text: RwSignal<String>,
    error_key: RwSignal<Option<&'static str>>,
    uncertain_lock: RwSignal<bool>,
) -> Action<String, Result<CreatedComment, ApiError>> {
    let config = expect_context::<Arc<Config>>();
    let actions = expect_context::<CommentActions>();
    let path = api::article_path(&actions.slug, "/posts");
    let api_base = config.api_base.clone();
    let action = Action::new_local(move |body: &String| {
        let (api_base, path) = (api_base.clone(), path.clone());
        let payload = NewComment {
            post: NewCommentBody {
                body: body.clone(),
                parent_id: None,
            },
        };
        async move { api::send_json::<CreatedComment, _>(&api_base, &path, &payload).await }
    });
    let login_url = config.login_url.clone();
    Effect::new(move |_| match action.value().get() {
        Some(Ok(_) | Err(ApiError::Decode(_))) => {
            text.set(String::new());
            error_key.set(None);
            uncertain_lock.set(false);
            actions.section_alert.set(None);
            actions.reload.run(());
        }
        Some(Err(ApiError::Unauthorized)) => api::redirect_to_login(&login_url),
        Some(Err(error)) => {
            let (key, should_reload, is_uncertain) = classify_submit_error(&error);
            error_key.set(Some(key));
            uncertain_lock.set(is_uncertain);
            if should_reload {
                actions.reload.run(());
            }
        }
        None => {}
    });
    action
}

/// 루트 댓글 제출 이벤트를 받아 보낸다. 보낼 내용이 없거나 요청 중·불확실 잠금 중이면 무시한다.
fn on_root_submit(
    action: Action<String, Result<CreatedComment, ApiError>>,
    text: RwSignal<String>,
    error_key: RwSignal<Option<&'static str>>,
    uncertain_lock: RwSignal<bool>,
) -> impl Fn(leptos::ev::SubmitEvent) {
    move |event| {
        event.prevent_default();
        let body = plain_text_to_html(&text.get_untracked());
        if body.is_empty() || action.pending().get_untracked() || uncertain_lock.get_untracked() {
            return;
        }
        error_key.set(None);
        action.dispatch(body);
    }
}

#[component]
fn CharacterCounter(text: RwSignal<String>) -> impl IntoView {
    view! {
        <div data-counter class="text-right text-xs text-content-secondary">
            // HTML maxlength와 같은 UTF-16 코드 단위로 센다.
            {move || text.get().encode_utf16().count()}"/"{MAX_BODY_LENGTH}
        </div>
    }
}

#[component]
fn LoginPrompt(before: String, after: String) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let location = window().location();
    let return_to = format!(
        "{}{}#comments",
        location.pathname().unwrap_or_default(),
        location.search().unwrap_or_default()
    );
    let href = api::login_redirect_url(&config.login_url, &return_to);
    view! {
        <div class="rounded-lg border border-border-muted bg-surface px-4 py-5 text-sm text-content-secondary">
            <Icon path=INFORMATION_CIRCLE class="mr-1 inline size-4 text-info-text" />
            {before}
            // 로그인은 서버 화면이므로 라우터를 거치지 않는다. 최소 터치 영역(44x44px)을 확보한다.
            <a href=href rel="external" class=format!("-my-2 inline-flex min-h-11 min-w-11 items-center justify-center rounded-sm px-1 text-info-text hover:text-info-text-hover {FOCUS_RING}")>
                {i18n.t("nav.login")}
            </a>
            {after}
        </div>
    }
}

/// 댓글 영역 맨 위의 작성 카드. 로그인하지 않았으면 같은 카드에 로그인 안내를 보인다.
#[component]
pub fn CommentForm(can_comment: bool) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let body = if can_comment {
        let text = RwSignal::new(String::new());
        let error_key = RwSignal::new(None);
        let uncertain_lock = RwSignal::new(false);
        let action = submit_root_action(text, error_key, uncertain_lock);
        let i18n_err = i18n.clone();
        view! {
            <form class="space-y-4" on:submit=on_root_submit(action, text, error_key, uncertain_lock)>
                <div class="flex flex-col gap-2">
                    <label for="comment_body" class="text-sm leading-none font-medium">{i18n.t("comments.body_label")}</label>
                    <textarea
                        id="comment_body"
                        rows="4"
                        required
                        maxlength=MAX_BODY_LENGTH
                        placeholder=i18n.t("comments.placeholder")
                        class=TEXTAREA
                        readonly=move || action.pending().get()
                        prop:value=move || text.get()
                        on:input=move |event| {
                            text.set(event_target_value(&event));
                            uncertain_lock.set(false);
                        }
                    >{text.get_untracked()}</textarea>
                    <CharacterCounter text />
                </div>
                <p role="alert" class="text-sm text-danger-text empty:hidden">
                    {move || error_key.get().map(|key| i18n_err.t(key))}
                </p>
                <div class="flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
                    <div class="text-xs text-content-secondary">
                        <Icon path=INFORMATION_CIRCLE class="mr-1 inline size-4" />
                        {i18n.t("comments.guideline")}
                    </div>
                    <button
                        type="submit"
                        aria-disabled=move || (action.pending().get() || uncertain_lock.get()).to_string()
                        class=format!("inline-flex h-12 items-center justify-center whitespace-nowrap rounded-lg bg-info-solid px-6 py-3 text-base font-medium text-brand-foreground shadow transition-colors duration-200 hover:bg-info-solid-hover aria-disabled:opacity-60 {FOCUS_RING}")
                    >
                        {i18n.t("comments.submit")}
                    </button>
                </div>
            </form>
        }
        .into_any()
    } else {
        view! { <LoginPrompt before=i18n.t("comments.login_prompt_before") after=i18n.t("comments.login_prompt_after") /> }
            .into_any()
    };
    view! {
        <div class="rounded-xl border border-border-muted bg-surface-muted p-6 text-content shadow">
            <h4 class="mb-4 flex items-center text-lg font-semibold text-content">
                <Icon path=PENCIL_SQUARE class="mr-2 size-5 text-info-text" />
                {i18n.t("comments.form_title")}
            </h4>
            {body}
        </div>
    }
}

/// 루트 댓글 카드 안에서 여는 답글 폼. 요청·초안·오류는 `CommentActions`에서 관리한다.
#[component]
pub fn ReplyForm(parent_id: u64, on_close: Callback<()>) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let actions = expect_context::<CommentActions>();
    let text = actions.reply_draft;
    let error_key = actions.reply_error;
    let uncertain_lock = actions.reply_uncertain;
    let reply_action = actions.reply_action;
    let needs_focus = actions.reply_needs_focus;
    let id = format!("reply_body_{parent_id}");
    let textarea_ref = NodeRef::<leptos::html::Textarea>::new();
    textarea_ref.on_load(move |el| {
        // 사용자가 폼을 방금 연 경우에만 포커스를 옮기고, 목록 재조회 재마운트에서는 빼앗지 않는다.
        if needs_focus.get_untracked() {
            needs_focus.set(false);
            let _ = el.focus();
        }
    });
    let i18n_err = i18n.clone();
    let submit_actions = actions.clone();
    view! {
        <div class="bg-surface/50">
            <div id=format!("reply_form_{parent_id}") class="p-4 lg:p-5">
                <h5 class="mb-3 flex items-center text-xs font-semibold tracking-wide text-content-secondary uppercase">
                    <Icon path=ARROW_UTURN_LEFT class="mr-1.5 size-3 text-info-text" />
                    {i18n.t("comments.reply_title")}
                </h5>
                <form
                    class="space-y-3"
                    on:submit=move |event| {
                        event.prevent_default();
                        let body = plain_text_to_html(&text.get_untracked());
                        submit_actions.submit_reply(parent_id, body);
                    }
                >
                    <div class="flex flex-col gap-2">
                        <label for=id.clone() class="sr-only">{i18n.t("comments.reply_title")}</label>
                        <textarea
                            node_ref=textarea_ref
                            id=id
                            rows="3"
                            required
                            maxlength=MAX_BODY_LENGTH
                            placeholder=i18n.t("comments.reply_placeholder")
                            class=TEXTAREA
                            readonly=move || reply_action.pending().get()
                            prop:value=move || text.get()
                            on:input=move |event| {
                                text.set(event_target_value(&event));
                                uncertain_lock.set(false);
                            }
                        >{text.get_untracked()}</textarea>
                        <CharacterCounter text />
                    </div>
                    <p role="alert" class="text-sm text-danger-text empty:hidden">
                        {move || error_key.get().map(|key| i18n_err.t(key))}
                    </p>
                    // Rails 버튼 높이(취소 36px, 제출 28px)는 음수 margin으로 맞추고 터치 영역은 44px로 둔다.
                    <div class="flex items-center justify-end gap-2">
                        <button
                            type="button"
                            aria-disabled=move || reply_action.pending().get().to_string()
                            on:click=move |_| {
                                if !reply_action.pending().get_untracked() {
                                    on_close.run(());
                                }
                            }
                            class=format!("-my-1 inline-flex min-h-11 items-center justify-center whitespace-nowrap rounded-md px-4 py-2 text-sm font-medium text-content-secondary transition-colors hover:text-content aria-disabled:opacity-60 {FOCUS_RING}")
                        >
                            {i18n.t("comments.cancel")}
                        </button>
                        <button
                            type="submit"
                            aria-disabled=move || (reply_action.pending().get() || uncertain_lock.get()).to_string()
                            class=format!("-my-2 inline-flex min-h-11 items-center rounded-md bg-info-solid px-4 py-1.5 text-xs font-medium text-brand-foreground transition-colors duration-200 hover:bg-info-solid-hover aria-disabled:opacity-60 {FOCUS_RING}")
                        >
                            {i18n.t("comments.reply_submit")}
                        </button>
                    </div>
                </form>
            </div>
        </div>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn converts_lines_to_escaped_paragraphs() {
        assert_eq!(
            plain_text_to_html("안녕\n\n  \n<b>&\"</b>"),
            "<p>안녕</p><p>&lt;b&gt;&amp;&quot;&lt;/b&gt;</p>"
        );
        assert_eq!(plain_text_to_html("  들여쓰기  "), "<p>  들여쓰기</p>");
        assert_eq!(plain_text_to_html(" \n\n"), "");
    }

    #[test]
    fn serializes_new_comment_omitting_none_parent_id() {
        let root = serde_json::to_value(NewComment {
            post: NewCommentBody {
                body: "<p>안녕</p>".into(),
                parent_id: None,
            },
        })
        .unwrap();
        assert_eq!(
            root,
            serde_json::json!({ "post": { "body": "<p>안녕</p>" } })
        );

        let reply = serde_json::to_value(NewComment {
            post: NewCommentBody {
                body: "<p>답글</p>".into(),
                parent_id: Some(42),
            },
        })
        .unwrap();
        assert_eq!(
            reply,
            serde_json::json!({ "post": { "body": "<p>답글</p>", "parent_id": 42 } })
        );
    }

    #[test]
    fn classifies_submit_errors_for_user_feedback() {
        assert_eq!(
            classify_submit_error(&ApiError::Status(429, Some("Rate limit exceeded".into()))),
            ("comments.rate_limited", false, false)
        );
        assert_eq!(
            classify_submit_error(&ApiError::Status(422, Some("invalid_parent".into()))),
            ("comments.invalid_parent", true, false)
        );
        assert_eq!(
            classify_submit_error(&ApiError::Network("timeout".into())),
            ("comments.submit_uncertain", true, true)
        );
        assert_eq!(
            classify_submit_error(&ApiError::Status(408, None)),
            ("comments.submit_uncertain", true, true)
        );
        assert_eq!(
            classify_submit_error(&ApiError::Status(500, None)),
            ("comments.submit_uncertain", true, true)
        );
        assert_eq!(
            classify_submit_error(&ApiError::Invalid {
                messages: vec!["a".into()],
                url_messages: vec![]
            }),
            ("comments.submit_failed", false, false)
        );
    }
}
