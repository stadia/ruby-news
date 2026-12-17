//! 프로필 화면(`/@:username`, `/@:username/:tab`). Rails `Views::Profiles::Show`의 카드 → 탭 → 목록 순서를 옮겼다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::NavigateOptions;
use leptos_router::hooks::{use_navigate, use_params_map, use_query_map};

use crate::api::{self, ApiError, follow_list_path, profile_path, profile_tab_path};
use crate::app::ServerFallback;
use crate::components::article_card::ArticleCard;
use crate::components::flash_messages::Flash;
use crate::components::follow_row::{FollowRow, FollowRowChange};
use crate::components::pagination::Pagination;
use crate::components::post_card::PostCard;
use crate::components::profile_card::{ProfileCard, profile_href};
use crate::components::ui::LoadingStatus;
use crate::config::Config;
use crate::i18n::I18n;
use crate::pages::articles_index::parse_page;
use crate::pages::not_found::NotFound;
use crate::types::{
    ActivityItem, ActivityPage, FollowDirection, FollowItem, FollowPage, ProfileResponse,
    ProfileTab,
};

// RubyUI::TabsList·탭 링크. Rails 토큰(muted·background·foreground·ring)은 SPA 토큰으로 옮겼고,
// 터치 기기는 44px, 마우스는 Rails와 같은 높이(h-9 목록 안 28px)다. 탭이 7개라 좁은 화면에서는 줄을 바꾼다.
const LAYOUT: &str = "max-w-2xl mx-auto py-12 px-4 sm:px-6";
const LAYOUT_TWO_COLUMNS: &str = "max-w-2xl mx-auto py-12 px-4 sm:px-6 lg:grid lg:max-w-none lg:grid-cols-[minmax(0,1fr)_20rem] lg:items-start lg:gap-8 lg:px-0 lg:py-2";
const TABS_LIST: &str = "inline-flex flex-wrap items-center justify-center lg:justify-start rounded-lg bg-surface-muted p-1 text-content-secondary";
const TAB: &str = "inline-flex min-h-11 min-w-11 items-center justify-center whitespace-nowrap rounded-md px-3 py-1 text-sm font-medium transition-all pointer-fine:min-h-7 data-[state=active]:bg-app data-[state=active]:text-content data-[state=active]:shadow focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2";

#[derive(Clone, PartialEq, Eq)]
enum ProfileRoute {
    Profile(String),
    DisabledTab,
    Server,
}

/// `/@:username`(기본 탭)과 `/@:username/:tab`. 경로표 맨 끝의 `/:handle/:tab?`가 1~2단 주소를 모두 받으므로,
/// handle이 `@username` 꼴이 아니거나 모르는 탭이면 `ServerFallback`으로 서버 화면에 넘긴다(첫 로드면 요청 없이 NotFound).
/// 알고 있는 탭이지만 `config.features`로 꺼진 탭은 서버 왕복 없이 바로 NotFound를 그린다.
#[component]
pub fn ProfileShow() -> impl IntoView {
    let params = use_params_map();
    let query = use_query_map();
    let features = expect_context::<Arc<Config>>().features;
    let default_tab = ProfileTab::default_for(features);
    let parsed_tab = Memo::new(move |_| match params.read().get("tab") {
        None => Some((default_tab, true)),
        Some(segment) => {
            ProfileTab::from_segment(&segment).map(|tab| (tab, tab.is_enabled(features)))
        }
    });
    // 활성 탭·페이지만 바뀌면 같은 `ProfileRoute::Profile(username)`이라 카드를 다시 만들지 않는다.
    let route = Memo::new(move |_| {
        let Some(username) = params
            .read()
            .get("handle")
            .and_then(|handle| handle.strip_prefix('@').map(str::to_string))
            .filter(|username| !username.is_empty())
        else {
            return ProfileRoute::Server;
        };
        match parsed_tab.get() {
            Some((_, true)) => ProfileRoute::Profile(username),
            Some((_, false)) => ProfileRoute::DisabledTab,
            None => ProfileRoute::Server,
        }
    });
    let tab = Memo::new(move |_| parsed_tab.get().map_or(default_tab, |(tab, _)| tab));
    let page = Memo::new(move |_| parse_page(query.read().get("page").as_deref()));
    move || match route.get() {
        ProfileRoute::Profile(username) => view! { <ProfileView username tab page /> }.into_any(),
        ProfileRoute::DisabledTab => view! { <NotFound /> }.into_any(),
        ProfileRoute::Server => view! { <ServerFallback /> }.into_any(),
    }
}

/// Rails `Views::Profiles::Show`: 카드 → 탭 → 목록. 카드는 username에만, 목록은 (탭, 페이지)에 묶는다.
#[component]
fn ProfileView(username: String, tab: Memo<ProfileTab>, page: Memo<u32>) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let path = profile_path(&username);
    let card = LocalResource::new(move || {
        let api_base = config.api_base.clone();
        let path = path.clone();
        async move { api::get::<ProfileResponse>(&api_base, &path).await }
    });
    // 목록은 카드와 함께 바로 요청한다. 카드가 실패하면(없는 사용자 등) 탭·목록을 숨긴다.
    let card_failed = Memo::new(move |_| matches!(card.get(), Some(Err(_))));
    let failed = i18n.t("error.generic");
    let retry = i18n.t("retry");
    // 1024px 이상은 Stitch 시안(#1329)대로 왼쪽 탭·목록, 오른쪽 20rem 카드. DOM은 카드가 먼저라 읽기 순서는 프로필 → 목록이다.
    // 카드가 실패하면(없는 사용자 등) 안내만 남으므로 나누지 않는다.
    let layout = move || {
        if card_failed.get() {
            LAYOUT
        } else {
            LAYOUT_TWO_COLUMNS
        }
    };
    view! {
        <div class=layout>
            {move || match card.get() {
                None => view! { <LoadingStatus /> }.into_any(),
                Some(Err(ApiError::NotFound)) => view! { <NotFound /> }.into_any(),
                Some(Err(_)) => view! {
                    <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p>
                    <button type="button" class="min-h-11 text-link" on:click=move |_| card.refetch()>{retry.clone()}</button>
                }
                .into_any(),
                Some(Ok(ProfileResponse { user })) => view! { <ProfileCard profile=user /> }.into_any(),
            }}
            {move || (!card_failed.get()).then(|| {
                let username = username.clone();
                view! {
                    <div class="mt-6 block min-w-0 lg:mt-0 lg:col-start-1 lg:row-start-1">
                        // 탭은 본인 여부(own)가 필요해 카드 응답 뒤에 그린다.
                        {move || card.get().and_then(Result::ok).map(|ProfileResponse { user }| {
                            view! { <ActivityTabs username=user.username own=user.own active=tab.get() /> }
                        })}
                        <div class="mt-4">
                            <For
                                each=move || [(tab.get(), page.get())]
                                key=Clone::clone
                                children=move |(tab, page)| view! { <ActivityList username=username.clone() tab page /> }
                            />
                        </div>
                    </div>
                }
            })}
        </div>
    }
}

/// Rails `Components::Profiles::ActivityTabs`: 공개 탭(`config.features`로 꺼진 탭 제외), 본인이면 팔로워·팔로잉·좋아요까지. 모두 클라이언트 이동이다.
#[component]
fn ActivityTabs(username: String, own: bool, active: ProfileTab) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let features = expect_context::<Arc<Config>>().features;
    let tabs = ProfileTab::ALL
        .into_iter()
        .filter(|tab| tab.is_enabled(features) && (own || !tab.is_own_only()))
        .map(|tab| {
            let current = tab == active;
            view! {
                <a
                    href=profile_href(&username, &format!("/{}", tab.as_segment()))
                    aria-current=current.then_some("page")
                    data-state=if current { "active" } else { "inactive" }
                    class=TAB
                >
                    {i18n.t(tab.label_key())}
                </a>
            }
        })
        .collect_view();
    view! {
        <nav aria-label=i18n.t("profiles.activity_tabs.aria_label") class="flex justify-center lg:justify-start">
            <div class=TABS_LIST>{tabs}</div>
        </nav>
    }
}

/// 본인 전용 탭 목록의 401·403. 401은 로그인으로, 403(남의 탭에 클라이언트 이동으로 온 경우)은
/// 서버 셸처럼 프로필로 돌려보내며 `profiles.own_only`를 알린다. 공개 탭은 이 응답을 내지 않는다.
fn guard_own_tab(username: &str, failure: impl Fn() -> Option<ApiError> + 'static) {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let flash = expect_context::<Flash>();
    let navigate = use_navigate();
    let profile = profile_href(username, "");
    Effect::new(move |_| match failure() {
        Some(ApiError::Unauthorized) => api::redirect_to_login(&config.login_url),
        Some(ApiError::Status(403, Some(code))) if code == "forbidden" => {
            flash.push("alert", i18n.t("profiles.own_only"));
            navigate(
                &profile,
                NavigateOptions {
                    replace: true,
                    ..Default::default()
                },
            );
        }
        _ => {}
    });
}

/// 이동·로그인으로 넘어가는 실패는 오류 대신 로딩 상태로 둔다(내용을 그리지 않는다).
fn is_handed_off(error: &ApiError) -> bool {
    matches!(error, ApiError::Unauthorized)
        || matches!(error, ApiError::Status(403, Some(code)) if code == "forbidden")
}

/// 프로필 탭 목록: 팔로우 탭은 `FollowList`, 나머지는 활동 목록(비면 문구·필요 시 페이지 이동, 아니면 카드 → 페이지 이동).
#[component]
fn ActivityList(username: String, tab: ProfileTab, page: u32) -> impl IntoView {
    if let Some(direction) = tab.follow_direction() {
        return view! { <FollowList username direction empty_key=tab.empty_key() /> }.into_any();
    }
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let path = profile_tab_path(&username, tab, page);
    let result = LocalResource::new(move || {
        let api_base = config.api_base.clone();
        let path = path.clone();
        async move { api::get::<ActivityPage>(&api_base, &path).await }
    });
    let href_base = profile_href(&username, &format!("/{}?", tab.as_segment()));
    let failed = i18n.t("error.generic");
    let retry = i18n.t("retry");
    let empty = i18n.t(tab.empty_key());
    if tab.is_own_only() {
        guard_own_tab(&username, move || result.get().and_then(Result::err));
    }
    // 응답 전과 로그인·프로필 인계 중을 한 분기로 묶어, 그 사이에 스켈레톤이 다시 만들어져 지연이 재시작되지 않게 한다.
    let waiting = Memo::new(move |_| match result.get() {
        None => true,
        Some(Err(error)) => tab.is_own_only() && is_handed_off(&error),
        Some(Ok(_)) => false,
    });
    (move || {
        if waiting.get() {
            return view! { <LoadingStatus /> }.into_any();
        }
        let (failed, retry, empty, href_base) = (failed.clone(), retry.clone(), empty.clone(), href_base.clone());
        (move || match result.get() {
        None => ().into_any(),
        Some(Err(_)) => view! {
            <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p>
            <button type="button" class="min-h-11 text-link" on:click=move |_| result.refetch()>{retry.clone()}</button>
        }
        .into_any(),
        Some(Ok(data)) if data.items.is_empty() => view! {
            <div class="flex flex-col gap-4">
                <div class="text-center py-16 text-content-muted">
                    <p>{empty.clone()}</p>
                </div>
                {(data.pages > 1 || page > 1).then(|| view! { <Pagination href_base=href_base.clone() page pages=data.pages /> })}
            </div>
        }
        .into_any(),
        Some(Ok(data)) => view! {
            <div class="flex flex-col gap-4">
                <div class="flex flex-col gap-3">
                    {data
                        .items
                        .into_iter()
                        .map(|item| match item {
                            ActivityItem::Article { article } => view! { <ArticleCard article /> }.into_any(),
                            ActivityItem::Post { post } => view! { <PostCard post on_reply=None show_reply_badge=true /> }.into_any(),
                        })
                        .collect_view()}
                </div>
                <Pagination href_base=href_base.clone() page pages=data.pages />
            </div>
        }
        .into_any(),
    })
    .into_any()
    })
    .into_any()
}

/// 팔로워·팔로잉 목록: 비면 방향별 문구, 아니면 행 목록. 페이지 없이 전체를 받는다.
/// 수락은 그 행을 서버 응답으로 바꾸고, 거절·언팔로우·이미 처리된 행은 목록에서 지운다.
#[component]
fn FollowList(
    username: String,
    direction: FollowDirection,
    empty_key: &'static str,
) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let path = follow_list_path(&username, direction);
    let result = LocalResource::new(move || {
        let api_base = config.api_base.clone();
        let path = path.clone();
        async move { api::get::<FollowPage>(&api_base, &path).await }
    });
    guard_own_tab(&username, move || result.get().and_then(Result::err));
    let items = RwSignal::new(None::<Vec<FollowItem>>);
    Effect::new(move |_| {
        if let Some(Ok(page)) = result.get() {
            items.set(Some(page.items));
        }
    });
    let on_change = Callback::new(move |change: FollowRowChange| {
        items.update(|items| {
            let Some(items) = items else { return };
            match change {
                FollowRowChange::Accepted(item) => {
                    if let Some(row) = items.iter_mut().find(|row| row.id == item.id) {
                        *row = item;
                    }
                }
                FollowRowChange::Removed(id) => items.retain(|row| row.id != id),
            }
        });
    });
    let failed = i18n.t("error.generic");
    let retry = i18n.t("retry");
    let empty = i18n.t(empty_key);
    // 바깥 분기는 비었는지만 본다. items를 직접 구독하면 행이 바뀔 때마다 For가 새로 만들어져
    // 다른 행의 요청 중 상태·실패 문구가 사라진다(For만 items를 구독한다).
    let empty_state = Memo::new(move |_| items.with(|items| items.as_ref().map(Vec::is_empty)));
    // ActivityList와 같이 대기(응답 전·인계 중·목록 반영 전)를 한 분기로 묶는다.
    let waiting = Memo::new(move |_| match result.get() {
        None => true,
        Some(Err(error)) => is_handed_off(&error),
        Some(Ok(_)) => empty_state.get().is_none(),
    });
    move || {
        if waiting.get() {
            return view! { <LoadingStatus /> }.into_any();
        }
        let (failed, retry, empty) = (failed.clone(), retry.clone(), empty.clone());
        (move || match (result.get(), empty_state.get()) {
        (Some(Err(error)), _) if !is_handed_off(&error) => view! {
            <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p>
            <button type="button" class="min-h-11 text-link" on:click=move |_| result.refetch()>{retry.clone()}</button>
        }
        .into_any(),
        (_, Some(true)) => view! {
            <div class="text-center py-16 text-content-muted">
                <p>{empty.clone()}</p>
            </div>
        }
        .into_any(),
        (Some(Ok(_)), Some(false)) => view! {
            <div class="flex flex-col gap-2">
                <For
                    each=move || items.get().unwrap_or_default()
                    // 상태가 바뀌면(수락) 행을 새로 그려 버튼·배지를 다시 고른다.
                    key=|item| (item.id.clone(), item.status)
                    children=move |item| view! { <FollowRow item direction on_change /> }
                />
            </div>
        }
        .into_any(),
        _ => ().into_any(),
    })
    .into_any()
    }
}

#[cfg(test)]
mod tests {
    use crate::pages::articles_index::parse_page;

    #[test]
    fn invalid_page_queries_fall_back_to_one() {
        assert_eq!(parse_page(Some("abc")), 1);
        assert_eq!(parse_page(Some("0")), 1);
        assert_eq!(parse_page(Some("99999")), 99999);
        assert_eq!(parse_page(Some("1.5")), 1);
    }
}
