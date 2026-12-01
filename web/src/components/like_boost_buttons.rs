//! 기사 상세 행동 버튼(DESIGN.md §4 Article Actions): 원문 보기(Primary)와 좋아요·부스트(Secondary).

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::{self, ApiError, Method, encode_component};
use crate::components::icon::{ARROW_PATH, ARROW_TOP_RIGHT, HEART, Icon};
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::ReactionState;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reaction {
    Like,
    Boost,
}

impl Reaction {
    pub fn path(self, slug: &str) -> String {
        let segment = match self {
            Self::Like => "like",
            Self::Boost => "boost",
        };
        format!("/articles/{}/{segment}", encode_component(slug))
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

    fn icon(self) -> &'static str {
        match self {
            Self::Like => HEART,
            Self::Boost => ARROW_PATH,
        }
    }
}

const PILL: &str = "inline-flex min-h-11 items-center gap-2 rounded-full px-4 py-2 text-sm font-medium transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";

#[component]
pub fn ReactionButton(reaction: Reaction, slug: String, active: bool, count: u32) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let active = RwSignal::new(active);
    let count = RwSignal::new(count);
    let api_base = config.api_base.clone();
    let toggle = Action::new_local(move |was_active: &bool| {
        let path = reaction.path(&slug);
        let method = Reaction::method(*was_active);
        let api_base = api_base.clone();
        async move { api::send::<ReactionState>(method, &api_base, &path).await }
    });
    let login_url = config.login_url.clone();
    Effect::new(move |_| match toggle.value().get() {
        Some(Ok(state)) => {
            active.set(state.active);
            count.set(state.count);
        }
        Some(Err(ApiError::Unauthorized)) => api::redirect_to_login(&login_url),
        _ => {}
    });

    view! {
        <button
            type="button"
            class=format!("{PILL} bg-surface-muted text-content-secondary hover:bg-surface")
            aria-pressed=move || active.get().to_string()
            disabled=move || toggle.pending().get()
            on:click=move |_| {
                toggle.dispatch(active.get_untracked());
            }
        >
            <Icon path=reaction.icon() />
            {i18n.t(reaction.label_key())}
            <span class="tabular-nums">{move || count.get()}</span>
        </button>
    }
}

#[component]
pub fn ArticleActions(
    slug: String,
    original_url: Option<String>,
    liked: bool,
    likes_count: u32,
    boosted: bool,
    boosts_count: u32,
) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    view! {
        <div class="flex flex-wrap items-center gap-2">
            {original_url
                .map(|url| {
                    view! {
                        <a
                            href=url
                            target="_blank"
                            rel="external noopener"
                            class=format!("{PILL} bg-brand-solid text-brand-foreground hover:bg-brand-solid-hover")
                        >
                            {i18n.t("show.read_original")}
                            <Icon path=ARROW_TOP_RIGHT />
                        </a>
                    }
                })}
            <ReactionButton reaction=Reaction::Like slug=slug.clone() active=liked count=likes_count />
            <ReactionButton reaction=Reaction::Boost slug active=boosted count=boosts_count />
        </div>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_reaction_paths() {
        assert_eq!(Reaction::Like.path("a-b"), "/articles/a-b/like");
        assert_eq!(Reaction::Boost.path("a-b"), "/articles/a-b/boost");
    }

    #[test]
    fn toggles_between_create_and_delete() {
        assert_eq!(Reaction::method(false), Method::Post);
        assert_eq!(Reaction::method(true), Method::Delete);
    }
}
