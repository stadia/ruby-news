//! 비밀번호 재설정 메일 요청 화면. 예전 Rails `Views::Passwords::New`(삭제됨)의 구성·문구를 옮겼다.
//! Rails와 다른 점: 제출 버튼은 min-h-11(44px), 라벨은 입력 id를 가리키고, 검증 실패는 요약 상자로 보인다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_query_map;

use crate::api::Method;
use crate::components::form_errors::{ErrorSummary, FormSubmit};
use crate::components::ui::button::{Button, ButtonSize};
use crate::components::ui::input::{Input, Label};
use crate::i18n::I18n;

#[component]
pub fn PasswordNewPage() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let query = use_query_map();
    let email = RwSignal::new(query.with_untracked(|q| q.get("email").unwrap_or_default()));
    let form = FormSubmit::new(Method::Post, "/auth/password");
    let on_submit = move |event: leptos::ev::SubmitEvent| {
        event.prevent_default();
        form.submit(serde_json::json!({ "user": { "email": email.get_untracked() } }));
    };
    let email_label = i18n.t("activerecord.attributes.user.email");
    let submit_label = i18n.t("passwords.new.submit");

    view! {
        <div class="mx-auto md:w-2/3 w-full">
            <h1 class="scroll-m-20 tracking-tight text-3xl lg:text-4xl font-bold">{i18n.t("passwords.new.heading")}</h1>
            <form id="password_new_form" class="contents" on:submit=on_submit>
                <ErrorSummary messages=form.messages />
                <div class="flex flex-col gap-2 my-5">
                    <Label attr:r#for="user_email">{email_label}</Label>
                    <Input
                        value=email
                        attr:r#type="email"
                        attr:id="user_email"
                        attr:name="user[email]"
                        attr:required=true
                        attr:autofocus=true
                        attr:autocomplete="username"
                        attr:placeholder=i18n.t("helpers.placeholder.user.email")
                    />
                </div>
                <div class="inline">
                    <Button size=ButtonSize::Lg class="w-full sm:w-auto" attr:r#type="submit" attr:disabled=move || form.pending()>{submit_label}</Button>
                </div>
            </form>
        </div>
    }
}
