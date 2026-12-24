//! 검색 결과·프로필 탭 페이지 이동. 예전 Rails `Components::Pagination`(삭제됨, RubyUI Pagination)의 구조와 순서를 따른다.
//! 문구는 로케일로 옮겼고, 좁은 화면 이름(`sr-only`)·비활성(`aria-disabled`)·터치 영역은 Rails와 다르다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::encode_component;
use crate::components::icon::Icon;
use crate::i18n::I18n;

const CHEVRON_LEFT: &str = "M15.75 19.5 8.25 12l7.5-7.5";
const CHEVRON_RIGHT: &str = "m8.25 4.5 7.5 7.5-7.5 7.5";
const CHEVRON_DOUBLE_LEFT: &str = "m18.75 4.5-7.5 7.5 7.5 7.5m-6-15L5.25 12l7.5 7.5";
const CHEVRON_DOUBLE_RIGHT: &str = "m5.25 4.5 7.5 7.5-7.5 7.5m6-15 7.5 7.5-7.5 7.5";

// RubyUI::Button ghost/outline(md) 클래스. Rails 토큰(accent·background·ring)은 SPA 토큰으로 옮겼다.
// 터치 기기는 44px, 마우스(pointer: fine)는 높이 36px(Rails와 동일)·최소 폭 36px(640px 미만 좁은 창에서도 WCAG 2.5.8 충족).
// 640px 프로필의 세 자리 번호까지 한 줄에 들어가도록 sm에서는 px-2, md 이상에서 px-4를 쓴다.
const ITEM_BASE: &str = "whitespace-nowrap inline-flex items-center justify-center rounded-md font-medium transition-colors disabled:pointer-events-none disabled:opacity-50 focus-visible:outline-none focus-visible:ring-1 focus-visible:ring-brand aria-disabled:pointer-events-none aria-disabled:opacity-50 aria-disabled:cursor-not-allowed px-1 sm:px-2 md:px-4 py-2 h-9 text-sm min-h-11 min-w-11 pointer-fine:min-h-0 pointer-fine:min-w-9";
const GHOST: &str = "hover:bg-surface-hover hover:text-content";
const OUTLINE: &str =
    "border border-input bg-app shadow-sm hover:bg-surface-hover hover:text-content";

/// 예전 Rails `Components::Pagination#page_window`(삭제됨): 현재−1부터 3칸, 끝에 닿으면 앞으로 민다.
pub fn page_window(current: u32, last: u32) -> (u32, u32) {
    let start = current.saturating_sub(1).max(1);
    let end = start.saturating_add(2).min(last);
    (end.saturating_sub(2).max(1), end)
}

/// 검색 화면 링크의 앞부분(`source`는 붙이지 않는다).
pub fn search_href_base(search: &str) -> String {
    format!("/articles?search={}&", encode_component(search))
}

/// `href_base`는 `?`나 `&`로 끝난다.
pub fn page_href(href_base: &str, page: u32) -> String {
    format!("{href_base}page={page}")
}

/// `href`가 없으면 비활성 항목(포커스되지 않는 `a`)이다.
fn item(href: Option<String>, active: bool, extra: &str, children: AnyView) -> impl IntoView {
    let variant = if active { OUTLINE } else { GHOST };
    view! {
        <li>
            <a
                href=href.clone()
                aria-disabled=href.is_none().then_some("true")
                aria-current=active.then_some("page")
                class=format!("{ITEM_BASE} {variant} {extra}")
            >
                {children}
            </a>
        </li>
    }
}

fn ellipsis(label: String) -> impl IntoView {
    view! {
        <li>
            <span aria-hidden="true" class="flex h-9 w-4 sm:w-9 items-center justify-center">
                <svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" class="h-4 w-4">
                    <circle cx="12" cy="12" r="1"></circle>
                    <circle cx="19" cy="12" r="1"></circle>
                    <circle cx="5" cy="12" r="1"></circle>
                </svg>
                <span class="sr-only">{label}</span>
            </span>
        </li>
    }
}

#[component]
pub fn Pagination(href_base: String, page: u32, pages: u32) -> impl IntoView {
    if pages == 0 || (pages == 1 && page <= 1) {
        return ().into_any();
    }
    let i18n = expect_context::<Arc<I18n>>();
    let more = i18n.t("pagination.more_pages");
    let (start, end) = page_window(page, pages);
    let href = |target: u32| Some(page_href(&href_base, target));
    // 범위를 넘은 페이지에서도 이전은 마지막 페이지를 가리킨다.
    let prev = (page > 1).then(|| (page - 1).min(pages)).and_then(href);
    let next = (page < pages).then(|| page + 1).and_then(href);
    let numbers = (start..=end)
        .map(|n| item(href(n), n == page, "", view! { {n.to_string()} }.into_any()))
        .collect_view();
    view! {
        <div class="pagy mt-auto">
            <nav aria-label=i18n.t("pagination.aria_label") class="mx-auto flex w-full justify-center bg-surface rounded-xl p-2 md:p-3 border border-border-strong">
                // 프로필처럼 바깥 여백이 겹치는 320px 터치 화면에서도 44px 터치 영역을 유지하며 넘치지 않게 줄바꿈을 허용한다.
                <ul class="flex flex-row flex-wrap items-center justify-center gap-x-0.5 gap-y-1 sm:gap-1">
                    // TailwindMerge가 없어 맨 `hidden`은 ITEM_BASE의 `inline-flex`에 진다. `max-sm:`으로 숨긴다.
                    {item(href(1), false, "max-sm:hidden", view! { <Icon path=CHEVRON_DOUBLE_LEFT class="h-4 w-4 mr-1" />{i18n.t("pagination.first")} }.into_any())}
                    // Rails는 좁은 화면에서 글자를 display:none으로 숨겨 링크 이름이 사라진다. sr-only로 이름을 남긴다.
                    {item(prev, false, "", view! { <Icon path=CHEVRON_LEFT class="h-4 w-4 sm:mr-1" /><span class="sr-only sm:not-sr-only">{i18n.t("pagination.prev")}</span> }.into_any())}
                    {(start > 1).then(|| ellipsis(more.clone()))}
                    {numbers}
                    {(end < pages).then(|| ellipsis(more.clone()))}
                    {item(next, false, "", view! { <span class="sr-only sm:not-sr-only">{i18n.t("pagination.next")}</span><Icon path=CHEVRON_RIGHT class="h-4 w-4 sm:ml-1" /> }.into_any())}
                    {item(href(pages), false, "max-sm:hidden", view! { {i18n.t("pagination.last")}<Icon path=CHEVRON_DOUBLE_RIGHT class="h-4 w-4 ml-1" /> }.into_any())}
                </ul>
            </nav>
        </div>
    }
    .into_any()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn page_window_matches_rails() {
        assert_eq!(page_window(1, 10), (1, 3));
        assert_eq!(page_window(5, 10), (4, 6));
        assert_eq!(page_window(10, 10), (8, 10));
        assert_eq!(page_window(1, 2), (1, 2));
        assert_eq!(page_window(u32::MAX, u32::MAX), (u32::MAX - 2, u32::MAX));
    }

    #[test]
    fn page_href_encodes_search_without_source() {
        assert_eq!(
            page_href(&search_href_base("루비 3"), 2),
            "/articles?search=%EB%A3%A8%EB%B9%84%203&page=2"
        );
    }

    #[test]
    fn page_href_appends_page_to_the_profile_base() {
        assert_eq!(page_href("/@ruby/posts?", 3), "/@ruby/posts?page=3");
    }
}
