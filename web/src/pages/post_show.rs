//! 글·블로그 상세(Rails `Views::Posts::Show`): 피드 링크 → root(블로그면 본문 블록, 아니면 글 카드) →
//! 답글 카드(created_at 순). 블로그는 본문 가독폭을 넓게(896px) 잡는다.

use std::sync::Arc;

use leptos::html;
use leptos::prelude::*;
use leptos_router::NavigateOptions;
use leptos_router::hooks::{use_navigate, use_params_map};

use crate::api::{self, ApiError, Method, blog_thread_path, encode_component, post_path};
use crate::components::comment_form::{CommentActions, CommentTarget};
use crate::components::flash_messages::Flash;
use crate::components::icon::{ARROW_LEFT, Icon};
use crate::components::like_boost_buttons::{ReactionTarget, Reactions};
use crate::components::post_card::PostCard;
use crate::components::site_header::AccountState;
use crate::components::thread_reply::ThreadReplyForm;
use crate::config::Config;
use crate::i18n::{I18n, Locale};
use crate::pages::not_found::NotFound;
use crate::types::{Account, DeletedComment, Post, PostThread};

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
            let result = match path.as_deref() {
                Some(p) => api::get::<PostThread>(&api_base, p).await,
                None => Err(ApiError::NotFound),
            };
            (path, result)
        }
    });
    let current_result = move || {
        let active_path = path.get();
        thread
            .get()
            .and_then(|(loaded_path, result)| (loaded_path == active_path).then_some(result))
    };
    let last_thread = RwSignal::new(Option::<PostThread>::None);
    let reload_failed = RwSignal::new(false);
    // 경로가 바뀌면 이전 글 상태를 비운다.
    Effect::new(move |prev_path: Option<Option<String>>| {
        let current_path = path.get();
        if let Some(prev) = prev_path
            && prev != current_path
        {
            last_thread.set(None);
            reload_failed.set(false);
        }
        current_path
    });
    Effect::new(move |_| match current_result() {
        Some(Ok(found)) => {
            if let Some(on_load) = on_load {
                on_load.run(found.clone());
            }
            last_thread.set(Some(found));
            reload_failed.set(false);
        }
        Some(Err(ApiError::NotFound)) => {
            last_thread.set(None);
            reload_failed.set(false);
        }
        Some(Err(_)) if last_thread.get_untracked().is_some() => {
            reload_failed.set(true);
        }
        Some(Err(_)) | None => {}
    });
    // root가 바뀔 때만 화면을 새로 만든다. 재조회 실패 시에는 마지막 성공 스레드와 초안을 유지한다.
    let shown = Memo::new(move |_| {
        if let Some(id) = last_thread.with(|found| found.as_ref().map(|f| f.root.id)) {
            return Some(Ok(id));
        }
        current_result().map(|result| result.map(|found| found.root.id))
    });
    let current = Signal::derive(move || {
        current_result()
            .and_then(Result::ok)
            .or_else(|| last_thread.get())
    });
    let reload = Callback::new(move |_| thread.refetch());
    let loading = i18n.t("loading");
    let failed = i18n.t("error.generic");
    let retry = i18n.t("retry");

    view! {
        {move || match shown.get() {
            None => view! { <p role="status" class="text-sm text-content-muted">{loading.clone()}</p> }.into_any(),
            Some(Ok(root_id)) => view! { <ThreadView root_id thread=current reload reload_failed=reload_failed.into() /> }.into_any(),
            Some(Err(ApiError::NotFound)) => view! { <NotFound /> }.into_any(),
            Some(Err(_)) => view! {
                <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p>
                <button type="button" class="min-h-11 text-link" on:click=move |_| thread.refetch()>{retry.clone()}</button>
            }.into_any(),
        }}
    }
}

fn focus_field(container: NodeRef<html::Div>, selector: &str) {
    if let Some(Ok(Some(element))) = container
        .get_untracked()
        .map(|container| container.query_selector(selector))
    {
        let _ =
            leptos::wasm_bindgen::JsCast::unchecked_into::<web_sys::HtmlElement>(element).focus();
    }
}

#[component]
fn ThreadView(
    root_id: u64,
    thread: Signal<Option<PostThread>>,
    reload: Callback<()>,
    reload_failed: Signal<bool>,
) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let actions = CommentActions::new(
        CommentTarget::PostThread { root_id },
        config.api_base.clone(),
        config.login_url.clone(),
        reload,
    );
    provide_context(actions.clone());
    // 스레드 응답의 can_reply는 root 발행 여부뿐이라 로그인 여부는 헤더와 같은 `/account`로 안다.
    let api_base = config.api_base.clone();
    let account = LocalResource::new(move || {
        let api_base = api_base.clone();
        async move { api::get::<Account>(&api_base, "/account").await }
    });
    let viewer = Memo::new(move |_| AccountState::from_result(account.get()));
    let can_reply = Memo::new(move |_| {
        thread.with(|found| found.as_ref().is_some_and(|found| found.can_reply))
    });
    let can_write =
        Memo::new(move |_| can_reply.get() && matches!(viewer.get(), AccountState::User(_)));
    let open_reply = actions.open_reply;
    let container = NodeRef::<html::Div>::new();
    let section_alert = actions.section_alert;
    // Rails thread-reply#open: root는 원글 입력란으로, 열린 카드는 그 입력란으로 포커스하고, 다른 카드는 입력란을 옮긴다.
    let on_reply = Callback::new(move |id: u64| {
        if id == root_id {
            focus_field(container, "#post_body");
        } else if open_reply.get_untracked() == Some(id) {
            focus_field(container, "#inline_reply_body");
        } else {
            actions.toggle_reply(id);
        }
    });
    let reply_button = move || can_write.get().then_some(on_reply);
    let width = if thread
        .with_untracked(|found| found.as_ref().is_some_and(|found| found.root.is_blog()))
    {
        "max-w-4xl"
    } else {
        "max-w-2xl"
    };
    let root_view = move || {
        thread.get().map(|found| {
            if found.root.is_blog() {
                view! { <BlogArticle post=found.root /> }.into_any()
            } else {
                view! { <PostCard post=found.root on_reply=reply_button() /> }.into_any()
            }
        })
    };
    let login_url = config.login_url.clone();
    let sign_in = i18n.t("posts.show.sign_in_to_reply");
    let composer = move || match (can_reply.get(), viewer.get()) {
        (true, AccountState::User(_)) => view! { <ThreadReplyForm parent_id=root_id /> }.into_any(),
        (true, AccountState::Anonymous) => {
            let location = window().location();
            let return_to = format!(
                "{}{}",
                location.pathname().unwrap_or_default(),
                location.search().unwrap_or_default()
            );
            view! {
                // 로그인은 서버 화면이므로 라우터를 거치지 않는다.
                <a id="sign_in_to_reply" href=api::login_redirect_url(&login_url, &return_to) rel="external" class="inline-flex min-h-11 items-center text-sm text-link hover:text-link-hover hover:underline">
                    {sign_in.clone()}
                </a>
            }
            .into_any()
        }
        _ => ().into_any(),
    };
    let i18n_alert = i18n.clone();
    let reload_error_text = i18n.t("error.generic");
    let reload_retry_text = i18n.t("retry");
    let replies = move || {
        thread.get().map(|found| {
            // 기사가 연결된 스레드는 서버와 같이 CommentThread::MAX_DEPTH(1)을 넘는 답글 버튼을 숨긴다.
            let has_article = found.root.article.is_some();
            found
                .replies
                .into_iter()
                .map(|post| {
                    let id = post.id;
                    let can_reply_card = !has_article || post.depth < 1;
                    let author = post.author_name.clone();
                    view! {
                        <PostCard post on_reply=can_reply_card.then(reply_button).flatten() />
                        {move || {
                            (can_reply_card && can_write.get() && open_reply.get() == Some(id))
                                .then(|| view! { <ThreadReplyForm parent_id=id reply_to=author.clone() /> })
                        }}
                    }
                })
                .collect_view()
        })
    };

    view! {
        <div node_ref=container class=format!("{width} mx-auto space-y-4")>
            <div class="mb-2">
                <a href="/feed" class="inline-flex min-h-11 items-center gap-1.5 text-sm text-content-muted hover:text-content transition-colors">
                    <Icon path=ARROW_LEFT />
                    {i18n.t("posts.show.back_to_feed")}
                </a>
            </div>
            <div class="space-y-4">
                {root_view}
                {composer}
                {move || section_alert.get().map(|key| view! { <p role="alert" class="text-sm text-danger-text">{i18n_alert.t(key)}</p> })}
                {move || reload_failed.get().then(|| view! {
                    <div data-reload-error="" class="flex flex-wrap items-center gap-3">
                        <p role="alert" class="text-sm text-danger-text">{reload_error_text.clone()}</p>
                        <button type="button" class="min-h-11 text-sm text-link hover:text-link-hover" on:click=move |_| reload.run(())>
                            {reload_retry_text.clone()}
                        </button>
                    </div>
                })}
                <div id=format!("replies_{root_id}") class="space-y-4">
                    // 각 답글 카드 바로 뒤에 그 답글의 inline 입력란을 연다.
                    {replies}
                </div>
            </div>
        </div>
    }
}

/// UI 로케일이 한국어가 아닐 때(.jp 등) 한국어 전용 블로그 제목·본문에 붙일 `lang` 값(WCAG 3.1.2).
/// Ruby `Posts::Blog#korean_only_blog?`와 같은 기준(한글 있음 + 히라가나·가타카나 없음)을 따른다.
/// 제목은 평문 그대로 검사하고, HTML 태그는 `body_html`에서만 건너뛴다.
pub fn content_lang_for_blog(
    locale: Locale,
    title: Option<&str>,
    body_html: &str,
) -> Option<&'static str> {
    if locale == Locale::Ko {
        return None;
    }
    let mut has_hangul = false;
    for ch in title.unwrap_or_default().chars() {
        if is_japanese_kana(ch) {
            return None;
        }
        if is_hangul(ch) {
            has_hangul = true;
        }
    }
    let mut in_tag = false;
    for ch in body_html.chars() {
        match ch {
            '<' => in_tag = true,
            '>' if in_tag => in_tag = false,
            _ if in_tag => {}
            c if is_japanese_kana(c) => return None,
            c if is_hangul(c) => has_hangul = true,
            _ => {}
        }
    }
    has_hangul.then_some("ko")
}

fn is_hangul(ch: char) -> bool {
    matches!(
        ch,
        '\u{AC00}'..='\u{D7A3}' | '\u{1100}'..='\u{11FF}' | '\u{3130}'..='\u{318F}'
    )
}

/// Ruby `[\p{Hiragana}\p{Katakana}･-ﾟ]`에 맞춰 가나 글자만 판정한다(`ー`·`・`·`゛` 등 공용 기호 제외).
fn is_japanese_kana(ch: char) -> bool {
    matches!(
        ch,
        '\u{3041}'..='\u{3096}' | '\u{30A1}'..='\u{30FA}' | '\u{FF65}'..='\u{FF9F}'
    )
}

/// 블로그 root 본문 블록. 발행 글만 반응 버튼을, 작성자에게만 수정·삭제를 보인다.
#[component]
fn BlogArticle(post: Post) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let date = i18n.format_time_short(post.published_at.as_deref().unwrap_or(&post.created_at));
    let content_lang = content_lang_for_blog(i18n.locale(), post.title.as_deref(), &post.body_html);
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
            <h1 lang=content_lang class="text-3xl font-bold text-content">{post.title.clone()}</h1>
            <div class="text-sm text-content-muted">{date}</div>
            // body_html은 서버가 BlogBody::SCRUBBER로 정제한 HTML이다(계약).
            <div lang=content_lang class="post-content prose prose-lg dark:prose-invert max-w-none text-content wrap-break-word" inner_html=post.body_html.clone()></div>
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
    // 로컬 블로그 작성자는 항상 username이 있어 `/@{username}/blog` SPA 경로로 이동한다. `/feed`는 비정상 응답 방어 폴백이다.
    let blog_index = post.author_username.as_ref().map_or_else(
        || "/feed".to_string(),
        |username| format!("/@{username}/blog"),
    );
    let login_url = config.login_url.clone();
    let flash = expect_context::<Flash>();
    let deleted_notice = i18n.t("posts.blog.deleted");
    let navigate = use_navigate();
    Effect::new(move |_| match delete.value().get() {
        Some(Ok(_)) => {
            open.set(false);
            // 블로그 탭(`/@username/blog`)은 SPA 화면이므로 이동 전 클라이언트 flash로 삭제 알림을 넘긴다.
            flash.push("notice", deleted_notice.clone());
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn content_lang_marks_korean_only_blog_on_ja_locale() {
        assert_eq!(
            content_lang_for_blog(
                Locale::Ja,
                Some("2026 하반기 오프라인 모임 제안"),
                "<p>함께 모여요</p>"
            ),
            Some("ko")
        );
        assert_eq!(
            content_lang_for_blog(Locale::Ko, Some("한국어 제목"), "<p>본문</p>"),
            None
        );
        assert_eq!(
            content_lang_for_blog(Locale::Ja, Some("Ruby 3.4の新機能"), "<p>日本語です</p>"),
            None
        );
        assert_eq!(
            content_lang_for_blog(Locale::Ja, Some("English only"), "<p>Hello Ruby</p>"),
            None
        );
        // 제목은 평문이므로 `<`가 포함돼도 태그로 무시하지 않는다.
        assert_eq!(
            content_lang_for_blog(Locale::Ja, Some("Ruby <한국어>"), "<p>English body</p>"),
            Some("ko")
        );
        // 장음 기호(ー)·가운뎃점(・)은 가나 글자로 취급하지 않아 Ruby와 일치한다.
        assert_eq!(
            content_lang_for_blog(Locale::Ja, Some("루비・레일즈ー모임"), "<p>안내</p>"),
            Some("ko")
        );
        assert_eq!(
            content_lang_for_blog(Locale::Ja, Some("한국어와 ありがとう"), "<p>혼합</p>"),
            None
        );
    }
}
