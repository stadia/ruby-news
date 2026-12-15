//! 계정 편집 화면(`/account/edit`, 로그인 전용). 예전 Rails `Views::Users::Edit`와
//! `Components::Users::Form`(+`Form::*`, 삭제됨)의 구성·문구를 옮겼다.
//! Rails와 다른 점: 제출은 `PATCH /api/v1/account`(multipart + `X-CSRF-Token`)가 받고, 오류가 있는 입력은 `aria-invalid`를 갖는다.
//! 이메일을 바꿀 때는 현재 비밀번호 칸도 채워야 한다(서버가 검사한다, #1298).
//! 입력은 비제어(uncontrolled)다. 계정을 불러온 뒤 한 번만 그리고 `FormData::new_with_form`으로 읽으므로, 검증에 실패해도 입력값과 고른 파일이 남는다.

use std::sync::Arc;

use leptos::prelude::*;

use super::account_password::{BACK, BUTTON, INPUT, INPUT_INVALID, SAVE, initial};
use crate::api::{self, Method};
use crate::components::form_errors::{
    ErrorSummary, FieldError, FormSubmit, LABEL, aria_invalid, has_error,
};
use crate::components::icon::{ARROW_LONG_RIGHT, CHEVRON_LEFT, Icon, KEY};
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::Account;

const PASSWORD_PATH: &str = "/account/password";
const BLOG_PATH: &str = "/account/blog";
/// 파일 선택창의 아바타 형식 필터(Rails `accept`와 같다).
const AVATAR_ACCEPT: &str = "image/png,image/jpeg,image/webp,image/gif";

/// 한 칸: 라벨 → 입력(`children`) → 필드 오류. 입력의 오류 클래스는 호출부가 `has_error`로 정한다.
#[component]
fn Field(
    form: FormSubmit,
    name: &'static str,
    #[prop(into)] label: String,
    children: Children,
) -> impl IntoView {
    view! {
        <div class="flex flex-col gap-2">
            <label for=format!("user_{name}") class=LABEL>{label}</label>
            {children()}
            <FieldError fields=form.fields name=name />
        </div>
    }
}

#[component]
fn EditForm(account: Account) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let form = FormSubmit::new(Method::Patch, "/account");
    let current_password_input = NodeRef::<leptos::html::Input>::new();
    Effect::new(move |_| {
        if form.invalid.get()
            && let Some(input) = current_password_input.get()
        {
            input.set_value("");
        }
    });
    let Account { user, links } = account;
    let class = move |name: &'static str| {
        move || {
            if has_error(form.fields, name) {
                INPUT_INVALID
            } else {
                INPUT
            }
        }
    };
    let on_submit = move |event: leptos::ev::SubmitEvent| {
        event.prevent_default();
        if let Ok(data) =
            web_sys::FormData::new_with_form(&event_target::<web_sys::HtmlFormElement>(&event))
        {
            form.submit_multipart(data);
        }
    };
    let alt = [
        user.name.as_deref(),
        Some(user.username.as_str()),
        user.email.as_deref(),
    ]
    .into_iter()
    .flatten()
    .find(|v| !v.is_empty())
    .map_or_else(|| i18n.t("users.form.avatar_alt_default"), str::to_string);
    let (avatar_hint, remove_label, current_password_hint) = (
        i18n.t("users.form.avatar_hint"),
        i18n.t("users.form.remove_avatar"),
        i18n.t("users.form.current_password_hint"),
    );
    let initial = initial(Some(&user));
    let locale = user.locale.clone().unwrap_or_default();
    let locale_options = [("", i18n.t("users.form.locale_auto"))]
        .into_iter()
        .chain(["ko", "ja", "en"].map(|l| (l, i18n.t(&format!("users.form.locale_options.{l}")))))
        .map(|(value, label)| view! { <option value=value selected=value == locale>{label}</option> })
        .collect_view();

    view! {
        <form id="account_edit_form" class="contents" on:submit=on_submit>
            <div class="border text-content w-full max-w-2xl bg-app/40 border-border-subtle rounded-2xl overflow-hidden shadow-2xl my-6">
                <div class="h-24 bg-linear-to-r from-surface to-surface-muted/50 border-b border-border-subtle"></div>
                <div class="px-6 pb-8 sm:px-10 sm:pb-10 pt-0">
                    <div class="flex flex-col sm:flex-row items-center sm:items-end gap-6 -mt-12 mb-10">
                        {match user.avatar_url.clone() {
                            Some(src) => view! {
                                <img src=src alt=alt class="h-24 w-24 shrink-0 rounded-full object-cover bg-app ring-4 ring-app shadow-xl" />
                            }.into_any(),
                            None => view! {
                                <span class="flex h-24 w-24 shrink-0 items-center justify-center rounded-full bg-brand-solid text-brand-foreground text-3xl font-bold ring-4 ring-app shadow-xl">{initial}</span>
                            }.into_any(),
                        }}
                        <div class="text-center sm:text-left pb-1 flex-1">
                            <h2 class="text-3xl font-bold text-content tracking-tight">{i18n.t("users.form.edit_heading")}</h2>
                            <p class="text-content-muted font-medium text-lg mt-1">{user.email.clone().unwrap_or_default()}</p>
                        </div>
                    </div>
                    <ErrorSummary messages=form.messages />
                    <div class="space-y-8 pt-8 border-t border-border-subtle/60">
                        <Field form name="avatar" label=i18n.t("activerecord.attributes.user.avatar")>
                            <p class="mb-1 text-sm text-content-muted">{avatar_hint}</p>
                            <input
                                type="file"
                                id="user_avatar"
                                name="user[avatar]"
                                accept=AVATAR_ACCEPT
                                class=class("avatar")
                                aria-invalid=move || aria_invalid(form.fields, "avatar")
                            />
                            {user.avatar_url.is_some().then(|| view! {
                                <label for="user_remove_avatar" class="mt-2 inline-flex min-h-11 items-center gap-3 text-sm text-content-secondary cursor-pointer">
                                    <input
                                        type="checkbox"
                                        id="user_remove_avatar"
                                        name="user[remove_avatar]"
                                        value="1"
                                        class="h-5 w-5 shrink-0 rounded border-input accent-brand-solid cursor-pointer focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app"
                                    />
                                    <span>{remove_label}</span>
                                </label>
                            })}
                        </Field>
                        <Field form name="name" label=i18n.t("activerecord.attributes.user.name")>
                            <input
                                type="text"
                                id="user_name"
                                name="user[name]"
                                autocomplete="name"
                                value=user.name.clone().unwrap_or_default()
                                class=class("name")
                                aria-invalid=move || aria_invalid(form.fields, "name")
                            />
                        </Field>
                        <Field form name="email" label=i18n.t("activerecord.attributes.user.email")>
                            <input
                                type="email"
                                id="user_email"
                                name="user[email]"
                                autocomplete="email"
                                value=user.email.clone().unwrap_or_default()
                                class=class("email")
                                aria-invalid=move || aria_invalid(form.fields, "email")
                            />
                        </Field>
                        <Field form name="current_password" label=i18n.t("activerecord.attributes.user.current_password")>
                            <p id="user_current_password_hint" class="mb-1 text-sm text-content-muted">{current_password_hint}</p>
                            <input
                                type="password"
                                id="user_current_password"
                                name="user[current_password]"
                                node_ref=current_password_input
                                autocomplete="current-password"
                                aria-describedby="user_current_password_hint"
                                class=class("current_password")
                                aria-invalid=move || aria_invalid(form.fields, "current_password")
                            />
                        </Field>
                        <Field form name="locale" label=i18n.t("activerecord.attributes.user.locale")>
                            <select
                                id="user_locale"
                                name="user[locale]"
                                class=class("locale")
                                aria-invalid=move || aria_invalid(form.fields, "locale")
                            >
                                {locale_options}
                            </select>
                        </Field>
                    </div>
                    <div class="mt-10 pt-8 border-t border-border-subtle/60 flex flex-wrap items-center justify-end gap-3">
                        <a href=PASSWORD_PATH class=format!("{BUTTON} {BACK}")>
                            <Icon path=KEY class="w-4 h-4" />
                            {i18n.t("users.form.change_password")}
                        </a>
                        <a href=links.profile class=format!("{BUTTON} {BACK}")>
                            <Icon path=CHEVRON_LEFT class="w-4 h-4" />
                            {i18n.t("users.form.back")}
                        </a>
                        <button type="submit" class=format!("{BUTTON} {SAVE}") disabled=move || form.pending()>
                            {i18n.t("users.form.save_changes")}
                            <Icon path=ARROW_LONG_RIGHT class="w-5 h-5 transition-transform group-hover:translate-x-1" />
                        </button>
                    </div>
                </div>
            </div>
        </form>
    }
}

#[component]
pub fn AccountEditPage() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let config = expect_context::<Arc<Config>>();
    let api_base = config.api_base.clone();
    let account = LocalResource::new(move || {
        let api_base = api_base.clone();
        async move { api::get::<Account>(&api_base, "/account").await.ok() }
    });
    let failed = i18n.t("forms.failed");

    view! {
        <div class="max-w-2xl mx-auto py-12 px-4 sm:px-6">
            <div class="mb-2 px-1">
                <h1 class="scroll-m-20 text-3xl lg:text-4xl font-bold text-content tracking-tight">{i18n.t("users.edit.heading")}</h1>
                <p class="mt-1 text-content-muted">{i18n.t("users.edit.subtitle")}</p>
            </div>
            // 불러오기 전에는 폼을 그리지 않는다. 실패하면 빈 폼 대신 오류만 보여 빈 값으로 저장하지 못하게 한다.
            {move || {
                account.get().map(|loaded| match loaded {
                    Some(account) => view! { <EditForm account=account /> }.into_any(),
                    None => view! { <p role="alert" class="my-6 text-danger-text">{failed.clone()}</p> }.into_any(),
                })
            }}
            {config.features.blog.then(|| view! {
                <div class="mt-6 px-1">
                    <a href=BLOG_PATH class="inline-flex min-h-11 items-center text-sm font-medium text-accent-text hover:underline">{i18n.t("users.edit.blog_link")}</a>
                </div>
            })}
        </div>
    }
}
