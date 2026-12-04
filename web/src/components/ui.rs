//! RubyUI에서 SPA가 쓰는 두 가지(`RubyUI::Badge` blue, `RubyUI::Separator`)의 같은 마크업.

use leptos::prelude::*;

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
