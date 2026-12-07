//! 가입 화면. 예전 Rails `Views::Users::New`(삭제됨)와 `Components::Users::Form`(계정 편집에서 계속 사용)의 구성·문구를 옮겼다.
//! Rails와 다른 점: 제출은 `/api/v1/auth/signup`이 받고, 오류가 있는 입력은 `aria-invalid`를 갖는다.
//! 검증에 실패하면 비밀번호 두 칸을 비운다(Rails `clean_up_passwords`와 같다).

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::Method;
use crate::components::form_errors::{
    ErrorSummary, FieldError, FormSubmit, LABEL, aria_invalid, has_error,
};
use crate::components::icon::{ARROW_LONG_RIGHT, Icon};
use crate::i18n::I18n;

/// `Components::Users::Form::InputStyling#input_classes`의 기본과 오류판(포커스 링은 DESIGN.md 규칙 적용).
const INPUT: &str = "block w-full bg-surface/50 border rounded-xl px-4 py-3 text-content placeholder:text-content-muted transition-all duration-200 border-input focus:border-brand/50 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";
const INPUT_INVALID: &str = "block w-full bg-surface/50 border rounded-xl px-4 py-3 text-content placeholder:text-content-muted transition-all duration-200 border-danger-text focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";
/// `Components::Users::Form::Actions`의 제출 버튼(`RubyUI::Button`에 Rails 화면의 class를 합친 결과, 터치 영역 44px).
const SUBMIT: &str = "group relative whitespace-nowrap flex items-center justify-center gap-2 transition-all disabled:pointer-events-none disabled:opacity-50 px-4 py-2 min-h-11 rounded-xl bg-brand-solid hover:bg-brand-solid-hover text-brand-foreground font-bold text-sm active:scale-95 shadow-lg shadow-brand/20 cursor-pointer focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";

/// 입력 하나와 그 아래 필드 오류. 오류가 있으면 오류 테두리와 `aria-invalid`를 갖는다.
#[component]
fn SignupField(
    form: FormSubmit,
    name: &'static str,
    kind: &'static str,
    #[prop(into)] label: String,
    autocomplete: &'static str,
    #[prop(optional)] required: bool,
    #[prop(optional, into)] placeholder: Option<String>,
    value: RwSignal<String>,
) -> impl IntoView {
    let id = format!("user_{name}");
    view! {
        <div class="flex flex-col gap-2">
            <label for=id.clone() class=LABEL>{label}</label>
            <input
                type=kind
                id=id
                name=format!("user[{name}]")
                required=required
                autocomplete=autocomplete
                placeholder=placeholder
                bind:value=value
                class=move || if has_error(form.fields, name) { INPUT_INVALID } else { INPUT }
                aria-invalid=move || aria_invalid(form.fields, name)
            />
            <FieldError fields=form.fields name=name />
        </div>
    }
}

#[component]
pub fn SignupPage() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let username = RwSignal::new(String::new());
    let email = RwSignal::new(String::new());
    let name = RwSignal::new(String::new());
    let password = RwSignal::new(String::new());
    let confirmation = RwSignal::new(String::new());
    let form = FormSubmit::new(Method::Post, "/auth/signup");
    Effect::new(move |_| {
        if !form.messages.with(Vec::is_empty) {
            password.set(String::new());
            confirmation.set(String::new());
        }
    });
    let on_submit = move |event: leptos::ev::SubmitEvent| {
        event.prevent_default();
        form.submit(serde_json::json!({ "user": {
            "username": username.get_untracked(),
            "email": email.get_untracked(),
            "name": name.get_untracked(),
            "password": password.get_untracked(),
            "password_confirmation": confirmation.get_untracked(),
        } }));
    };

    view! {
        <div class="max-w-2xl mx-auto py-12 px-4 sm:px-6">
            <div class="mb-2 px-1">
                <h1 class="scroll-m-20 text-3xl lg:text-4xl font-bold text-content tracking-tight">{i18n.t("users.new.heading")}</h1>
                <p class="mt-1 text-content-muted">{i18n.t("users.new.subtitle")}</p>
            </div>
            <form id="signup_form" class="contents" on:submit=on_submit>
                <div class="border text-content w-full max-w-2xl bg-app/40 border-border-subtle rounded-2xl overflow-hidden shadow-2xl my-6">
                    <div class="h-24 bg-linear-to-r from-surface to-surface-muted/50 border-b border-border-subtle"></div>
                    <div class="px-6 pb-8 sm:px-10 sm:pb-10 pt-0">
                        <div class="flex flex-col sm:flex-row items-center sm:items-end gap-6 -mt-12 mb-10">
                            <span class="flex h-24 w-24 shrink-0 items-center justify-center rounded-full bg-brand-solid text-brand-foreground text-3xl font-bold ring-4 ring-app shadow-xl">"U"</span>
                            <div class="text-center sm:text-left pb-1 flex-1">
                                <h2 class="text-3xl font-bold text-content tracking-tight">{i18n.t("users.form.sign_up_heading")}</h2>
                                <p class="text-content-muted font-medium text-lg mt-1">{i18n.t("users.form.new_beginning")}</p>
                            </div>
                        </div>
                        <ErrorSummary messages=form.messages />
                        <div class="space-y-8 pt-8 border-t border-border-subtle/60">
                            <SignupField form name="username" kind="text" label=i18n.t("activerecord.attributes.user.username") autocomplete="username" required=true placeholder=i18n.t("helpers.placeholder.user.username") value=username />
                            <SignupField form name="email" kind="email" label=i18n.t("activerecord.attributes.user.email") autocomplete="email" required=true value=email />
                            <SignupField form name="name" kind="text" label=i18n.t("users.form.optional_name_label") autocomplete="name" value=name />
                        </div>
                        <div class="space-y-8 pt-8">
                            <SignupField form name="password" kind="password" label=i18n.t("activerecord.attributes.user.password") autocomplete="new-password" required=true value=password />
                            <SignupField form name="password_confirmation" kind="password" label=i18n.t("activerecord.attributes.user.password_confirmation") autocomplete="new-password" required=true value=confirmation />
                        </div>
                        <div class="mt-10 pt-8 border-t border-border-subtle/60 flex items-center justify-end gap-3">
                            <button type="submit" class=SUBMIT disabled=move || form.pending()>
                                {i18n.t("users.form.sign_up_submit")}
                                <Icon path=ARROW_LONG_RIGHT class="w-5 h-5 transition-transform group-hover:translate-x-1" />
                            </button>
                        </div>
                    </div>
                </div>
            </form>
        </div>
    }
}
