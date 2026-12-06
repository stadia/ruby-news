//! 팔로워·팔로잉 한 줄:
//! 아바타 → 이름(로컬이면 프로필 링크)·handle → 동작. 팔로워 탭은 대기 행에만 수락·거절,
//! 팔로잉 탭은 상태 배지(요청 중·팔로잉)와 언팔로우. 거절·언팔로우는 확인 없이 바로 실행한다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::{self, ApiError, Method, accept_following_path, following_path};
use crate::components::flash_messages::Flash;
use crate::components::ui::UserAvatar;
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::{FollowDirection, FollowItem, FollowStatus, FollowingResponse};

/// 동작이 끝난 뒤 목록이 반영할 변화.
#[derive(Clone, Debug, PartialEq)]
pub enum FollowRowChange {
    /// 수락됨. 서버가 돌려준 행으로 바꾼다.
    Accepted(FollowItem),
    /// 거절·언팔로우됐거나 이미 처리된 행(id).
    Removed(String),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum FollowAction {
    Accept,
    Remove,
}

// 버튼 최소 44×44px 누름 영역(DESIGN.md §8)과 요청 중 표시.
const BUTTON: &str = "inline-flex min-h-11 min-w-11 items-center justify-center px-3 py-1 text-xs font-medium rounded-lg transition-colors cursor-pointer aria-disabled:opacity-60 aria-disabled:cursor-default focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";
const ACCEPT: &str = "bg-brand-solid hover:bg-brand-solid-hover text-brand-foreground";
const REJECT: &str = "bg-surface-muted hover:bg-surface text-content-secondary";
const UNFOLLOW: &str =
    "bg-surface-muted hover:bg-danger-solid text-content-secondary hover:text-brand-foreground";
// RubyUI::Badge amber·green + 호출부 class(rounded-lg px-3 py-1).
const BADGE: &str =
    "inline-flex items-center rounded-lg px-3 py-1 text-xs font-medium ring-1 ring-inset";
const BADGE_PENDING: &str = "text-warning-text bg-warning/10 ring-warning/20";
const BADGE_ACCEPTED: &str = "text-success-text bg-success/10 ring-success/20";

#[component]
pub fn FollowRow(
    item: FollowItem,
    direction: FollowDirection,
    on_change: Callback<FollowRowChange>,
) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let flash = expect_context::<Flash>();
    let failure = RwSignal::new(None::<String>);
    let id = item.id.clone();
    let api_base = config.api_base.clone();
    let action = Action::new_local(move |action: &FollowAction| {
        let api_base = api_base.clone();
        let id = id.clone();
        let action = *action;
        async move {
            match action {
                FollowAction::Accept => api::send::<FollowingResponse>(
                    Method::Put,
                    &api_base,
                    &accept_following_path(&id),
                )
                .await
                .map(|response| FollowRowChange::Accepted(response.following)),
                FollowAction::Remove => {
                    api::send::<()>(Method::Delete, &api_base, &following_path(&id))
                        .await
                        .map(|()| FollowRowChange::Removed(id))
                }
            }
        }
    });
    let login_url = config.login_url.clone();
    let id = item.id.clone();
    let messages = i18n.clone();
    Effect::new(move |_| {
        let Some(result) = action.value().get() else {
            return;
        };
        match result {
            Ok(change) => on_change.run(change),
            Err(ApiError::Unauthorized) => api::redirect_to_login(&login_url),
            // 다른 탭에서 먼저 처리된 요청: 오류 대신 행을 지우고 알린다.
            Err(ApiError::NotFound) => {
                flash.push("notice", messages.t("profiles.follow_list.already_handled"));
                on_change.run(FollowRowChange::Removed(id.clone()));
            }
            Err(error) => {
                let key = if matches!(&error, ApiError::Status(422, Some(code)) if code == "accept_failed")
                {
                    "profiles.follow_list.accept_failed"
                } else {
                    "profiles.follow_list.action_failed"
                };
                failure.set(Some(messages.t(key)));
            }
        }
    });

    let actor_name = item.actor.name.clone();
    let pending = action.pending();
    let button = move |label: String, class: &'static str, kind: FollowAction| {
        let aria_label = format!("{actor_name} {label}");
        view! {
            <button
                type="button"
                class=format!("{BUTTON} {class}")
                aria-label=aria_label
                // disabled는 포커스를 잃게 하므로 aria-disabled로 알리고 클릭만 무시한다.
                aria-disabled=move || pending.get().to_string()
                on:click=move |_| {
                    if pending.get_untracked() {
                        return;
                    }
                    failure.set(None);
                    action.dispatch(kind);
                }
            >
                {label}
            </button>
        }
    };
    let actions = match (direction, item.status) {
        (FollowDirection::Followers, FollowStatus::Pending) => Some(
            view! {
                {button(i18n.t("profiles.follow_list.accept"), ACCEPT, FollowAction::Accept)}
                {button(i18n.t("profiles.follow_list.reject"), REJECT, FollowAction::Remove)}
            }
            .into_any(),
        ),
        (FollowDirection::Followers, FollowStatus::Accepted) => None,
        (FollowDirection::Following, status) => {
            let (label, color) = match status {
                FollowStatus::Pending => ("profiles.follow_list.requested", BADGE_PENDING),
                FollowStatus::Accepted => ("profiles.follow_list.following", BADGE_ACCEPTED),
            };
            Some(
                view! {
                    <span class=format!("{BADGE} {color}")>{i18n.t(label)}</span>
                    {button(i18n.t("profiles.follow_list.unfollow"), UNFOLLOW, FollowAction::Remove)}
                }
                .into_any(),
            )
        }
    };
    let actor = item.actor;
    let name = match actor.profile_path {
        Some(href) => view! {
            <a href=href class="inline-flex min-h-11 min-w-11 max-w-full items-center text-content font-semibold hover:text-link-hover transition-colors">
                <span class="truncate">{actor.name.clone()}</span>
            </a>
        }
        .into_any(),
        None => view! { <p class="text-content font-semibold truncate">{actor.name.clone()}</p> }
            .into_any(),
    };

    view! {
        <div
            id=format!("following_row_{}", item.id)
            class="flex items-center gap-4 px-4 py-3 bg-app/40 border border-border-subtle rounded-xl hover:border-border-strong transition-colors"
        >
            <UserAvatar name=actor.name.clone() src=actor.avatar_url size="size-10" />
            <div class="flex-1 min-w-0">
                {name}
                <p class="text-content-muted text-sm font-mono truncate">{actor.handle}</p>
            </div>
            {actions.map(|actions| view! { <div class="flex items-center gap-2 shrink-0">{actions}</div> })}
        </div>
        {move || failure.get().map(|message| view! {
            <p role="alert" class="px-4 text-sm text-danger-text">{message}</p>
        })}
    }
}
