//! 새 비밀번호 설정 화면. 예전 Rails `Views::Passwords::Edit`(삭제됨)의 구성·문구를 옮겼다.
//! 토큰은 메일 링크의 `?reset_password_token=`에서 읽는다(없으면 셸을 내리는 서버가 로그인 화면으로 돌려보낸다).

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_query_map;

use crate::api::Method;
use crate::components::form_errors::{ErrorSummary, FormSubmit};
use crate::components::ui::button::{Button, ButtonSize};
use crate::components::ui::input::{Input, Label};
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
    let password_label = i18n.t("activerecord.attributes.user.password");
    let confirmation_label = i18n.t("activerecord.attributes.user.password_confirmation");
    let submit_label = i18n.t("passwords.edit.submit");

    view! {
        <div class="mx-auto md:w-2/3 w-full">
            <h1 class="scroll-m-20 tracking-tight text-3xl lg:text-4xl font-bold">{i18n.t("passwords.edit.heading")}</h1>
            <form id="password_edit_form" class="contents" on:submit=on_submit>
                <ErrorSummary messages=form.messages />
                <input type="hidden" name="user[reset_password_token]" value=token />
                <div class="flex flex-col gap-2 my-5">
                    <Label attr:r#for="user_password">{password_label}</Label>
                    <Input
                        value=password
                        attr:r#type="password"
                        attr:id="user_password"
                        attr:name="user[password]"
                        attr:required=true
                        attr:autocomplete="new-password"
                        attr:placeholder=i18n.t("helpers.placeholder.user.new_password")
                        attr:maxlength="72"
                    />
                </div>
                <div class="flex flex-col gap-2 my-5">
                    <Label attr:r#for="user_password_confirmation">{confirmation_label}</Label>
                    <Input
                        value=confirmation
                        attr:r#type="password"
                        attr:id="user_password_confirmation"
                        attr:name="user[password_confirmation]"
                        attr:required=true
                        attr:autocomplete="new-password"
                        attr:placeholder=i18n.t("helpers.placeholder.user.new_password_confirmation")
                        attr:maxlength="72"
                    />
                </div>
                <div class="inline">
                    <Button size=ButtonSize::Lg class="w-full sm:w-auto" attr:r#type="submit" attr:disabled=move || form.pending()>{submit_label}</Button>
                </div>
            </form>
        </div>
    }
}
