//! 글·블로그 상세(Rails `Views::Posts::Show`): 피드 링크 → root(블로그면 본문 블록, 아니면 글 카드) →
//! 답글 카드(created_at 순). 블로그는 본문 가독폭을 넓게(896px) 잡는다.

use std::sync::Arc;

use leptos::html;
use leptos::prelude::*;
use leptos_router::NavigateOptions;
use leptos_router::hooks::{use_navigate, use_params_map};

use crate::api::{self, ApiError, Method, blog_thread_path, encode_component, post_path};
use crate::components::flash_messages::Flash;
use crate::components::icon::{ARROW_LEFT, Icon};
use crate::components::like_boost_buttons::{ReactionTarget, Reactions};
use crate::components::post_card::PostCard;
use crate::config::Config;
use crate::i18n::I18n;
use crate::pages::not_found::NotFound;
use crate::types::{DeletedComment, Post, PostThread};

/// `/posts/:slug`(블로그가 아닌 글).
#[component]
pub fn PostShow() -> impl IntoView {
    let params = use_params_map();
    let path = Signal::derive(move || {
        Some(post_path(
            &params.read().get("slug").unwrap_or_default(),
            "",
        ))
    });
    view! { <ThreadLoader path /> }
}

/// `/@:username/blog/:slug`. handle이 `@`로 시작하지 않으면 없는 화면이다.
#[component]
pub fn BlogPostShow() -> impl IntoView {
    let params = use_params_map();
    let route = Memo::new(move |_| {
        let params = params.read();
        let username = params
            .get("handle")
            .and_then(|handle| handle.strip_prefix('@').map(str::to_string))
            .filter(|username| !username.is_empty())?;
        Some((username, params.get("slug").unwrap_or_default()))
    });
    let path = Signal::derive(move || {
        route
            .get()
            .map(|(username, slug)| blog_thread_path(&username, &slug))
    });
    // 클라이언트 이동으로 표기가 다른 slug에 들어오면 API가 준 표준 slug로 주소를 바꾼다(셸은 301을 준다).
    let navigate = use_navigate();
    let on_load = Callback::new(move |thread: PostThread| {
        if let (Some((username, slug)), Some(canonical)) =
            (route.get_untracked(), thread.canonical_slug)
            && canonical != slug
        {
            navigate(
                &format!("/@{username}/blog/{}", encode_component(&canonical)),
                NavigateOptions {
                    replace: true,
                    ..Default::default()
                },
            );
        }
    });
    view! { <ThreadLoader path on_load /> }
}

/// 스레드를 불러와 그린다. `path`가 `None`이면 없는 화면이다.
#[component]
fn ThreadLoader(
    path: Signal<Option<String>>,
    #[prop(optional)] on_load: Option<Callback<PostThread>>,
) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let api_base = config.api_base.clone();
    let thread = LocalResource::new(move || {
        let path = path.get();
        let api_base = api_base.clone();
        async move {
            match path {
                Some(path) => api::get::<PostThread>(&api_base, &path).await,
                None => Err(ApiError::NotFound),
            }
        }
    });
    if let Some(on_load) = on_load {
        Effect::new(move |_| {
            if let Some(Ok(found)) = thread.get() {
                on_load.run(found);
            }
        });
    }
    let loading = i18n.t("loading");
    let failed = i18n.t("error.generic");
    let retry = i18n.t("retry");

    view! {
        <Transition fallback=move || view! { <p role="status" class="text-sm text-content-muted">{loading.clone()}</p> }>
            {move || {
                thread
                    .get()
                    .map(|result| match result {
                        Ok(found) => view! { <ThreadView thread=found /> }.into_any(),
                        Err(ApiError::NotFound) => view! { <NotFound /> }.into_any(),
                        Err(_) => view! {
                            <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p>
                            <button type="button" class="min-h-11 text-link" on:click=move |_| thread.refetch()>{retry.clone()}</button>
                        }.into_any(),
                    })
            }}
        </Transition>
    }
}

#[component]
fn ThreadView(thread: PostThread) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let PostThread { root, replies, .. } = thread;
    let width = if root.is_blog() {
        "max-w-4xl"
    } else {
        "max-w-2xl"
    };
    let root_id = root.id;
    let root_view = if root.is_blog() {
        view! { <BlogArticle post=root /> }.into_any()
    } else {
        view! { <PostCard post=root /> }.into_any()
    };

    view! {
        <div class=format!("{width} mx-auto space-y-4")>
            <div class="mb-2">
                <a href="/feed" class="inline-flex min-h-11 items-center gap-1.5 text-sm text-content-muted hover:text-content transition-colors">
                    <Icon path=ARROW_LEFT />
                    {i18n.t("posts.show.back_to_feed")}
                </a>
            </div>
            <div class="space-y-4">
                {root_view}
                // root 답글 입력란 자리(can_reply일 때 PostCard 다음, 답글 목록 앞).
                <div id=format!("replies_{root_id}") class="space-y-4">
                    // 각 답글 카드 바로 뒤가 그 답글의 입력란 자리다.
                    {replies.into_iter().map(|post| view! { <PostCard post /> }).collect_view()}
                </div>
            </div>
        </div>
    }
}

/// 블로그 root 본문 블록. 발행 글만 반응 버튼을, 작성자에게만 수정·삭제를 보인다.
#[component]
fn BlogArticle(post: Post) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let date = i18n.format_time_short(post.published_at.as_deref().unwrap_or(&post.created_at));
    let reactions = post.is_published().then(|| {
        view! {
            <div class="flex flex-wrap items-center gap-4 text-sm text-content-muted">
                <Reactions
                    target=ReactionTarget::Post(post.slug.clone())
                    liked=post.liked
                    likes_count=post.likes_count
                    boosted=post.boosted
                    boosts_count=post.boosts_count
                />
            </div>
        }
    });
    let owner = post
        .owned
        .then(|| view! { <OwnerControls post=post.clone() /> });
    view! {
        <article class="rounded-lg border border-border-muted bg-surface p-5 sm:p-8 space-y-5">
            <h1 class="text-3xl font-bold text-content">{post.title.clone()}</h1>
            <div class="text-sm text-content-muted">{date}</div>
            // body_html은 서버가 BlogBody::SCRUBBER로 정제한 HTML이다(계약).
            <div class="post-content prose prose-lg dark:prose-invert max-w-none text-content wrap-break-word" inner_html=post.body_html.clone()></div>
            {reactions}
            {owner}
        </article>
    }
}

const OWNER_LINK: &str = "inline-flex min-h-11 items-center text-sm font-medium text-content-muted transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface";
const DIALOG_BUTTON: &str = "inline-flex min-h-11 items-center justify-center whitespace-nowrap rounded-md px-4 py-2 text-sm font-medium transition-colors aria-disabled:opacity-60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface";

/// 수정 링크(Rails 편집 화면)와 삭제 버튼. 삭제는 확인 대화상자를 거친다(브라우저 confirm 금지).
#[component]
fn OwnerControls(post: Post) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let flash = expect_context::<Flash>();
    let open = RwSignal::new(false);
    let failed = RwSignal::new(false);
    let trigger = NodeRef::<html::Button>::new();
    let cancel_button = NodeRef::<html::Button>::new();
    let confirm_button = NodeRef::<html::Button>::new();
    let api_base = config.api_base.clone();
    let id = post.id;
    let delete = Action::new_local(move |_: &()| {
        let api_base = api_base.clone();
        async move {
            api::send::<DeletedComment>(Method::Delete, &api_base, &post_path(&id.to_string(), ""))
                .await
        }
    });
    let blog_index = post.author_username.as_ref().map_or_else(
        || "/feed".to_string(),
        |username| format!("/@{username}/blog"),
    );
    let deleted = i18n.t("posts.blog.deleted");
    let login_url = config.login_url.clone();
    let navigate = use_navigate();
    Effect::new(move |_| match delete.value().get() {
        Some(Ok(_)) => {
            open.set(false);
            flash.push("notice", deleted.clone());
            // shortcut: 블로그 목록은 아직 Rails 화면이라 라우터가 전체 페이지로 이동하고, 그때 SPA 알림은 사라진다.
            navigate(&blog_index, Default::default());
        }
        Some(Err(ApiError::Unauthorized)) => api::redirect_to_login(&login_url),
        Some(Err(_)) => {
            open.set(false);
            failed.set(true);
        }
        None => {}
    });
    // 열리면 취소 버튼으로, 닫히면 삭제 버튼으로 포커스를 옮긴다(RubyUI AlertDialog와 같다).
    Effect::new(move |was_open: Option<bool>| {
        let is_open = open.get();
        if is_open {
            if let Some(button) = cancel_button.get() {
                let _ = button.focus();
            }
        } else if was_open == Some(true)
            && let Some(button) = trigger.get()
        {
            let _ = button.focus();
        }
        is_open
    });
    let close = move || open.set(false);
    // 두 버튼 사이에서만 Tab이 돈다(aria-modal).
    let on_keydown = move |event: web_sys::KeyboardEvent| match event.key().as_str() {
        "Escape" => close(),
        "Tab" => {
            let (from, to) = if event.shift_key() {
                (cancel_button, confirm_button)
            } else {
                (confirm_button, cancel_button)
            };
            let active = document().active_element();
            if let (Some(from), Some(to)) = (from.get(), to.get())
                && active.as_ref() == Some(from.as_ref())
            {
                event.prevent_default();
                let _ = to.focus();
            }
        }
        _ => {}
    };
    let title = post.title.clone().unwrap_or_default();
    let delete_failed = i18n.t("posts.blog.delete_failed");

    view! {
        <div class="flex flex-wrap items-center gap-3 pt-4 border-t border-border-muted">
            <a href=format!("/blog_posts/{}/edit", encode_component(&post.slug)) class=format!("{OWNER_LINK} hover:text-content")>
                {i18n.t("posts.blog.edit")}
            </a>
            <button
                id="blog-delete"
                type="button"
                node_ref=trigger
                class=format!("{OWNER_LINK} cursor-pointer hover:text-danger-text")
                on:click=move |_| {
                    failed.set(false);
                    open.set(true);
                }
            >
                {i18n.t("posts.blog.delete")}
            </button>
            <p role="alert" class="basis-full text-sm text-danger-text empty:hidden">
                {move || failed.get().then(|| delete_failed.clone())}
            </p>
        </div>
        {move || open.get().then(|| view! {
            <div>
                <div class="fixed inset-0 z-50 bg-app/80 backdrop-blur-sm" aria-hidden="true" on:click=move |_| close()></div>
                <div
                    role="alertdialog"
                    aria-modal="true"
                    aria-labelledby="blog-delete-title"
                    aria-describedby="blog-delete-description"
                    class="fixed left-1/2 top-1/2 z-50 flex w-full max-w-lg max-h-screen -translate-x-1/2 -translate-y-1/2 flex-col gap-4 overflow-y-auto border border-border-strong bg-surface p-6 text-content shadow-lg sm:rounded-lg"
                    on:keydown=on_keydown
                >
                    <h2 id="blog-delete-title" class="text-lg font-semibold">{i18n.t("posts.blog.delete_confirm")}</h2>
                    <p id="blog-delete-description" class="text-sm text-content-secondary">{title.clone()}</p>
                    <div class="flex flex-col-reverse gap-2 sm:flex-row sm:justify-end">
                        <button
                            type="button"
                            data-dialog="cancel"
                            node_ref=cancel_button
                            class=format!("{DIALOG_BUTTON} border border-border-strong bg-surface text-content hover:bg-surface-hover")
                            on:click=move |_| close()
                        >
                            {i18n.t("cancel")}
                        </button>
                        <button
                            type="button"
                            data-dialog="confirm"
                            node_ref=confirm_button
                            class=format!("{DIALOG_BUTTON} bg-danger-solid text-brand-foreground hover:bg-danger-solid-hover")
                            aria-disabled=move || delete.pending().get().to_string()
                            on:click=move |_| {
                                if !delete.pending().get_untracked() {
                                    delete.dispatch(());
                                }
                            }
                        >
                            {i18n.t("posts.blog.delete")}
                        </button>
                    </div>
                </div>
            </div>
        })}
    }
}
