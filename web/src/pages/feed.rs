//! 피드 화면(`/feed`, Rails `Views::Activities::Feed`): `max-w-2xl` 안에 작성창 → 목록(`space-y-4`) → 이어 불러오기.
//! 1024px 이상은 Stitch 시안(#1330)대로 오른쪽에 20rem 사이드바(내 카드·인기 해시태그)를 둔다.
//! 목록 상태(`FeedState`)는 앱 수명 동안 보관해, 뒤로 가기로 돌아오면 다시 받지 않고 스크롤 위치까지 되살린다.

use std::sync::Arc;

use leptos::html;
use leptos::prelude::*;
use wasm_bindgen::JsCast;
use wasm_bindgen::closure::Closure;

use crate::api::{self, ApiError, encode_component};
use crate::app::HistoryNavigation;
use crate::components::feed_composer::{FeedComposer, ReplyTarget};
use crate::components::like_boost_buttons::Reaction;
use crate::components::list_sidebar::FOCUS_RING;
use crate::components::load_more::LoadMore;
use crate::components::post_card::PostCard;
use crate::components::ui::{LoadingStatus, UserAvatar};
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::{self, Account, Post, ReactionState, Sidebar};

/// 사이드바에 보이는 인기 해시태그 수(시안).
const SIDEBAR_TAGS: usize = 5;
const SIDEBAR_CARD: &str = "rounded-xl border border-border-strong bg-surface p-5 shadow-sm";

/// 이어 불러오기를 미리 시작하는 거리(Rails `infinite_scroll_preload_margin_value`).
const PRELOAD_MARGIN: &str = "640px";

/// 피드 목록 상태. `AppRoutes`가 한 번 만들어 context로 둔다.
#[derive(Clone, Copy, Default)]
pub struct FeedState {
    pub posts: RwSignal<Vec<Post>>,
    pub next_page: RwSignal<Option<u32>>,
    pub scroll_y: RwSignal<f64>,
    pub loaded: RwSignal<bool>,
}

impl FeedState {
    pub fn new() -> Self {
        Self::default()
    }

    /// 맨 위에 넣는다(방금 쓴 글). 같은 id가 이미 있으면 무시한다.
    pub fn prepend(&self, post: Post) {
        self.posts.update(|posts| {
            if !posts.iter().any(|p| p.id == post.id) {
                posts.insert(0, post);
            }
        });
    }

    /// 다음 페이지를 붙인다. offset 페이지라 그사이 새 글이 생기면 이미 있는 글이 다시 오므로 건너뛴다.
    pub fn append_page(&self, page: types::FeedPage) {
        self.posts.update(|posts| {
            for post in page.posts {
                if !posts.iter().any(|p| p.id == post.id) {
                    posts.push(post);
                }
            }
        });
        self.next_page.set(page.pagination.next_page);
    }

    /// 카드에서 바꾼 좋아요·부스트 결과를 보관한 글에 남긴다. 뒤로 가기로 카드를 다시 만들 때 바뀐 상태로 그리기 위해서다.
    pub fn apply_reaction(&self, id: u64, reaction: Reaction, state: &ReactionState) {
        self.posts.update(|posts| {
            if let Some(post) = posts.iter_mut().find(|p| p.id == id) {
                match reaction {
                    Reaction::Like => (post.liked, post.likes_count) = (state.active, state.count),
                    Reaction::Boost => {
                        (post.boosted, post.boosts_count) = (state.active, state.count)
                    }
                }
            }
        });
    }

    /// 답글이 달린 부모의 답글 수를 하나 올린다(Rails는 부모 카드를 다시 그렸다).
    pub fn bump_children(&self, parent_id: u64) {
        self.posts.update(|posts| {
            if let Some(post) = posts.iter_mut().find(|p| p.id == parent_id) {
                post.children_count += 1;
            }
        });
    }

    fn reset(&self) {
        self.posts.set(Vec::new());
        self.next_page.set(None);
        self.scroll_y.set(0.0);
        self.loaded.set(false);
    }
}

#[component]
pub fn FeedPage() -> impl IntoView {
    let state = expect_context::<FeedState>();
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();

    let api_base = config.api_base.clone();
    let fetch = Action::new_local(move |page: &u32| {
        let path = api::feed_path(*page);
        let api_base = api_base.clone();
        async move { api::get::<types::FeedPage>(&api_base, &path).await }
    });
    let login_url = config.login_url.clone();
    Effect::new(move |_| match fetch.value().get() {
        Some(Ok(page)) => {
            state.append_page(page);
            state.loaded.set(true);
        }
        Some(Err(ApiError::Unauthorized)) => api::redirect_to_login(&login_url),
        _ => {}
    });
    let pending = fetch.pending();
    // 401은 로그인으로 넘어가므로 실패 문구를 띄우지 않는다.
    let failed = Memo::new(move |_| {
        !pending.get()
            && fetch
                .value()
                .with(|v| matches!(v, Some(Err(error)) if *error != ApiError::Unauthorized))
    });

    // 감시 요소·"더 보기"·다시 시도가 모두 이 함수를 부른다. 요청 중이면 무시한다.
    let load_next = move || {
        if pending.get_untracked() {
            return;
        }
        let page = if state.loaded.get_untracked() {
            state.next_page.get_untracked()
        } else {
            Some(1)
        };
        if let Some(page) = page {
            fetch.dispatch(page);
        }
    };
    // 비우고 1페이지부터 다시 받는다. 진행 중인 요청이 있어도 기다리지 않는다:
    // Action은 마지막 dispatch의 결과만 value에 반영하므로 늦게 온 옛 페이지는 버려진다.
    let reload = move || {
        state.reset();
        fetch.dispatch(1);
    };

    let history = use_context::<HistoryNavigation>().is_some_and(|h| h.0.get_untracked());
    if state.loaded.get_untracked() && history {
        let y = state.scroll_y.get_untracked();
        let _ = request_animation_frame(move || window().scroll_to_with_x_and_y(0.0, y));
    } else {
        reload();
    }
    // 떠날 때 읽으면 새 화면으로 바뀌며 줄어든 문서 높이에 잘린 값이 나올 수 있어 스크롤마다 기록한다.
    let scroll = window_event_listener(leptos::ev::scroll, move |_| {
        state.scroll_y.set(window().scroll_y().unwrap_or_default());
    });
    on_cleanup(move || scroll.remove());

    let next_page = Signal::derive(move || {
        state
            .next_page
            .get()
            .filter(|_| !failed.get())
            .map(|page| page.to_string())
    });
    let loading = i18n.t("activities.feed.loading");
    let empty = i18n.t("activities.feed.empty");
    let error = i18n.t("error.generic");
    let retry = i18n.t("retry");
    let reply = RwSignal::new(None::<ReplyTarget>);
    let on_reaction = Callback::new(
        move |(id, reaction, result): (u64, Reaction, ReactionState)| {
            state.apply_reaction(id, reaction, &result);
        },
    );
    // 카드는 id만 넘기므로 목록에서 그 글을 찾아 답글 대상으로 삼는다.
    let on_reply = Callback::new(move |id: u64| {
        if let Some(target) = state.posts.with_untracked(|posts| {
            posts
                .iter()
                .find(|p| p.id == id)
                .map(ReplyTarget::from_post)
        }) {
            reply.set(Some(target));
        }
    });

    let on_reload = Callback::new(move |()| reload());

    view! {
        <div class="max-w-2xl mx-auto lg:grid lg:max-w-none lg:grid-cols-[minmax(0,1fr)_20rem] lg:items-start lg:gap-8">
            <div class="min-w-0">
            <FeedComposer reply on_reload />
            <Show when=move || state.loaded.get()>
                <div id="posts_list" class="space-y-4">
                    <Show
                        when=move || state.posts.with(|posts| !posts.is_empty())
                        fallback={
                            let empty = empty.clone();
                            move || view! {
                                <div class="rounded-xl border bg-surface text-content border-border-strong shadow-sm">
                                    <div class="p-8 text-content-secondary text-center">{empty.clone()}</div>
                                </div>
                            }
                        }
                    >
                        // 답글 수는 카드가 신호 없이 한 번만 그려 키에 넣는다(바뀌면 카드를 다시 만든다). 반응은 보관한 글에 되써 다시 만들어도 같은 상태다.
                        <For each=move || state.posts.get() key=|post| (post.id, post.children_count) let:post>
                            <PostCard post on_reply=Some(on_reply) on_reaction=Some(on_reaction) show_reply_badge=true />
                        </For>
                    </Show>
                </div>
                // 페이지마다 새로 만들어, 붙인 뒤에도 감시 범위 안이면 관찰 시작 콜백으로 바로 다음 페이지를 받는다.
                <For each=move || next_page.get() key=String::clone let:_page>
                    <ScrollSentinel on_visible=Callback::new(move |()| load_next()) pending=pending />
                </For>
                <LoadMore next_page pending on_load=Callback::new(move |_: String| load_next()) />
            </Show>
            <Show when=move || !state.loaded.get() && !failed.get()>
                <LoadingStatus label=loading.clone() />
            </Show>
            <Show when=move || failed.get()>
                <div class="mt-6 flex flex-col items-center gap-2">
                    <p role="alert" class="text-sm text-danger-text">{error.clone()}</p>
                    <button
                        id="feed-retry"
                        type="button"
                        class="inline-flex min-h-11 min-w-11 items-center justify-center rounded-md px-3 text-link focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface"
                        on:click=move |_| load_next()
                    >
                        {retry.clone()}
                    </button>
                </div>
            </Show>
            </div>
            <FeedSidebar />
        </div>
    }
}

/// 내 카드와 인기 해시태그. 각 조회가 실패하면 그 카드만 그리지 않는다(본문과 독립).
#[component]
fn FeedSidebar() -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let account = LocalResource::new({
        let api_base = config.api_base.clone();
        move || {
            let api_base = api_base.clone();
            async move { api::get::<Account>(&api_base, "/account").await.ok() }
        }
    });
    let sidebar = LocalResource::new(move || {
        let api_base = config.api_base.clone();
        async move { api::get::<Sidebar>(&api_base, "/sidebar").await.ok() }
    });
    let (profile, new_article, heading) = (
        i18n.t("nav.profile"),
        i18n.t("nav.new_article"),
        i18n.t("activities.feed.popular_tags"),
    );
    let me = move || {
        account.get().flatten().map(|Account { user, links }| {
            let name = user.name.filter(|n| !n.is_empty()).unwrap_or_else(|| user.username.clone());
            view! {
                <div class=SIDEBAR_CARD>
                    <div class="flex items-center gap-3">
                        <UserAvatar name=name.clone() src=user.avatar_url size="size-12" text="text-base" />
                        <div class="min-w-0">
                            <p class="truncate text-base font-bold text-content">{name}</p>
                            <p class="truncate text-xs text-content-muted">{format!("@{}", user.username)}</p>
                        </div>
                    </div>
                    <div class="mt-4 grid grid-cols-2 gap-2">
                        <a href=links.profile class=format!("inline-flex min-h-11 items-center justify-center rounded-md bg-surface-muted px-3 py-2 text-xs font-medium text-content-secondary transition-colors hover:bg-surface-hover hover:text-content {FOCUS_RING}")>
                            {profile.clone()}
                        </a>
                        <a href=links.new_article class=format!("inline-flex min-h-11 items-center justify-center rounded-md bg-brand-solid px-3 py-2 text-xs font-medium text-brand-foreground transition-colors hover:bg-brand-solid-hover {FOCUS_RING}")>
                            {new_article.clone()}
                        </a>
                    </div>
                </div>
            }
        })
    };
    let tags = move || {
        let tags = sidebar.get().flatten()?.tags;
        (!tags.is_empty()).then(|| {
            // 피드 API는 태그 필터가 없어 기사 태그 목록으로 보낸다(시안의 `/feed?tag=`는 범위 밖, #1330).
            let links = tags
                .into_iter()
                .take(SIDEBAR_TAGS)
                .map(|tag| view! {
                    <a href=format!("/tag/{}", encode_component(&tag)) class=format!("inline-flex min-h-11 min-w-11 max-w-full items-center justify-center rounded-full border border-border-strong bg-surface-muted px-3 py-1 text-xs font-medium wrap-anywhere text-content-secondary transition-colors hover:border-brand hover:text-content {FOCUS_RING}")>
                        {format!("#{tag}")}
                    </a>
                })
                .collect_view();
            view! {
                <div class=SIDEBAR_CARD>
                    <h2 class="mb-3 text-sm font-semibold text-content">{heading.clone()}</h2>
                    <div class="flex flex-wrap gap-2">{links}</div>
                </div>
            }
        })
    };
    view! {
        <aside aria-label=i18n.t("activities.feed.sidebar") class="hidden space-y-6 lg:sticky lg:top-22 lg:block">
            {me}
            {tags}
        </aside>
    }
}

/// 화면 아래 `PRELOAD_MARGIN` 안으로 들어오면 `on_visible`을 부른다.
#[component]
fn ScrollSentinel(on_visible: Callback<()>, #[prop(into)] pending: Signal<bool>) -> impl IntoView {
    let loading = expect_context::<Arc<I18n>>().t("activities.feed.loading");
    let sentinel = NodeRef::<html::Div>::new();
    let callback = Closure::<dyn Fn(js_sys::Array)>::new(move |entries: js_sys::Array| {
        let visible = entries.iter().any(|entry| {
            entry
                .unchecked_into::<web_sys::IntersectionObserverEntry>()
                .is_intersecting()
        });
        if visible {
            on_visible.run(());
        }
    });
    let options = web_sys::IntersectionObserverInit::new();
    options.set_root_margin(PRELOAD_MARGIN);
    let observer = web_sys::IntersectionObserver::new_with_options(
        callback.as_ref().unchecked_ref(),
        &options,
    )
    .ok();
    if let Some(observer) = observer.clone() {
        sentinel.on_load(move |element| observer.observe(&element));
    }
    // 콜백이 해제된 뒤 불리지 않도록 끊고 나서 함께 놓는다.
    let held = StoredValue::new_local((observer, callback));
    on_cleanup(move || {
        held.with_value(|(observer, _)| {
            if let Some(observer) = observer {
                observer.disconnect();
            }
        });
    });
    view! {
        <div id="feed-sentinel" node_ref=sentinel class="py-4 text-center text-sm text-content-muted">
            <Show when=move || pending.get()>
                <p role="status">{loading.clone()}</p>
            </Show>
        </div>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn page(ids: &[u64], next_page: Option<u32>) -> types::FeedPage {
        let mut value: serde_json::Value =
            serde_json::from_str(include_str!("../../contract/feed.json")).unwrap();
        let template = value["posts"][1].clone();
        value["posts"] = ids
            .iter()
            .map(|id| {
                let mut post = template.clone();
                post["id"] = (*id).into();
                post
            })
            .collect();
        value["pagination"]["next_page"] = next_page.into();
        serde_json::from_value(value).unwrap()
    }

    fn ids(state: &FeedState) -> Vec<u64> {
        state
            .posts
            .with_untracked(|posts| posts.iter().map(|p| p.id).collect())
    }

    #[test]
    fn append_page_skips_known_ids_and_moves_cursor() {
        let state = FeedState::new();
        state.append_page(page(&[3, 2, 1], Some(2)));
        state.append_page(page(&[1, 0], None));
        assert_eq!(ids(&state), [3, 2, 1, 0]);
        assert_eq!(state.next_page.get_untracked(), None);
    }

    #[test]
    fn prepend_puts_new_post_first_once() {
        let state = FeedState::new();
        state.append_page(page(&[2, 1], None));
        let new_post = page(&[9], None).posts.remove(0);
        state.prepend(new_post.clone());
        state.prepend(new_post);
        assert_eq!(ids(&state), [9, 2, 1]);
    }

    fn post_of(state: &FeedState, id: u64) -> Post {
        state
            .posts
            .with_untracked(|posts| posts.iter().find(|p| p.id == id).cloned().unwrap())
    }

    #[test]
    fn apply_reaction_stores_the_server_state_on_the_matching_post() {
        let state = FeedState::new();
        state.append_page(page(&[2, 1], None));
        let like = ReactionState {
            active: true,
            count: 7,
        };
        state.apply_reaction(2, Reaction::Like, &like);
        let boost = ReactionState {
            active: true,
            count: 3,
        };
        state.apply_reaction(2, Reaction::Boost, &boost);

        let changed = post_of(&state, 2);
        assert!(changed.liked && changed.boosted);
        assert_eq!((changed.likes_count, changed.boosts_count), (7, 3));
        assert_ne!(post_of(&state, 1).likes_count, 7);
    }

    #[test]
    fn bump_children_adds_one_to_the_parent_only() {
        let state = FeedState::new();
        state.append_page(page(&[2, 1], None));
        let before = post_of(&state, 1).children_count;
        state.bump_children(1);
        state.bump_children(404);
        assert_eq!(post_of(&state, 1).children_count, before + 1);
        assert_eq!(post_of(&state, 2).children_count, before);
    }
}
