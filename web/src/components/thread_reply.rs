//! 글 스레드 답글 입력란. Rails `Components::Posts::PostForm`의 상세(원글 아래)·inline(답글 카드 아래) 마크업이다.
//! 원글 입력은 자기 초안을 갖고, inline 입력은 `CommentActions`의 답글 초안(열린 입력란 하나)을 쓴다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::components::comment_form::{
    CharacterCounter, CommentActions, MAX_BODY_LENGTH, RootDraft, TEXTAREA, on_root_submit,
    plain_text_to_html, submit_root_action,
};
use crate::i18n::I18n;

const FOCUS_RING: &str = "focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface";

#[component]
pub fn ThreadReplyForm(
    parent_id: u64,
    /// inline 입력란의 답글 대상 작성자. 없으면 원글 아래 입력란이다.
    #[prop(optional)]
    reply_to: Option<String>,
) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let actions = expect_context::<CommentActions>();
    let inline = reply_to.is_some();
    let (draft, pending, on_submit) = if inline {
        let draft = RootDraft {
            text: actions.reply_draft,
            error_key: actions.reply_error,
            messages: actions.reply_messages,
            uncertain_lock: actions.reply_uncertain,
        };
        let submit_actions = actions.clone();
        let on_submit = Callback::new(move |event: leptos::ev::SubmitEvent| {
            event.prevent_default();
            submit_actions.submit_reply(parent_id, plain_text_to_html(&draft.text.get_untracked()));
        });
        (draft, actions.reply_action.pending(), on_submit)
    } else {
        let draft = RootDraft {
            text: actions.root_draft,
            error_key: RwSignal::new(None),
            messages: RwSignal::new(Vec::new()),
            uncertain_lock: RwSignal::new(false),
        };
        let action = submit_root_action(draft);
        (
            draft,
            action.pending(),
            Callback::new(on_root_submit(action, draft)),
        )
    };
    let RootDraft {
        text,
        error_key,
        messages,
        uncertain_lock,
    } = draft;
    let (wrapper_id, wrapper_class, field_id) = if inline {
        ("inline_reply_form", "", "inline_reply_body")
    } else {
        ("post_form", "mb-6", "post_body")
    };
    let textarea_ref = NodeRef::<leptos::html::Textarea>::new();
    let wrapper = NodeRef::<leptos::html::Div>::new();
    let needs_focus = actions.reply_needs_focus;
    textarea_ref.on_load(move |el| {
        // 방금 연 inline 입력란에만 포커스를 옮기고, 스레드 재조회로 다시 그릴 때는 빼앗지 않는다.
        if inline && needs_focus.get_untracked() {
            needs_focus.set(false);
            let _ = el.focus();
        }
    });
    let replying_to = reply_to.map(|name| {
        view! {
            <p class="text-sm text-content-secondary">
                {i18n.t("posts.post_form.replying_to")}": "
                <span class="font-medium text-content">{name}</span>
            </p>
        }
    });
    let cancel = inline.then(|| {
        let actions = actions.clone();
        view! {
            <button
                type="button"
                aria-disabled=move || pending.get().to_string()
                on:click=move |_| {
                    if pending.get_untracked() {
                        return;
                    }
                    // Rails thread-reply#close처럼 바로 앞 카드의 답글 버튼으로 포커스를 돌려준다.
                    let card = wrapper.get_untracked().and_then(|form| form.previous_element_sibling());
                    actions.close_reply();
                    if let Some(Ok(Some(button))) = card.map(|card| card.query_selector("button[data-reply]")) {
                        let _ = leptos::wasm_bindgen::JsCast::unchecked_into::<web_sys::HtmlElement>(button).focus();
                    }
                }
                class=format!("-my-1 inline-flex min-h-11 items-center justify-center whitespace-nowrap rounded-md px-4 py-2 text-sm font-medium text-content-secondary transition-colors hover:bg-surface-hover hover:text-content aria-disabled:opacity-60 {FOCUS_RING}")
            >
                {i18n.t("posts.post_form.cancel")}
            </button>
        }
    });
    let i18n_err = i18n.clone();

    view! {
        <div node_ref=wrapper id=wrapper_id class=wrapper_class>
            <div class="rounded-xl border border-border-strong bg-surface text-content shadow-sm">
                <div class="p-4 sm:p-5">
                    <form class="space-y-3" autocomplete="off" on:submit=move |event| on_submit.run(event)>
                        {replying_to}
                        <label for=field_id class="sr-only">{i18n.t("posts.show.reply_body")}</label>
                        <textarea
                            node_ref=textarea_ref
                            id=field_id
                            rows="3"
                            required
                            maxlength=MAX_BODY_LENGTH
                            placeholder=i18n.t("helpers.placeholder.post.body")
                            class=TEXTAREA
                            readonly=move || pending.get()
                            prop:value=move || text.get()
                            on:input=move |event| {
                                text.set(event_target_value(&event));
                                uncertain_lock.set(false);
                            }
                        >{text.get_untracked()}</textarea>
                        <div role="alert" class="text-sm text-danger-text empty:hidden">
                            {move || error_key.get().map(|key| view! { <p>{i18n_err.t(key)}</p> })}
                            {move || messages.get().into_iter().map(|message| view! { <p>{message}</p> }).collect_view()}
                        </div>
                        <div class="flex items-center justify-between">
                            <CharacterCounter text />
                            <div class="flex items-center gap-2">
                                {cancel}
                                <button
                                    type="submit"
                                    aria-disabled=move || (pending.get() || uncertain_lock.get()).to_string()
                                    class=format!("-my-1 inline-flex min-h-11 items-center rounded-md bg-info-solid px-5 py-2 text-sm font-medium text-brand-foreground transition-colors duration-200 hover:bg-info-solid-hover cursor-pointer aria-disabled:opacity-60 {FOCUS_RING}")
                                >
                                    {i18n.t("posts.post_form.reply_submit")}
                                </button>
                            </div>
                        </div>
                    </form>
                </div>
            </div>
        </div>
    }
}
