//! 프로필 화면(`/@:username`, `/@:username/:tab`). Rails `Views::Profiles::Show`의 카드 → 탭 → 목록 순서를 옮겼다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::{use_params_map, use_query_map};

use crate::api::{self, ApiError, profile_path, profile_tab_path};
use crate::app::ServerFallback;
use crate::components::article_card::ArticleCard;
use crate::components::pagination::Pagination;
use crate::components::post_card::PostCard;
use crate::components::profile_card::{ProfileCard, profile_href};
use crate::config::Config;
use crate::i18n::I18n;
use crate::pages::articles_index::parse_page;
use crate::pages::not_found::NotFound;
use crate::types::{ActivityItem, ActivityPage, ProfileResponse, ProfileTab};

// RubyUI::TabsList·탭 링크. Rails 토큰(muted·background·foreground·ring)은 SPA 토큰으로 옮겼고,
// 터치 기기는 44px, 마우스는 Rails와 같은 높이(h-9 목록 안 28px)다. 탭이 7개라 좁은 화면에서는 줄을 바꾼다.
const TABS_LIST: &str = "inline-flex flex-wrap items-center justify-center rounded-lg bg-surface-muted p-1 text-content-secondary";
const TAB: &str = "inline-flex min-h-11 min-w-11 items-center justify-center whitespace-nowrap rounded-md px-3 py-1 text-sm font-medium transition-all pointer-fine:min-h-7 data-[state=active]:bg-app data-[state=active]:text-content data-[state=active]:shadow focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2";

/// `/@:username`(글 탭)과 `/@:username/:tab`. 경로표 맨 끝의 `/:handle/:tab?`가 1~2단 주소를 모두 받으므로,
/// handle이 `@username` 꼴이 아니거나 탭이 공개 탭 밖이면 `ServerFallback`으로 서버 화면에 넘긴다(첫 로드면 요청 없이 NotFound).
#[component]
pub fn ProfileShow() -> impl IntoView {
    let params = use_params_map();
    let query = use_query_map();
    let tab = Memo::new(move |_| match params.read().get("tab") {
        None => Some(ProfileTab::Posts),
        Some(segment) => ProfileTab::from_segment(&segment),
    });
    // 탭·페이지만 바뀌면 같은 값이라 카드를 다시 만들지 않는다.
    let username = Memo::new(move |_| {
        params
            .read()
            .get("handle")
            .and_then(|handle| handle.strip_prefix('@').map(str::to_string))
            .filter(|username| !username.is_empty() && tab.get().is_some())
    });
    let tab = Memo::new(move |_| tab.get().unwrap_or(ProfileTab::Posts));
    let page = Memo::new(move |_| parse_page(query.read().get("page").as_deref()));
    move || match username.get() {
        Some(username) => view! { <ProfileView username tab page /> }.into_any(),
        None => view! { <ServerFallback /> }.into_any(),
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
    let loading = i18n.t("loading");
    let failed = i18n.t("error.generic");
    let retry = i18n.t("retry");
    view! {
        <div class="max-w-2xl mx-auto py-12 px-4 sm:px-6">
            {move || match card.get() {
                None => view! { <p role="status" class="text-sm text-content-muted">{loading.clone()}</p> }.into_any(),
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
                    <div class="mt-6 block">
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

/// Rails `Components::Profiles::ActivityTabs`: 공개 탭 넷, 본인이면 팔로워·팔로잉·좋아요(서버 화면, 전체 이동).
#[component]
fn ActivityTabs(username: String, own: bool, active: ProfileTab) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let link = |label: String, href: String, current: bool, external: bool| {
        view! {
            <a
                href=href
                rel=external.then_some("external")
                aria-current=current.then_some("page")
                data-state=if current { "active" } else { "inactive" }
                class=TAB
            >
                {label}
            </a>
        }
    };
    let public = ProfileTab::ALL.map(|tab| {
        link(
            i18n.t(tab.label_key()),
            profile_href(&username, &format!("/{}", tab.as_segment())),
            tab == active,
            false,
        )
    });
    let own_tabs = own.then(|| {
        ["followers", "following", "likes"].map(|segment| {
            link(
                i18n.t(&format!("profiles.activity_tabs.{segment}")),
                profile_href(&username, &format!("/{segment}")),
                false,
                true,
            )
        })
    });
    view! {
        <nav aria-label=i18n.t("profiles.activity_tabs.aria_label") class="flex justify-center">
            <div class=TABS_LIST>
                {public.into_iter().collect_view()}
                {own_tabs.map(|tabs| tabs.into_iter().collect_view())}
            </div>
        </nav>
    }
}

/// 프로필 탭 활동 목록: 비면 탭별 문구, 아니면 카드 목록 → 페이지 이동. 페이지 번호는 URL 값을 쓴다.
#[component]
fn ActivityList(username: String, tab: ProfileTab, page: u32) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let path = profile_tab_path(&username, tab, page);
    let result = LocalResource::new(move || {
        let api_base = config.api_base.clone();
        let path = path.clone();
        async move { api::get::<ActivityPage>(&api_base, &path).await }
    });
    let href_base = profile_href(&username, &format!("/{}?", tab.as_segment()));
    let loading = i18n.t("loading");
    let failed = i18n.t("error.generic");
    let retry = i18n.t("retry");
    let empty = i18n.t(tab.empty_key());
    move || {
        match result.get() {
        None => view! { <p role="status" class="text-sm text-content-muted">{loading.clone()}</p> }.into_any(),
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
    }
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
