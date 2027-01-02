//! 확인 메일 재전송 화면. 예전 Rails `Views::Confirmations::New`(삭제됨)의 구성·문구를 옮겼다.
//! 오류는 폼 위 요약 상자와 이메일 입력 아래에 함께 보인다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::Method;
use crate::components::form_errors::{ErrorSummary, FieldError, FormSubmit, has_error};
use crate::components::ui::button::{Button, ButtonSize};
use crate::components::ui::input::{Input, Label};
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
    let email_label = i18n.t("activerecord.attributes.user.email");
    let submit_label = i18n.t("devise.confirmations.new.submit");

    view! {
        <div class="mx-auto md:w-2/3 w-full">
            <h1 class="scroll-m-20 tracking-tight text-3xl lg:text-4xl font-bold">{i18n.t("devise.confirmations.new.title")}</h1>
            <form id="confirmation_new_form" class="contents" on:submit=on_submit>
                <ErrorSummary messages=form.messages />
                <div class="flex flex-col gap-2 my-5">
                    <Label attr:r#for="user_email">{email_label}</Label>
                    <Input
                        invalid=Signal::derive(move || has_error(form.fields, "email"))
                        value=email
                        attr:r#type="email"
                        attr:id="user_email"
                        attr:name="user[email]"
                        attr:required=true
                        attr:autofocus=true
                        attr:autocomplete="email"
                        attr:placeholder=i18n.t("devise.confirmations.new.email_placeholder")
                    />
                    <FieldError fields=form.fields name="email" />
                </div>
                <div class="inline">
                    <Button size=ButtonSize::Lg class="w-full sm:w-auto" attr:r#type="submit" attr:disabled=move || form.pending()>{submit_label}</Button>
                </div>
            </form>
        </div>
    }
}
