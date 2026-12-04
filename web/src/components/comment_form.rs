//! 댓글 작성·답글 폼. Rails `Components::Comments::CommentForm`·`CommentReplyForm`과 같은 마크업이다.
//! bg-surface-muted 위의 보조 텍스트는 DESIGN.md §9 대비 기준에 맞춰 Rails의 text-content-muted 대신 text-content-secondary를 쓴다.
//! Rails는 lexxy 편집기를 쓰지만 SPA는 textarea로 받고 문단 HTML로 바꿔 보낸다(서버가 저장 시 정제한다).

use std::sync::Arc;

use leptos::prelude::*;
use serde::Serialize;

use crate::api::{self, ApiError};
use crate::components::icon::{ARROW_UTURN_LEFT, INFORMATION_CIRCLE, Icon, PENCIL_SQUARE};
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::CreatedComment;

/// Rails `Post::MAX_BODY_LENGTH`. 서버는 길이를 검증하지 않고 화면 카운터만 쓴다.
pub const MAX_BODY_LENGTH: usize = 1000;

/// 댓글 영역이 제공하는 문맥. 작성·답글·삭제 뒤 `reload`로 목록을 다시 불러온다.
#[derive(Clone)]
pub struct CommentActions {
    pub slug: String,
    pub reload: Callback<()>,
}

const FOCUS_RING: &str = "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";
/// lexxy 편집기 상자(테두리·반경 10px·안쪽 여백 12px 14px·최소 높이 120px)와 같은 모양.
const TEXTAREA: &str = "block min-h-30.5 w-full resize-y rounded-[10px] border border-border-strong bg-surface px-3.5 py-3 text-sm/6 text-content placeholder:text-content-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";

/// 입력한 글을 lexxy처럼 줄마다 문단으로 바꾼다. 빈 줄은 버린다.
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

/// 작성 요청 Action. 성공하면 입력을 비우고 목록을 다시 불러온다. 401은 로그인 화면으로 보낸다.
fn submit_action(
    text: RwSignal<String>,
    failed: RwSignal<bool>,
    parent_id: Option<u64>,
    on_done: Callback<()>,
) -> Action<String, Result<CreatedComment, ApiError>> {
    let config = expect_context::<Arc<Config>>();
    let actions = expect_context::<CommentActions>();
    let path = format!("/articles/{}/posts", api::encode_component(&actions.slug));
    let api_base = config.api_base.clone();
    let action = Action::new_local(move |body: &String| {
        let (api_base, path) = (api_base.clone(), path.clone());
        let payload = NewComment {
            post: NewCommentBody {
                body: body.clone(),
                parent_id,
            },
        };
        async move { api::send_json::<CreatedComment, _>(&api_base, &path, &payload).await }
    });
    let login_url = config.login_url.clone();
    Effect::new(move |_| match action.value().get() {
        Some(Ok(_)) => {
            text.set(String::new());
            failed.set(false);
            on_done.run(());
            actions.reload.run(());
        }
        Some(Err(ApiError::Unauthorized)) => api::redirect_to_login(&login_url),
        Some(Err(_)) => failed.set(true),
        None => {}
    });
    action
}

/// 제출 이벤트를 받아 보낸다. 보낼 내용이 없거나 요청 중이면 무시한다.
fn on_submit(
    action: Action<String, Result<CreatedComment, ApiError>>,
    text: RwSignal<String>,
) -> impl Fn(leptos::ev::SubmitEvent) {
    move |event| {
        event.prevent_default();
        let body = plain_text_to_html(&text.get_untracked());
        if body.is_empty() || action.pending().get_untracked() {
            return;
        }
        action.dispatch(body);
    }
}

#[component]
fn CharacterCounter(text: RwSignal<String>) -> impl IntoView {
    view! {
        <div data-counter class="text-right text-xs text-content-secondary">
            {move || text.get().chars().count()}"/"{MAX_BODY_LENGTH}
        </div>
    }
}

#[component]
fn LoginPrompt(
    before: String,
    after: String,
    #[prop(default = "py-5")] padding: &'static str,
) -> impl IntoView {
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
        <div class=format!("rounded-lg border border-border-muted bg-surface px-4 {padding} text-sm text-content-secondary")>
            <Icon path=INFORMATION_CIRCLE class="mr-1 inline size-4 text-info-text" />
            {before}
            // 로그인은 서버 화면이므로 라우터를 거치지 않는다.
            <a href=href rel="external" class=format!("rounded-sm text-info-text hover:text-info-text-hover {FOCUS_RING}")>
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
        let failed = RwSignal::new(false);
        let action = submit_action(text, failed, None, Callback::new(|_| {}));
        view! {
            <form class="space-y-4" on:submit=on_submit(action, text)>
                <div class="flex flex-col gap-2">
                    <label for="comment_body" class="text-sm leading-none font-medium">{i18n.t("comments.body_label")}</label>
                    <textarea
                        id="comment_body"
                        rows="4"
                        required
                        maxlength=MAX_BODY_LENGTH
                        placeholder=i18n.t("comments.placeholder")
                        class=TEXTAREA
                        prop:value=move || text.get()
                        on:input=move |event| text.set(event_target_value(&event))
                    ></textarea>
                    <CharacterCounter text />
                </div>
                <p role="alert" class="text-sm text-danger-text empty:hidden">
                    {let message = i18n.t("comments.submit_failed"); move || failed.get().then(|| message.clone())}
                </p>
                <div class="flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
                    <div class="text-xs text-content-secondary">
                        <Icon path=INFORMATION_CIRCLE class="mr-1 inline size-4" />
                        {i18n.t("comments.guideline")}
                    </div>
                    <button
                        type="submit"
                        aria-disabled=move || action.pending().get().to_string()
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

/// 루트 댓글 카드 안에서 여는 답글 폼. `on_close`로 접는다.
#[component]
pub fn ReplyForm(parent_id: u64, on_close: Callback<()>) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let text = RwSignal::new(String::new());
    let failed = RwSignal::new(false);
    let action = submit_action(text, failed, Some(parent_id), on_close);
    let id = format!("reply_body_{parent_id}");
    view! {
        <div class="bg-surface/50">
            <div id=format!("reply_form_{parent_id}") class="p-4 lg:p-5">
                <h5 class="mb-3 flex items-center text-xs font-semibold tracking-wide text-content-secondary uppercase">
                    <Icon path=ARROW_UTURN_LEFT class="mr-1.5 size-3 text-info-text" />
                    {i18n.t("comments.reply_title")}
                </h5>
                <form class="space-y-3" on:submit=on_submit(action, text)>
                    <div class="flex flex-col gap-2">
                        <label for=id.clone() class="sr-only">{i18n.t("comments.reply_title")}</label>
                        <textarea
                            id=id
                            rows="3"
                            required
                            maxlength=MAX_BODY_LENGTH
                            placeholder=i18n.t("comments.reply_placeholder")
                            class=TEXTAREA
                            prop:value=move || text.get()
                            on:input=move |event| text.set(event_target_value(&event))
                        ></textarea>
                        <CharacterCounter text />
                    </div>
                    <p role="alert" class="text-sm text-danger-text empty:hidden">
                        {let message = i18n.t("comments.submit_failed"); move || failed.get().then(|| message.clone())}
                    </p>
                    // Rails 버튼 높이(h-9, 28px)는 음수 margin으로 맞추고 터치 영역은 44px로 둔다.
                    <div class="flex items-center justify-end gap-2">
                        <button
                            type="button"
                            on:click=move |_| on_close.run(())
                            class=format!("-my-1 inline-flex min-h-11 items-center justify-center whitespace-nowrap rounded-md px-4 py-2 text-sm font-medium text-content-secondary transition-colors hover:text-content {FOCUS_RING}")
                        >
                            {i18n.t("comments.cancel")}
                        </button>
                        <button
                            type="submit"
                            aria-disabled=move || action.pending().get().to_string()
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
}
