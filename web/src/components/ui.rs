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
