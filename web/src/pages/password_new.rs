//! 비밀번호 재설정 메일 요청 화면. 예전 Rails `Views::Passwords::New`(삭제됨)의 구성·문구를 옮겼다.
//! Rails와 다른 점: 제출 버튼은 min-h-11(44px), 라벨은 입력 id를 가리키고, 검증 실패는 요약 상자로 보인다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_query_map;

use crate::api::Method;
use crate::components::form_errors::{ErrorSummary, FormSubmit, INPUT, LABEL, SUBMIT};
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

    view! {
        <div class="mx-auto md:w-2/3 w-full">
            <h1 class="scroll-m-20 tracking-tight text-3xl lg:text-4xl font-bold">{i18n.t("passwords.new.heading")}</h1>
            <form id="password_new_form" class="contents" on:submit=on_submit>
                <ErrorSummary messages=form.messages />
                <div class="flex flex-col gap-2 my-5">
                    <label for="user_email" class=LABEL>{i18n.t("activerecord.attributes.user.email")}</label>
                    <input
                        type="email"
                        id="user_email"
                        name="user[email]"
                        required=true
                        autofocus=true
                        autocomplete="username"
                        placeholder=i18n.t("helpers.placeholder.user.email")
                        bind:value=email
                        class=INPUT
                    />
                </div>
                <div class="inline">
                    <button type="submit" class=SUBMIT disabled=move || form.pending()>
                        {i18n.t("passwords.new.submit")}
                    </button>
                </div>
            </form>
        </div>
    }
}
