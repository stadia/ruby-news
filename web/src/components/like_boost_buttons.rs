//! 좋아요·부스트 버튼(Rails `Components::Likes::Button`·`Components::Boosts::Button`과 같은 구성):
//! 아이콘(켜짐 solid / 꺼짐 outline) + 개수(0이면 생략) + sr-only 라벨. 목록 카드 푸터와 상세 메타 행이 쓴다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::{self, ApiError, Method};
use crate::components::icon::{
    ARROWS_RIGHT_LEFT, ARROWS_RIGHT_LEFT_SOLID, HEART, HEART_SOLID, Icon,
};
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::ReactionState;

/// 반응을 받는 대상. 기사와 글은 API 경로만 다르다.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ReactionTarget {
    Article(String),
    Post(String),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reaction {
    Like,
    Boost,
}

impl Reaction {
    pub fn path(self, target: &ReactionTarget) -> String {
        let suffix = match self {
            Self::Like => "/like",
            Self::Boost => "/boost",
        };
        match target {
            ReactionTarget::Article(slug) => api::article_path(slug, suffix),
            ReactionTarget::Post(slug) => api::post_path(slug, suffix),
        }
    }

    /// 켜져 있으면 지우고(DELETE), 꺼져 있으면 만든다(POST).
    pub fn method(active: bool) -> Method {
        if active { Method::Delete } else { Method::Post }
    }

    fn label_key(self) -> &'static str {
        match self {
            Self::Like => "show.like",
            Self::Boost => "show.boost",
        }
    }

    fn icon(self, active: bool) -> &'static str {
        match (self, active) {
            (Self::Like, true) => HEART_SOLID,
            (Self::Like, false) => HEART,
            (Self::Boost, true) => ARROWS_RIGHT_LEFT_SOLID,
            (Self::Boost, false) => ARROWS_RIGHT_LEFT,
        }
    }

    /// 켜지면 좋아요는 danger, 부스트는 success 글자색이다(Rails 버튼과 같다).
    fn class(self, active: bool) -> &'static str {
        match (self, active) {
            (Self::Like, true) => "text-danger-text",
            (Self::Like, false) => "text-content-muted hover:text-danger-text",
            (Self::Boost, true) => "text-success-text",
            (Self::Boost, false) => "text-content-muted hover:text-success-text",
        }
    }
}

/// 링크는 http(s)만 건다(`javascript:` 등 차단).
pub fn is_http_url(url: &str) -> bool {
    url.starts_with("https://") || url.starts_with("http://")
}

/// 0이면 숫자를 보이지 않는다.
pub fn visible_count(count: u32) -> Option<u32> {
    (count > 0).then_some(count)
}

// 보이는 모양은 Rails 버튼(p-0 텍스트 버튼)과 같게 두되, 누르는 영역은 44px(DESIGN.md §8)을 지킨다.
// md 이상에서는 음수 margin으로 레이아웃 높이를 Rails 버튼과 같게 둔다(아래 reaction_margin).
// 모바일은 행이 줄바꿈될 수 있어 44px 그대로 둔다. 겹치면 뒤 버튼이 앞 링크의 터치를 가로챈다.
const BUTTON: &str = "inline-flex min-h-11 min-w-11 items-center gap-1 text-sm transition-colors aria-disabled:opacity-60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";

/// Rails 버튼 높이: 개수가 보이면 글자 줄(20px), 아이콘만이면 16px. 44px에서 그만큼만 상쇄한다.
fn reaction_margin(count: u32) -> &'static str {
    if visible_count(count).is_some() {
        "md:-my-3"
    } else {
        "md:-my-3.5"
    }
}

#[component]
pub fn ReactionButton(
    reaction: Reaction,
    target: ReactionTarget,
    active: bool,
    count: u32,
    /// 401 밖의 실패를 Reactions의 상태 영역에 알린다.
    failed: RwSignal<bool>,
    /// 성공 응답을 받을 때마다 부른다(목록이 상태를 보관할 때 쓴다).
    #[prop(optional_no_strip)]
    on_change: Option<Callback<(Reaction, ReactionState)>>,
) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let active = RwSignal::new(active);
    let count = RwSignal::new(count);
    let api_base = config.api_base.clone();
    let toggle = Action::new_local(move |was_active: &bool| {
        let path = reaction.path(&target);
        let method = Reaction::method(*was_active);
        let api_base = api_base.clone();
        async move { api::send::<ReactionState>(method, &api_base, &path).await }
    });
    let login_url = config.login_url.clone();
    Effect::new(move |_| match toggle.value().get() {
        Some(Ok(state)) => {
            active.set(state.active);
            count.set(state.count);
            if let Some(on_change) = on_change {
                on_change.run((reaction, state));
            }
        }
        Some(Err(ApiError::Unauthorized)) => api::redirect_to_login(&login_url),
        Some(Err(_)) => failed.set(true),
        None => {}
    });

    view! {
        <button
            type="button"
            class=move || format!("{BUTTON} {} {}", reaction_margin(count.get()), reaction.class(active.get()))
            aria-pressed=move || active.get().to_string()
            // disabled는 키보드 포커스를 잃게 하므로 aria-disabled로 알리고 클릭만 무시한다.
            aria-disabled=move || toggle.pending().get().to_string()
            on:click=move |_| {
                if toggle.pending().get_untracked() {
                    return;
                }
                failed.set(false);
                toggle.dispatch(active.get_untracked());
            }
        >
            // aria-label 대신 sr-only를 써서 보이는 개수가 접근명에 포함되게 한다(WCAG 2.5.3).
            <span class="sr-only">{i18n.t(reaction.label_key())}</span>
            {move || {
                let on = active.get();
                view! { <Icon path=reaction.icon(on) solid=on /> }
            }}
            {move || visible_count(count.get()).map(|n| view! { <span class="tabular-nums">{n}</span> })}
        </button>
    }
}

/// 좋아요·부스트 버튼과 실패 알림. 부스트는 `config.features.federation`이 켜져 있을 때만 그린다. 부모의 flex 행 안에 그대로 놓인다.
#[component]
pub fn Reactions(
    target: ReactionTarget,
    liked: bool,
    likes_count: u32,
    boosted: bool,
    boosts_count: u32,
    #[prop(optional_no_strip)] on_change: Option<Callback<(Reaction, ReactionState)>>,
) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let federation = expect_context::<Arc<Config>>().features.federation;
    let failed = RwSignal::new(false);
    let failed_message = i18n.t("error.generic");
    view! {
        <ReactionButton reaction=Reaction::Like target=target.clone() active=liked count=likes_count failed on_change />
        {federation.then(|| view! { <ReactionButton reaction=Reaction::Boost target active=boosted count=boosts_count failed on_change /> })}
        // 상태 영역은 항상 DOM에 두어(비었을 때 sr-only) 알림이 읽히게 한다.
        <p role="status" class=move || if failed.get() { "basis-full text-sm text-danger-text" } else { "sr-only" }>
            {move || failed.get().then(|| failed_message.clone())}
        </p>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_reaction_paths() {
        let article = ReactionTarget::Article("a-b".into());
        let post = ReactionTarget::Post("a-b".into());
        assert_eq!(Reaction::Like.path(&article), "/articles/a-b/like");
        assert_eq!(Reaction::Boost.path(&article), "/articles/a-b/boost");
        assert_eq!(Reaction::Like.path(&post), "/posts/a-b/like");
        assert_eq!(Reaction::Boost.path(&post), "/posts/a-b/boost");
    }

    #[test]
    fn links_only_http_urls() {
        assert!(is_http_url("https://example.com/a"));
        assert!(is_http_url("http://example.com/a"));
        assert!(!is_http_url("javascript:alert(1)"));
        assert!(!is_http_url("/articles/a"));
    }

    #[test]
    fn toggles_between_create_and_delete() {
        assert_eq!(Reaction::method(false), Method::Post);
        assert_eq!(Reaction::method(true), Method::Delete);
    }

    #[test]
    fn hides_zero_count_and_switches_icon_by_state() {
        assert_eq!(visible_count(0), None);
        assert_eq!(visible_count(3), Some(3));
        assert_eq!(Reaction::Like.icon(true), HEART_SOLID);
        assert_eq!(Reaction::Like.icon(false), HEART);
        assert_eq!(Reaction::Boost.icon(true), ARROWS_RIGHT_LEFT_SOLID);
    }
}
