//! 공용 버튼. 버튼 모양의 링크(`<a>`)는 같은 클래스를 `button_class`로 쓴다.

use leptos::prelude::*;

/// 터치 영역 44px와 포커스 링(brand 2px + offset)은 DESIGN.md §8·§9 기준이다.
const BASE: &str = "inline-flex min-h-11 items-center justify-center gap-2 whitespace-nowrap rounded-md px-4 py-2 font-medium shadow transition-colors cursor-pointer disabled:pointer-events-none disabled:opacity-50 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ButtonVariant {
    Primary,
    Secondary,
    Outline,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ButtonSize {
    Md,
    Lg,
}

pub fn button_class(variant: ButtonVariant, size: ButtonSize) -> String {
    let variant = match variant {
        ButtonVariant::Primary => "bg-brand-solid text-brand-foreground hover:bg-brand-solid-hover",
        ButtonVariant::Secondary => "bg-surface-muted text-content hover:bg-surface-hover",
        ButtonVariant::Outline => {
            "border border-border-strong bg-surface text-content hover:bg-surface-muted"
        }
    };
    let size = match size {
        ButtonSize::Md => "text-sm",
        ButtonSize::Lg => "text-base",
    };
    format!("{BASE} {variant} {size}")
}

/// `type`·`disabled`·`aria-*`·이벤트는 호출부가 `attr:`·`on:`으로 넘긴다. `class`에는 너비 같은 배치 클래스만 준다.
#[component]
pub fn Button(
    #[prop(default = ButtonVariant::Primary)] variant: ButtonVariant,
    #[prop(default = ButtonSize::Md)] size: ButtonSize,
    #[prop(default = "")] class: &'static str,
    children: Children,
) -> impl IntoView {
    view! { <button class=format!("{} {class}", button_class(variant, size))>{children()}</button> }
}
