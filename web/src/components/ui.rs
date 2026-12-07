//! RubyUI에서 SPA가 쓰는 두 가지(`RubyUI::Badge` blue, `RubyUI::Separator`)의 같은 마크업.

use std::sync::Arc;

use leptos::prelude::*;

use crate::i18n::I18n;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BadgeSize {
    Sm,
    Md,
}

/// `RubyUI::Badge(variant: :blue)`.
#[component]
pub fn Badge(
    #[prop(default = BadgeSize::Md)] size: BadgeSize,
    #[prop(default = "")] class: &'static str,
    children: Children,
) -> impl IntoView {
    let size = match size {
        BadgeSize::Sm => "px-1.5 py-0.5 text-xs",
        BadgeSize::Md => "px-2 py-1 text-xs",
    };
    view! {
        <span class=format!(
            "inline-flex items-center rounded-md font-medium ring-1 ring-inset text-info-text bg-surface-elevated ring-info-solid/20 {size} {class}",
        )>{children()}</span>
    }
}

/// `RubyUI::Separator`(가로, 장식용). Rails의 `bg-border`는 `--semantic-border`(= `border-strong`)다.
#[component]
pub fn Separator(#[prop(default = "")] class: &'static str) -> impl IntoView {
    view! { <div role="none" class=format!("h-px w-full shrink-0 bg-border-strong {class}")></div> }
}

/// `Components::UserAvatar`와 같은 원형 아바타. 사진이 없거나 못 읽으면 머리글자를 보인다.
/// 이름은 이미지 alt나 숨긴 글자로 읽힌다.
#[component]
pub fn UserAvatar(
    name: String,
    src: Option<String>,
    #[prop(default = "size-8")] size: &'static str,
    /// 머리글자 크기. Rails 호출부마다 fallback_class가 다르다.
    #[prop(default = "text-sm")]
    text: &'static str,
) -> impl IntoView {
    let src = src.filter(|s| !s.is_empty());
    let failed = RwSignal::new(false);
    move || {
        match src.as_ref().filter(|_| !failed.get()) {
        Some(src) => view! {
            <img src=src.clone() alt=name.clone() class=format!("{size} shrink-0 rounded-full object-cover")
                on:error=move |_| failed.set(true) />
        }
        .into_any(),
        None => {
            let initial: String = name
                .chars()
                .next()
                .map(|c| c.to_uppercase().collect())
                .unwrap_or_default();
            view! {
                <span class=format!("flex {size} shrink-0 items-center justify-center rounded-full bg-surface {text} font-bold text-accent-text ring-1 ring-inset ring-border-muted")>
                    <span aria-hidden="true">{initial}</span>
                    <span class="sr-only">{name.clone()}</span>
                </span>
            }
            .into_any()
        }
    }
    }
}

/// 페이지 데이터를 기다리는 자리. 200ms 안에 응답이 오면 보이지 않고(`appear-delayed`), 늦으면 범용 스켈레톤을 보인다.
/// 문구는 낭독기에만 준다. 움직임 줄이기 설정에서는 막대가 깜빡이지 않는다(#1279).
/// `aria-busy`는 두지 않는다. 이 영역은 끝날 때 해제되지 않고 통째로 사라지므로, busy는 문구 낭독만 미루게 한다.
#[component]
pub fn LoadingStatus(#[prop(optional)] label: Option<String>) -> impl IntoView {
    let label = label.unwrap_or_else(|| expect_context::<Arc<I18n>>().t("loading"));
    let bar = "h-4 rounded-sm bg-surface-muted motion-safe:animate-pulse";
    view! {
        <div role="status" class="appear-delayed space-y-3 py-2">
            <span class="sr-only">{label}</span>
            <div aria-hidden="true" class=format!("{bar} w-3/4")></div>
            <div aria-hidden="true" class=format!("{bar} w-full")></div>
            <div aria-hidden="true" class=format!("{bar} w-5/6")></div>
            <div aria-hidden="true" class=format!("{bar} w-2/3")></div>
        </div>
    }
}
