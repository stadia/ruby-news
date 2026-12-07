//! 로그인 화면. 예전 Rails `Views::Sessions::New`(지금은 삭제됨)의 구성·순서·문구를 옮겼다.
//! Rails와 다른 점: 버튼·링크는 터치 영역 기준(44px)에 맞춰 min-h-11, 라벨은 입력의 id를 가리킨다.
//! 성공하면 서버가 정한 `redirect_to`로 전체 페이지를 이동해 새 셸이 로그인 상태를 읽게 한다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_query_map;

use crate::api::{self, LoginError};
use crate::app::ServerNavigate;
use crate::components::flash_messages::Flash;
use crate::components::oauth_buttons::OauthButtons;
use crate::config::Config;
use crate::i18n::I18n;

const INPUT: &str = "block shadow-sm rounded-md border border-input px-3 py-2 mt-2 w-full bg-app text-content placeholder:text-content-muted focus:outline-none focus:ring-2 focus:ring-brand focus:border-transparent transition-colors duration-200";
const LABEL: &str = "empty:hidden text-sm font-medium leading-none peer-disabled:cursor-not-allowed peer-disabled:opacity-70 peer-aria-disabled:cursor-not-allowed peer-aria-disabled:opacity-70 peer-aria-disabled:pointer-events-none";
// RubyUI::Button/Link(size: :lg)에 Rails 화면의 class를 합친 결과. focus-visible 링은 SPA 토큰(ring-brand)으로 옮겼다.
const BUTTON_BASE: &str = "whitespace-nowrap inline-flex items-center justify-center transition-colors disabled:pointer-events-none disabled:opacity-50 focus-visible:outline-none focus-visible:ring-1 focus-visible:ring-brand aria-disabled:pointer-events-none aria-disabled:opacity-50 aria-disabled:cursor-not-allowed px-4 py-2 min-h-11 text-base";
const SUBMIT: &str = "shadow w-full sm:w-auto rounded-md bg-brand-solid hover:bg-brand-solid-hover text-brand-foreground font-medium cursor-pointer focus:outline-none focus:ring-2 focus:ring-brand focus:ring-offset-2 focus:ring-offset-app";
const SIGN_UP: &str = "shadow w-full sm:w-auto text-center rounded-md bg-surface-muted hover:bg-surface-hover text-content font-medium cursor-pointer focus:outline-none focus:ring-2 focus:ring-brand focus:ring-offset-2 focus:ring-offset-app";
const SECONDARY: &str = "border w-full sm:w-auto text-center rounded-md border-border-muted bg-transparent shadow-none text-content-secondary hover:bg-surface-hover hover:text-content font-medium cursor-pointer focus:outline-none focus:ring-2 focus:ring-brand focus:ring-offset-2 focus:ring-offset-app";

/// 아직 Rails 화면인 계정 경로.
const SIGN_UP_PATH: &str = "/account/signup";
const PASSWORD_PATH: &str = "/passwords/new";
const CONFIRMATION_PATH: &str = "/confirmation/new";

/// 실패 알림 문구와 확인 메일 재전송 링크를 보일지 여부.
fn failure_notice(error: LoginError, t: impl Fn(&str) -> String) -> (String, bool) {
    match error {
        LoginError::Rejected(reason) if reason == "unconfirmed" => {
            (t("devise.failure.unconfirmed"), true)
        }
        LoginError::Rejected(_) => (t("devise.failure.invalid"), false),
        LoginError::RateLimited(message) => (message, false),
        LoginError::Failed(_) => (t("sessions.new.failed"), false),
    }
}

#[component]
pub fn LoginPage() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let config = expect_context::<Arc<Config>>();
    let flash = expect_context::<Flash>();
    let server = use_context::<ServerNavigate>();
    let query = use_query_map();
    let email = RwSignal::new(query.with_untracked(|q| q.get("email").unwrap_or_default()));
    let password = RwSignal::new(String::new());
    let unconfirmed = RwSignal::new(flash.has_alert(&i18n.t("devise.failure.unconfirmed")));

    let api_base = config.api_base.clone();
    let submit = Action::new_local(move |(email, password): &(String, String)| {
        let api_base = api_base.clone();
        let (email, password) = (email.clone(), password.clone());
        async move { api::login(&api_base, &email, &password).await }
    });
    let done_i18n = i18n.clone();
    Effect::new(move |_| match submit.value().get() {
        None => {}
        Some(Ok(login)) => {
            let target = if login.redirect_to.starts_with('/')
                && !login.redirect_to.starts_with("//")
                && !login.redirect_to.contains('\\')
            {
                login.redirect_to.as_str()
            } else {
                "/"
            };
            api::assign_location(target, server);
        }
        Some(Err(error)) => {
            let (message, resend) = failure_notice(error, |key| done_i18n.t(key));
            unconfirmed.set(resend);
            flash.replace("alert", message);
        }
    });

    let on_submit = move |event: leptos::ev::SubmitEvent| {
        event.prevent_default();
        if !submit.pending().get_untracked() {
            submit.dispatch((email.get_untracked(), password.get_untracked()));
        }
    };
    let resend_label = i18n.t("sessions.new.resend_confirmation");

    view! {
        <div class="space-y-6 max-w-6xl mx-auto">
            <h1 class="scroll-m-20 tracking-tight text-3xl lg:text-4xl font-bold">{i18n.t("sessions.new.title")}</h1>
            <div class="mb-6 flex flex-col gap-3 sm:flex-row">
                <OauthButtons />
            </div>
            <form id="login_form" class="contents" on:submit=on_submit>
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
                <div class="flex flex-col gap-2 my-5">
                    <label for="user_password" class=LABEL>{i18n.t("activerecord.attributes.user.password")}</label>
                    <input
                        type="password"
                        id="user_password"
                        name="user[password]"
                        required=true
                        autocomplete="current-password"
                        placeholder=i18n.t("helpers.placeholder.user.password")
                        maxlength="72"
                        bind:value=password
                        class=INPUT
                    />
                </div>
                <div class="col-span-6 flex flex-col gap-3 sm:flex-row sm:items-center sm:gap-4">
                    <button type="submit" class=format!("{BUTTON_BASE} {SUBMIT}") disabled=move || submit.pending().get()>
                        {i18n.t("sessions.new.submit")}
                    </button>
                    <a href=SIGN_UP_PATH rel="external" class=format!("{BUTTON_BASE} {SIGN_UP}")>
                        {i18n.t("sessions.new.sign_up")}
                    </a>
                    <a href=PASSWORD_PATH rel="external" class=format!("{BUTTON_BASE} {SECONDARY}")>
                        {i18n.t("sessions.new.forgot_password")}
                    </a>
                    <Show when=move || unconfirmed.get()>
                        <a href=CONFIRMATION_PATH rel="external" class=format!("{BUTTON_BASE} {SECONDARY}")>
                            {resend_label.clone()}
                        </a>
                    </Show>
                </div>
            </form>
        </div>
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::ApiError;

    fn notice(error: LoginError) -> (String, bool) {
        failure_notice(error, |key| key.to_string())
    }

    #[test]
    fn picks_the_notice_for_each_failure() {
        assert_eq!(
            notice(LoginError::Rejected("unconfirmed".into())),
            ("devise.failure.unconfirmed".into(), true)
        );
        for reason in ["invalid", "locked", "unauthenticated"] {
            assert_eq!(
                notice(LoginError::Rejected(reason.into())),
                ("devise.failure.invalid".into(), false),
                "{reason}"
            );
        }
        assert_eq!(
            notice(LoginError::RateLimited("잠시 후".into())),
            ("잠시 후".into(), false)
        );
        assert_eq!(
            notice(LoginError::Failed(ApiError::Network("x".into()))),
            ("sessions.new.failed".into(), false)
        );
    }
}
