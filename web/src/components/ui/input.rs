//! 공용 입력과 라벨.

use leptos::either::Either;
use leptos::prelude::*;

/// 입력 모양. `<select>`처럼 `Input`을 쓸 수 없는 요소가 같은 모양을 낼 때 직접 부른다.
pub fn input_class(invalid: bool) -> String {
    let border = if invalid {
        "border-danger-text"
    } else {
        "border-input"
    };
    format!(
        "block w-full min-h-11 rounded-md border {border} bg-app px-3 py-2 text-content shadow-sm placeholder:text-content-muted transition-colors duration-200 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app"
    )
}

/// `invalid`면 오류 테두리와 `aria-invalid`를 함께 단다. `value`를 주면 양방향으로 묶고(`bind:`는 컴포넌트에 못 쓴다),
/// 주지 않으면 비제어 입력이다. `id`·`type`·`name` 등은 호출부가 `attr:`로 넘긴다.
#[component]
pub fn Input(
    #[prop(optional, into)] invalid: Signal<bool>,
    #[prop(optional)] value: Option<RwSignal<String>>,
) -> impl IntoView {
    let class = move || input_class(invalid.get());
    let aria_invalid = move || invalid.get().then_some("true");
    match value {
        Some(value) => {
            Either::Left(view! { <input class=class aria-invalid=aria_invalid bind:value=value /> })
        }
        None => Either::Right(view! { <input class=class aria-invalid=aria_invalid /> }),
    }
}

/// 입력 이름. 대상은 호출부가 `attr:for`로 넘긴다.
#[component]
pub fn Label(children: Children) -> impl IntoView {
    view! { <label class="text-sm font-medium leading-none">{children()}</label> }
}
