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
use crate::components::ui::button::{Button, ButtonSize, ButtonVariant, button_class};
use crate::components::ui::input::{Input, Label};
use crate::config::Config;
use crate::i18n::I18n;

/// 폼 아래 링크의 모양. 모바일에서는 버튼처럼 너비를 채운다.
fn link_class(variant: ButtonVariant) -> String {
    format!("{} w-full sm:w-auto", button_class(variant, ButtonSize::Lg))
}

/// 가입·비밀번호 찾기·확인 메일 경로. 링크는 `rel="external"`로 전체 페이지를 다시 받는다. 서버 셸이 로그인 상태·재설정 토큰을 보고 리다이렉트하기 때문이다.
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
            let target = api::local_redirect_target(&login.redirect_to);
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
    let email_label = i18n.t("activerecord.attributes.user.email");
    let password_label = i18n.t("activerecord.attributes.user.password");
    let submit_label = i18n.t("sessions.new.submit");

    view! {
        <div class="space-y-6 max-w-6xl mx-auto">
            <h1 class="scroll-m-20 tracking-tight text-3xl lg:text-4xl font-bold">{i18n.t("sessions.new.title")}</h1>
            <div class="mb-6 flex flex-col gap-3 sm:flex-row">
                <OauthButtons />
            </div>
            <form id="login_form" class="contents" on:submit=on_submit>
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
                <div class="flex flex-col gap-2 my-5">
                    <Label attr:r#for="user_password">{password_label}</Label>
                    <Input
                        value=password
                        attr:r#type="password"
                        attr:id="user_password"
                        attr:name="user[password]"
                        attr:required=true
                        attr:autocomplete="current-password"
                        attr:placeholder=i18n.t("helpers.placeholder.user.password")
                        attr:maxlength="72"
                    />
                </div>
                <div class="col-span-6 flex flex-col gap-3 sm:flex-row sm:items-center sm:gap-4">
                    <Button size=ButtonSize::Lg class="w-full sm:w-auto" attr:r#type="submit" attr:disabled=move || submit.pending().get()>{submit_label}</Button>
                    <a href=SIGN_UP_PATH rel="external" class=link_class(ButtonVariant::Secondary)>
                        {i18n.t("sessions.new.sign_up")}
                    </a>
                    <a href=PASSWORD_PATH rel="external" class=link_class(ButtonVariant::Outline)>
                        {i18n.t("sessions.new.forgot_password")}
                    </a>
                    <Show when=move || unconfirmed.get()>
                        <a href=CONFIRMATION_PATH rel="external" class=link_class(ButtonVariant::Outline)>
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
