//! 프로필 화면(`/@:username`, `/@:username/:tab`). Rails `Views::Profiles::Show`의 카드 → 탭 → 목록 순서를 옮겼다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::{use_params_map, use_query_map};

use crate::api::{self, ApiError, profile_path, profile_tab_path};
use crate::components::article_card::ArticleCard;
use crate::components::pagination::Pagination;
use crate::components::post_card::PostCard;
use crate::components::profile_card::{ProfileCard, profile_href};
use crate::config::Config;
use crate::i18n::I18n;
use crate::pages::articles_index::parse_page;
use crate::pages::not_found::NotFound;
use crate::types::{ActivityItem, ActivityPage, ProfileResponse};

// RubyUI::TabsList·탭 링크. Rails 토큰(muted·background·foreground·ring)은 SPA 토큰으로 옮겼고,
// 터치 기기는 44px, 마우스는 Rails와 같은 높이(h-9 목록 안 28px)다. 탭이 7개라 좁은 화면에서는 줄을 바꾼다.
const TABS_LIST: &str = "inline-flex flex-wrap items-center justify-center rounded-lg bg-surface-muted p-1 text-content-secondary";
const TAB: &str = "inline-flex min-h-11 items-center justify-center whitespace-nowrap rounded-md px-3 py-1 text-sm font-medium transition-all pointer-fine:min-h-7 data-[state=active]:bg-app data-[state=active]:text-content data-[state=active]:shadow focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2";

/// `/@:username`(글 탭)과 `/@:username/:tab`. handle이 `@username` 꼴이 아니거나 탭이 공개 탭 밖이면 요청 없이 없는 화면이다.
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
        None => view! { <NotFound /> }.into_any(),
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
                Some(Ok(ProfileResponse { user })) => {
                    let (username, own) = (user.username.clone(), user.own);
                    let list_username = username.clone();
                    view! {
                        <ProfileCard profile=user />
                        <div class="mt-6 block">
                            {move || view! { <ActivityTabs username=username.clone() own active=tab.get() /> }}
                            <div class="mt-4">
                                <For
                                    each=move || [(tab.get(), page.get())]
                                    key=Clone::clone
                                    children=move |(tab, page)| view! { <ActivityList username=list_username.clone() tab page /> }
                                />
                            </div>
                        </div>
                    }
                    .into_any()
                }
            }}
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
        <div class="flex justify-center">
            <div class=TABS_LIST>
                {public.into_iter().collect_view()}
                {own_tabs.map(|tabs| tabs.into_iter().collect_view())}
            </div>
        </div>
    }
}

/// Rails `ActivityList`·`BoostList`: 비면 탭별 문구, 아니면 카드 목록 → 페이지 이동. 페이지 번호는 URL 값을 쓴다.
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
            <div class="text-center py-16 text-content-muted">
                <p>{empty.clone()}</p>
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
                            ActivityItem::Post { post } => view! { <PostCard post on_reply=None /> }.into_any(),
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

/// 프로필 공개 탭. 본인 전용 탭(팔로워·팔로잉·좋아요)은 서버 화면이라 여기에 없다.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum ProfileTab {
    Posts,
    Comments,
    Blog,
    Boosts,
}

impl ProfileTab {
    pub const ALL: [Self; 4] = [Self::Posts, Self::Comments, Self::Blog, Self::Boosts];

    pub fn from_segment(segment: &str) -> Option<Self> {
        Self::ALL
            .into_iter()
            .find(|tab| tab.as_segment() == segment)
    }

    pub fn as_segment(self) -> &'static str {
        match self {
            Self::Posts => "posts",
            Self::Comments => "comments",
            Self::Blog => "blog",
            Self::Boosts => "boosts",
        }
    }

    pub fn label_key(self) -> &'static str {
        match self {
            Self::Posts => "profiles.activity_tabs.posts",
            Self::Comments => "profiles.activity_tabs.comments",
            Self::Blog => "profiles.activity_tabs.blog",
            Self::Boosts => "profiles.activity_tabs.boosts",
        }
    }

    /// Rails `ActivityList::EMPTY_KEYS`처럼 탭 이름(복수)과 키(단수)가 달라 명시한다.
    pub fn empty_key(self) -> &'static str {
        match self {
            Self::Posts => "profiles.post_list.empty",
            Self::Comments => "profiles.comment_list.empty",
            Self::Blog => "profiles.blog_list.empty",
            Self::Boosts => "profiles.boost_list.empty",
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::pages::articles_index::parse_page;

    #[test]
    fn tab_segments_round_trip() {
        for tab in [
            ProfileTab::Posts,
            ProfileTab::Comments,
            ProfileTab::Blog,
            ProfileTab::Boosts,
        ] {
            assert_eq!(ProfileTab::from_segment(tab.as_segment()), Some(tab));
        }
        for segment in ["likes", "followers", "following", "unknown", ""] {
            assert_eq!(ProfileTab::from_segment(segment), None, "{segment}");
        }
    }

    #[test]
    fn tab_keys_match_rails_locale_keys() {
        assert_eq!(
            ProfileTab::Posts.label_key(),
            "profiles.activity_tabs.posts"
        );
        assert_eq!(ProfileTab::Posts.empty_key(), "profiles.post_list.empty");
        assert_eq!(
            ProfileTab::Comments.empty_key(),
            "profiles.comment_list.empty"
        );
        assert_eq!(ProfileTab::Blog.empty_key(), "profiles.blog_list.empty");
        assert_eq!(ProfileTab::Boosts.empty_key(), "profiles.boost_list.empty");
    }

    #[test]
    fn invalid_page_queries_fall_back_to_one() {
        assert_eq!(parse_page(Some("abc")), 1);
        assert_eq!(parse_page(Some("0")), 1);
        assert_eq!(parse_page(Some("99999")), 99999);
        assert_eq!(parse_page(Some("1.5")), 1);
    }
}
