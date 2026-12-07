//! 새 비밀번호 설정 화면. 예전 Rails `Views::Passwords::Edit`(삭제됨)의 구성·문구를 옮겼다.
//! 토큰은 메일 링크의 `?reset_password_token=`에서 읽는다(없으면 셸을 내리는 서버가 로그인 화면으로 돌려보낸다).

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_query_map;

use crate::api::Method;
use crate::components::form_errors::{ErrorSummary, FormSubmit, INPUT, LABEL, SUBMIT};
use crate::i18n::I18n;

#[component]
pub fn PasswordEditPage() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let query = use_query_map();
    let token = query.with_untracked(|q| q.get("reset_password_token").unwrap_or_default());
    let password = RwSignal::new(String::new());
    let confirmation = RwSignal::new(String::new());
    let form = FormSubmit::new(Method::Put, "/auth/password");
    let body_token = token.clone();
    let on_submit = move |event: leptos::ev::SubmitEvent| {
        event.prevent_default();
        form.submit(serde_json::json!({ "user": {
            "reset_password_token": body_token,
            "password": password.get_untracked(),
            "password_confirmation": confirmation.get_untracked(),
        } }));
    };

    view! {
        <div class="mx-auto md:w-2/3 w-full">
            <h1 class="scroll-m-20 tracking-tight text-3xl lg:text-4xl font-bold">{i18n.t("passwords.edit.heading")}</h1>
            <form id="password_edit_form" class="contents" on:submit=on_submit>
                <ErrorSummary messages=form.messages />
                <input type="hidden" name="user[reset_password_token]" value=token />
                <div class="flex flex-col gap-2 my-5">
                    <label for="user_password" class=LABEL>{i18n.t("activerecord.attributes.user.password")}</label>
                    <input
                        type="password"
                        id="user_password"
                        name="user[password]"
                        required=true
                        autocomplete="new-password"
                        placeholder=i18n.t("helpers.placeholder.user.new_password")
                        maxlength="72"
                        bind:value=password
                        class=INPUT
                    />
                </div>
                <div class="flex flex-col gap-2 my-5">
                    <label for="user_password_confirmation" class=LABEL>{i18n.t("activerecord.attributes.user.password_confirmation")}</label>
                    <input
                        type="password"
                        id="user_password_confirmation"
                        name="user[password_confirmation]"
                        required=true
                        autocomplete="new-password"
                        placeholder=i18n.t("helpers.placeholder.user.new_password_confirmation")
                        maxlength="72"
                        bind:value=confirmation
                        class=INPUT
                    />
                </div>
                <div class="inline">
                    <button type="submit" class=SUBMIT disabled=move || form.pending()>
                        {i18n.t("passwords.edit.submit")}
                    </button>
                </div>
            </form>
        </div>
    }
}
