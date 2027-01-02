//! OAuth 가입 마무리 화면(`/account/oauth-signup`). 예전 Rails `Views::Users::OauthSignup`(삭제됨)의 구성·순서
//! (제목·부제 → 이름·이메일(읽기 전용) → 아이디 → 제출)와 문구를 옮겼다.
//! Rails와 다른 점: 가입 정보는 `GET /api/v1/auth/oauth_signup`, 제출은 `POST`가 받고, 오류가 있는 입력은 `aria-invalid`를 갖는다.
//! 세션에 가입 정보가 없으면(404) 폼 대신 만료 안내와 로그인 링크를 보인다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::{self, ApiError, Method};
use crate::components::form_errors::{ErrorSummary, FieldError, FormSubmit, has_error};
use crate::components::ui::LoadingStatus;
use crate::components::ui::button::{Button, ButtonSize};
use crate::components::ui::input::{Input, Label};
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::OauthSignupInfo;

/// 로그인 화면 경로. 링크는 `rel="external"`로 전체 페이지를 받는다(서버 셸이 로그인 상태를 본다).
const LOGIN_PATH: &str = "/login";
/// 이 화면 경로. 제출 중 세션이 사라지면(404) 셸을 다시 받아 셸 guard가 `/login`과 만료 알림으로 보내게 한다.
const OAUTH_SIGNUP_PATH: &str = "/account/oauth-signup";

#[component]
pub fn OauthSignupPage() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let config = expect_context::<Arc<Config>>();
    let api_base = config.api_base.clone();
    let info = LocalResource::new(move || {
        let api_base = api_base.clone();
        async move { api::get::<OauthSignupInfo>(&api_base, "/auth/oauth_signup").await }
    });
    let failed = i18n.t("error.generic");
    let retry = i18n.t("retry");

    view! {
        <Transition fallback=move || view! { <LoadingStatus /> }>
            {move || {
                info.get().map(|result| match result {
                    Ok(info) => view! { <OauthSignupForm info /> }.into_any(),
                    Err(ApiError::NotFound) => view! { <SessionMissing /> }.into_any(),
                    Err(_) => view! {
                        <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p>
                        <button type="button" class="min-h-11 text-link" on:click=move |_| info.refetch()>{retry.clone()}</button>
                    }.into_any(),
                })
            }}
        </Transition>
    }
}

/// 세션이 끝났거나 이미 가입을 마친 경우. Rails는 `/login`으로 보내며 같은 문구를 알렸다.
#[component]
fn SessionMissing() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    view! {
        <div class="max-w-2xl mx-auto py-12 px-4 sm:px-6 space-y-4">
            <p role="alert" class="text-content-secondary">{i18n.t("users.oauth_signup.session_missing")}</p>
            <a href=LOGIN_PATH rel="external" class="inline-flex min-h-11 items-center text-link hover:text-link-hover hover:underline underline-offset-4">
                {i18n.t("sessions.new.submit")}
            </a>
        </div>
    }
}

#[component]
fn OauthSignupForm(info: OauthSignupInfo) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let username = RwSignal::new(info.username);
    let form = FormSubmit::new(Method::Post, "/auth/oauth_signup");
    let server = use_context::<crate::app::ServerNavigate>();
    Effect::new(move |_| {
        if form.not_found.get() {
            api::assign_location(OAUTH_SIGNUP_PATH, server);
        }
    });
    let on_submit = move |event: leptos::ev::SubmitEvent| {
        event.prevent_default();
        form.submit(serde_json::json!({ "user": { "username": username.get_untracked() } }));
    };
    let name_label = i18n.t("activerecord.attributes.user.name");
    let email_label = i18n.t("activerecord.attributes.user.email");
    let username_label = i18n.t("activerecord.attributes.user.username");
    let submit_label = i18n.t("users.oauth_signup.submit");

    view! {
        <div class="max-w-2xl mx-auto py-12 px-4 sm:px-6">
            <div class="mb-6">
                <h1 class="scroll-m-20 text-3xl lg:text-4xl font-bold text-content tracking-tight">{i18n.t("users.oauth_signup.heading")}</h1>
                <p class="mt-2 text-content-muted">{i18n.t("users.oauth_signup.subtitle")}</p>
            </div>
            <form id="oauth_signup_form" class="space-y-5" on:submit=on_submit>
                <ErrorSummary messages=form.messages />
                <div class="flex flex-col gap-2">
                    <Label attr:r#for="oauth_name">{name_label}</Label>
                    <Input attr:r#type="text" attr:id="oauth_name" attr:readonly=true attr:value=info.name.unwrap_or_default() />
                </div>
                <div class="flex flex-col gap-2">
                    <Label attr:r#for="oauth_email">{email_label}</Label>
                    <Input attr:r#type="email" attr:id="oauth_email" attr:readonly=true attr:value=info.email.unwrap_or_default() />
                </div>
                <div class="flex flex-col gap-2">
                    <Label attr:r#for="user_username">{username_label}</Label>
                    <Input
                        invalid=Signal::derive(move || has_error(form.fields, "username"))
                        value=username
                        attr:r#type="text"
                        attr:id="user_username"
                        attr:name="user[username]"
                        attr:required=true
                        attr:autocomplete="username"
                        attr:placeholder=i18n.t("helpers.placeholder.user.username")
                    />
                    <FieldError fields=form.fields name="username" />
                </div>
                <Button size=ButtonSize::Lg class="w-full sm:w-auto" attr:r#type="submit" attr:disabled=move || form.pending()>{submit_label}</Button>
            </form>
        </div>
    }
}
