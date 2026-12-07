//! 비밀번호 변경 화면(`/account/password`, 로그인 전용). 예전 Rails `Views::Users::Password`와
//! `Components::Users::PwdForm`(삭제됨)의 구성·문구를 옮겼다.
//! Rails와 다른 점: 제출은 `PUT /api/v1/account/password`가 받고, 오류가 있는 입력은 `aria-invalid`를 갖는다.
//! 검증에 실패하면 세 칸을 모두 비운다(Rails `clean_up_passwords`와 같다).

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::{self, Method};
use crate::components::form_errors::{
    ErrorSummary, FieldError, FormSubmit, LABEL, aria_invalid, has_error,
};
use crate::components::icon::{ARROW_LONG_RIGHT, CHEVRON_LEFT, Icon};
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::{Account, AccountUser};

/// 계정 편집 화면 경로(Rails `edit_user_registration_path`).
const EDIT_PATH: &str = "/account/edit";

/// 예전 `PwdForm`의 `input_classes`(포커스 링은 DESIGN.md 규칙 적용).
pub(super) const INPUT: &str = "block w-full bg-surface/50 border rounded-xl px-4 py-3 text-content placeholder:text-content-muted transition-all duration-200 border-input focus:border-brand/50 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";
pub(super) const INPUT_INVALID: &str = "block w-full bg-surface/50 border rounded-xl px-4 py-3 text-content placeholder:text-content-muted transition-all duration-200 border-danger-text focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";
/// 버튼 공통(터치 영역 44px). 저장은 `RubyUI::Button`, 돌아가기는 `RubyUI::Link`에 Rails 화면의 class를 합친 결과다.
pub(super) const BUTTON: &str = "group relative whitespace-nowrap flex items-center justify-center gap-2 transition-all px-4 py-2 min-h-11 rounded-xl font-bold text-sm active:scale-95 shadow-lg cursor-pointer focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";
pub(super) const SAVE: &str = "disabled:pointer-events-none disabled:opacity-50 bg-brand-solid hover:bg-brand-solid-hover text-brand-foreground shadow-brand/20";
pub(super) const BACK: &str =
    "bg-surface hover:bg-surface-muted text-content border border-border-strong";

/// 아바타 이니셜: 이름, 없으면 이메일의 첫 글자(대문자), 둘 다 없으면 `U`.
pub(super) fn initial(user: Option<&AccountUser>) -> String {
    user.and_then(|u| {
        [u.name.as_deref(), u.email.as_deref()]
            .into_iter()
            .flatten()
            .find(|v| !v.is_empty())
    })
    .and_then(|v| v.chars().next())
    .map_or_else(|| "U".to_string(), |c| c.to_uppercase().collect())
}

#[component]
fn PasswordField(
    form: FormSubmit,
    name: &'static str,
    autocomplete: &'static str,
    #[prop(into)] label: String,
    value: RwSignal<String>,
) -> impl IntoView {
    let id = format!("user_{name}");
    view! {
        <div class="flex flex-col gap-2">
            <label for=id.clone() class=LABEL>{label}</label>
            <input
                type="password"
                id=id
                name=format!("user[{name}]")
                required=true
                autocomplete=autocomplete
                bind:value=value
                class=move || if has_error(form.fields, name) { INPUT_INVALID } else { INPUT }
                aria-invalid=move || aria_invalid(form.fields, name)
            />
            <FieldError fields=form.fields name=name />
        </div>
    }
}

#[component]
pub fn AccountPasswordPage() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let config = expect_context::<Arc<Config>>();
    // 로그인 전용 셸이라 비로그인은 오지 않는다. 계정 조회가 실패하면 이니셜·이메일만 비운다.
    let api_base = config.api_base.clone();
    let account = LocalResource::new(move || {
        let api_base = api_base.clone();
        async move { api::get::<Account>(&api_base, "/account").await.ok() }
    });
    let user = Memo::new(move |_| account.get().flatten().map(|account| account.user));
    let current = RwSignal::new(String::new());
    let password = RwSignal::new(String::new());
    let confirmation = RwSignal::new(String::new());
    let form = FormSubmit::new(Method::Put, "/account/password");
    Effect::new(move |_| {
        if form.invalid.get() {
            current.set(String::new());
            password.set(String::new());
            confirmation.set(String::new());
        }
    });
    let on_submit = move |event: leptos::ev::SubmitEvent| {
        event.prevent_default();
        form.submit(serde_json::json!({ "user": {
            "current_password": current.get_untracked(),
            "password": password.get_untracked(),
            "password_confirmation": confirmation.get_untracked(),
        } }));
    };

    view! {
        <div class="max-w-2xl mx-auto py-12 px-4 sm:px-6">
            <div class="mb-2 px-1">
                <h1 class="scroll-m-20 text-3xl lg:text-4xl font-bold text-content tracking-tight">{i18n.t("users.password.heading")}</h1>
                <p class="mt-1 text-content-muted">{i18n.t("users.password.subtitle")}</p>
            </div>
            <form id="account_password_form" class="contents" on:submit=on_submit>
                <div class="border text-content w-full max-w-2xl bg-app/40 border-border-subtle rounded-2xl overflow-hidden shadow-2xl my-6">
                    <div class="h-24 bg-linear-to-r from-surface to-surface-muted/50 border-b border-border-subtle"></div>
                    <div class="px-6 pb-8 sm:px-10 sm:pb-10 pt-0">
                        <div class="flex flex-col sm:flex-row items-center sm:items-end gap-6 -mt-12 mb-10">
                            <span class="flex h-24 w-24 shrink-0 items-center justify-center rounded-full bg-brand-solid text-brand-foreground text-3xl font-bold ring-4 ring-app shadow-xl">
                                {move || initial(user.get().as_ref())}
                            </span>
                            <div class="text-center sm:text-left pb-1 flex-1">
                                <p class="text-content-muted font-medium text-lg mt-1">
                                    {move || user.get().and_then(|u| u.email).unwrap_or_default()}
                                </p>
                            </div>
                        </div>
                        <ErrorSummary messages=form.messages />
                        <div class="space-y-8 pt-8 border-t border-border-subtle/60">
                            <PasswordField form name="current_password" autocomplete="current-password" label=i18n.t("activerecord.attributes.user.current_password") value=current />
                            <PasswordField form name="password" autocomplete="new-password" label=i18n.t("activerecord.attributes.user.password") value=password />
                            <PasswordField form name="password_confirmation" autocomplete="new-password" label=i18n.t("activerecord.attributes.user.password_confirmation") value=confirmation />
                        </div>
                        <div class="mt-10 pt-8 border-t border-border-subtle/60 flex items-center justify-end gap-3">
                            <a href=EDIT_PATH class=format!("{BUTTON} {BACK}")>
                                <Icon path=CHEVRON_LEFT class="w-4 h-4" />
                                {i18n.t("users.password_form.back")}
                            </a>
                            <button type="submit" class=format!("{BUTTON} {SAVE}") disabled=move || form.pending()>
                                {i18n.t("users.password_form.save")}
                                <Icon path=ARROW_LONG_RIGHT class="w-5 h-5 transition-transform group-hover:translate-x-1" />
                            </button>
                        </div>
                    </div>
                </div>
            </form>
        </div>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn user(name: Option<&str>, email: Option<&str>) -> AccountUser {
        AccountUser {
            username: "john".into(),
            email: email.map(Into::into),
            name: name.map(Into::into),
            locale: None,
            avatar_url: None,
        }
    }

    #[test]
    fn initial_prefers_name_then_email_then_u() {
        assert_eq!(initial(Some(&user(Some("존 도"), Some("a@b.c")))), "존");
        assert_eq!(initial(Some(&user(Some(""), Some("alice@b.c")))), "A");
        assert_eq!(initial(Some(&user(None, None))), "U");
        assert_eq!(initial(None), "U");
    }
}
