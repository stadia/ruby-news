//! 확인 대화상자(RubyUI AlertDialog 마크업). 브라우저 confirm 대신 쓴다.

use leptos::html;
use leptos::prelude::*;

use crate::i18n::I18n;

const DIALOG_BUTTON: &str = "inline-flex min-h-11 items-center justify-center whitespace-nowrap rounded-md px-4 py-2 text-sm font-medium transition-colors aria-disabled:opacity-60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface";

/// `open`이 참일 때 그린다. 열리면 취소 버튼으로, 닫히면 `trigger`로 포커스를 옮기고,
/// Escape로 닫으며 두 버튼 사이에서만 Tab이 돈다(aria-modal). `pending` 동안 확인은 다시 보내지 않는다.
#[component]
pub fn ConfirmDialog(
    open: RwSignal<bool>,
    message: String,
    confirm_label: String,
    pending: Signal<bool>,
    on_confirm: Callback<()>,
    trigger: NodeRef<html::Button>,
    /// 제목 아래 보조 설명(대상 글 제목 등).
    #[prop(optional)]
    description: Option<String>,
) -> impl IntoView {
    let i18n = expect_context::<std::sync::Arc<I18n>>();
    let cancel_button = NodeRef::<html::Button>::new();
    let confirm_button = NodeRef::<html::Button>::new();
    Effect::new(move |was_open: Option<bool>| {
        let is_open = open.get();
        if is_open {
            if let Some(button) = cancel_button.get() {
                let _ = button.focus();
            }
        } else if was_open == Some(true)
            && let Some(button) = trigger.get()
        {
            let _ = button.focus();
        }
        is_open
    });
    let close = move || open.set(false);
    let on_keydown = move |event: web_sys::KeyboardEvent| match event.key().as_str() {
        "Escape" => close(),
        "Tab" => {
            let (from, to) = if event.shift_key() {
                (cancel_button, confirm_button)
            } else {
                (confirm_button, cancel_button)
            };
            let active = document().active_element();
            if let (Some(from), Some(to)) = (from.get(), to.get())
                && active.as_ref() == Some(from.as_ref())
            {
                event.prevent_default();
                let _ = to.focus();
            }
        }
        _ => {}
    };
    let cancel_label = i18n.t("cancel");

    move || {
        open.get().then(|| {
            let described_by = description.is_some().then_some("confirm-dialog-description");
            view! {
                <div>
                    <div class="fixed inset-0 z-50 bg-app/80 backdrop-blur-sm" aria-hidden="true" on:click=move |_| close()></div>
                    <div
                        role="alertdialog"
                        aria-modal="true"
                        aria-labelledby="confirm-dialog-title"
                        aria-describedby=described_by
                        class="fixed left-1/2 top-1/2 z-50 flex w-full max-w-lg max-h-screen -translate-x-1/2 -translate-y-1/2 flex-col gap-4 overflow-y-auto border border-border-strong bg-surface p-6 text-content shadow-lg sm:rounded-lg"
                        on:keydown=on_keydown
                    >
                        <h2 id="confirm-dialog-title" class="text-lg font-semibold">{message.clone()}</h2>
                        {description.clone().map(|text| view! {
                            <p id="confirm-dialog-description" class="text-sm text-content-secondary">{text}</p>
                        })}
                        <div class="flex flex-col-reverse gap-2 sm:flex-row sm:justify-end">
                            <button
                                type="button"
                                data-dialog="cancel"
                                node_ref=cancel_button
                                class=format!("{DIALOG_BUTTON} border border-border-strong bg-surface text-content hover:bg-surface-hover")
                                on:click=move |_| close()
                            >
                                {cancel_label.clone()}
                            </button>
                            <button
                                type="button"
                                data-dialog="confirm"
                                node_ref=confirm_button
                                class=format!("{DIALOG_BUTTON} bg-danger-solid text-brand-foreground hover:bg-danger-solid-hover")
                                aria-disabled=move || pending.get().to_string()
                                on:click=move |_| {
                                    if !pending.get_untracked() {
                                        on_confirm.run(());
                                    }
                                }
                            >
                                {confirm_label.clone()}
                            </button>
                        </div>
                    </div>
                </div>
            }
        })
    }
}
