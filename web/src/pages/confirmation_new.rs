//! 확인 메일 재전송 화면. 예전 Rails `Views::Confirmations::New`(삭제됨)의 구성·문구를 옮겼다.
//! 오류는 폼 위 요약 상자와 이메일 입력 아래에 함께 보인다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::Method;
use crate::components::form_errors::{
    ErrorSummary, FieldError, FormSubmit, INPUT, INPUT_INVALID, LABEL, SUBMIT, aria_invalid,
    has_error,
};
use crate::i18n::I18n;

#[component]
pub fn ConfirmationNewPage() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let email = RwSignal::new(String::new());
    let form = FormSubmit::new(Method::Post, "/auth/confirmation");
    let on_submit = move |event: leptos::ev::SubmitEvent| {
        event.prevent_default();
        form.submit(serde_json::json!({ "user": { "email": email.get_untracked() } }));
    };

    view! {
        <div class="mx-auto md:w-2/3 w-full">
            <h1 class="scroll-m-20 tracking-tight text-3xl lg:text-4xl font-bold">{i18n.t("devise.confirmations.new.title")}</h1>
            <form id="confirmation_new_form" class="contents" on:submit=on_submit>
                <ErrorSummary messages=form.messages />
                <div class="flex flex-col gap-2 my-5">
                    <label for="user_email" class=LABEL>{i18n.t("activerecord.attributes.user.email")}</label>
                    <input
                        type="email"
                        id="user_email"
                        name="user[email]"
                        required=true
                        autofocus=true
                        autocomplete="email"
                        placeholder=i18n.t("devise.confirmations.new.email_placeholder")
                        bind:value=email
                        class=move || if has_error(form.fields, "email") { INPUT_INVALID } else { INPUT }
                        aria-invalid=move || aria_invalid(form.fields, "email")
                    />
                    <FieldError fields=form.fields name="email" />
                </div>
                <div class="inline">
                    <button type="submit" class=SUBMIT disabled=move || form.pending()>
                        {i18n.t("devise.confirmations.new.submit")}
                    </button>
                </div>
            </form>
        </div>
    }
}
