//! 계정 폼(가입·비밀번호 재설정·확인 메일)이 함께 쓰는 제출 처리, 오류 표시, 입력 클래스.
//! 오류 요약은 예전 Rails `Components::Users::Form::ErrorMessages`(`#error_explanation`)와 같은 모양이다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::{self, FormError, Method};
use crate::app::ServerNavigate;
use crate::components::flash_messages::Flash;
use crate::components::icon::{EXCLAMATION_CIRCLE, Icon};
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::{FieldErrors, FormRedirect};

pub const INPUT: &str = "block shadow-sm rounded-md border border-input px-3 py-2 mt-2 w-full bg-app text-content placeholder:text-content-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app focus:border-transparent transition-colors duration-200";
/// `INPUT`의 오류판. 오류 테두리는 유지하되 포커스 링은 DESIGN.md 규칙(brand 2px + offset)을 따른다.
pub const INPUT_INVALID: &str = "block shadow-sm rounded-md border border-danger-text px-3 py-2 mt-2 w-full bg-app text-content placeholder:text-content-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app focus:border-danger-text transition-colors duration-200";
pub const LABEL: &str = "empty:hidden text-sm font-medium leading-none peer-disabled:cursor-not-allowed peer-disabled:opacity-70 peer-aria-disabled:cursor-not-allowed peer-aria-disabled:opacity-70 peer-aria-disabled:pointer-events-none";
/// `RubyUI::Button(variant: :primary, size: :lg)`에 Rails 화면의 class를 합친 결과(터치 영역 44px).
pub const SUBMIT: &str = "whitespace-nowrap items-center justify-center transition-colors disabled:pointer-events-none disabled:opacity-50 px-4 py-2 min-h-11 text-base shadow w-full sm:w-auto rounded-md bg-brand-solid hover:bg-brand-solid-hover text-brand-foreground inline-flex font-medium cursor-pointer focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";

/// 제출 본문. 파일이 든 폼만 multipart(`api::submit_multipart`)로 보낸다.
#[derive(Clone)]
enum Body {
    Json(serde_json::Value),
    Multipart(web_sys::FormData),
}

/// 폼 하나의 제출 상태. 성공하면 서버가 정한 이동처로 전체 페이지를 옮기고, 검증 실패는 `messages`·`fields`에 담고,
/// 횟수 제한(429)과 그 밖의 실패는 상단 알림으로 보인다.
#[derive(Clone, Copy)]
pub struct FormSubmit {
    action: Action<Body, Result<FormRedirect, FormError>>,
    /// 검증 실패(422) 응답이 올 때마다 참이 된다(다음 제출 시작에 거짓으로 돌아간다). 비밀번호 칸 비우기처럼 `messages`가 비어도 반응해야 할 때 쓴다.
    pub invalid: RwSignal<bool>,
    /// 404 응답이 오면 참이 된다(다음 제출 시작에 거짓으로 돌아간다). 서버 상태(세션)가 사라진 폼이 셸을 다시 받아 서버 판단을 따르게 할 때 쓴다.
    pub not_found: RwSignal<bool>,
    pub messages: RwSignal<Vec<String>>,
    pub fields: RwSignal<FieldErrors>,
}

impl FormSubmit {
    pub fn new(method: Method, path: &'static str) -> Self {
        let i18n = expect_context::<Arc<I18n>>();
        let config = expect_context::<Arc<Config>>();
        let flash = expect_context::<Flash>();
        let server = use_context::<ServerNavigate>();
        let invalid = RwSignal::new(false);
        let not_found = RwSignal::new(false);
        let messages = RwSignal::new(Vec::new());
        let fields = RwSignal::new(FieldErrors::new());
        let api_base = config.api_base.clone();
        let action = Action::new_local(move |body: &Body| {
            let (api_base, body) = (api_base.clone(), body.clone());
            async move {
                match body {
                    Body::Json(json) => api::submit_form(&api_base, method, path, &json).await,
                    Body::Multipart(form) => {
                        api::submit_multipart(&api_base, method, path, form).await
                    }
                }
            }
        });
        Effect::new(move |_| match action.value().get() {
            None => {}
            Some(Ok(done)) => {
                api::assign_location(api::local_redirect_target(&done.redirect_to), server)
            }
            Some(Err(FormError::Invalid {
                messages: m,
                fields: f,
            })) => {
                messages.set(m);
                invalid.set(true);
                fields.set(f);
            }
            Some(Err(FormError::RateLimited(message))) => flash.replace("alert", message),
            Some(Err(FormError::Failed(error))) => {
                not_found.set(matches!(error, api::ApiError::NotFound));
                flash.replace("alert", i18n.t("forms.failed"));
            }
        });
        Self {
            action,
            invalid,
            not_found,
            messages,
            fields,
        }
    }

    pub fn pending(&self) -> bool {
        self.action.pending().get() || matches!(self.action.value().get(), Some(Ok(_)))
    }

    /// 전송 중이거나 이미 성공해 이동 중이면 보내지 않는다(비활성 버튼을 건너뛴 Enter 제출 등).
    pub fn submit(&self, body: serde_json::Value) {
        self.dispatch(Body::Json(body));
    }

    /// `submit`과 같되 파일이 든 폼(`FormData`)을 multipart로 보낸다.
    pub fn submit_multipart(&self, form: web_sys::FormData) {
        self.dispatch(Body::Multipart(form));
    }

    fn dispatch(&self, body: Body) {
        if !self.action.pending().get_untracked()
            && !matches!(self.action.value().get_untracked(), Some(Ok(_)))
        {
            self.invalid.set(false);
            self.not_found.set(false);
            self.messages.set(Vec::new());
            self.fields.set(FieldErrors::new());
            self.action.dispatch(body);
        }
    }
}

/// 폼 위 오류 요약 상자. 메시지가 없으면 그리지 않는다.
#[component]
pub fn ErrorSummary(#[prop(into)] messages: Signal<Vec<String>>) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    move || {
        let items = messages.get();
        (!items.is_empty()).then(|| {
            let title = i18n.t_with("errors.messages.form_errors", &[("count", &items.len().to_string())]);
            view! {
                <div id="error_explanation" role="alert" class="mb-8 p-4 bg-danger-solid/10 border border-danger-solid/20 rounded-xl text-danger-text">
                    <h2 class="font-bold mb-2 flex items-center gap-2">
                        <Icon path=EXCLAMATION_CIRCLE class="w-[18px] h-[18px]" />
                        {title}
                    </h2>
                    <ul class="list-disc ml-6 space-y-1 text-sm">
                        {items.into_iter().map(|message| view! { <li>{message}</li> }).collect_view()}
                    </ul>
                </div>
            }
        })
    }
}

/// 서버가 이 필드에 오류를 내렸는가. 입력의 오류 클래스와 `aria-invalid`에 쓴다(반응형 클로저 안에서 부른다).
pub fn has_error(fields: RwSignal<FieldErrors>, name: &str) -> bool {
    fields.with(|f| f.get(name).is_some_and(|m| !m.is_empty()))
}

/// `aria-invalid` 속성값. 오류가 없으면 속성을 달지 않는다.
pub fn aria_invalid(fields: RwSignal<FieldErrors>, name: &str) -> Option<&'static str> {
    has_error(fields, name).then_some("true")
}

/// 입력 아래 필드 오류(`RubyUI::FormFieldError`). `FormFieldError`처럼 비면 숨긴다.
#[component]
pub fn FieldError(fields: RwSignal<FieldErrors>, name: &'static str) -> impl IntoView {
    move || {
        fields
            .with(|f| f.get(name).cloned())
            .unwrap_or_default()
            .into_iter()
            .map(|message| {
                view! { <p class="text-sm font-medium text-danger-text">{message}</p> }
            })
            .collect_view()
    }
}
