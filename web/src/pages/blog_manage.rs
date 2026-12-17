//! 본인 블로그 관리(Rails `Views::BlogPosts::Index`): 작성 중 초안 → 발행됨 → 휴지통.
//! 동작 후에는 이 화면에 머물며 flash를 띄우고 목록을 다시 받는다.

use std::sync::Arc;

use leptos::html;
use leptos::prelude::*;
use serde::de::IgnoredAny;

use crate::api::{self, ApiError, BLOG_POSTS_PATH, Method, blog_post_path, encode_component};
use crate::components::confirm_dialog::ConfirmDialog;
use crate::components::flash_messages::Flash;
use crate::components::ui::LoadingStatus;
use crate::config::Config;
use crate::i18n::I18n;
use crate::pages::blog_editor::{LeaveSaveWaitLimit, wait_for_any_leave_save};
use crate::types::{BlogPostItem, BlogPostList};

// Phlex 행 버튼 모양에 터치 영역(min-h-11, 음수 여백으로 행 높이 유지)과 focus ring을 더한다.
const ROW_ACTION: &str = "-my-3 inline-flex min-h-11 min-w-11 items-center justify-center rounded-sm text-xs font-medium text-content-muted transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand";
const ROW_TITLE: &str = "min-w-0 flex-1 truncate -my-3 py-3 text-sm text-content hover:text-brand-text transition-colors";

#[derive(Clone, Copy, PartialEq)]
enum Section {
    Drafts,
    Published,
    Trash,
}

#[derive(Clone, Copy)]
enum Op {
    Delete,
    Restore,
    Permanent,
}

impl Op {
    fn request(self) -> (Method, &'static str) {
        match self {
            Op::Delete => (Method::Delete, ""),
            Op::Restore => (Method::Patch, "/undiscard"),
            Op::Permanent => (Method::Delete, "/permanent"),
        }
    }

    fn notice_key(self) -> &'static str {
        match self {
            Op::Delete => "posts.blog.deleted",
            Op::Restore => "posts.blog.restored",
            Op::Permanent => "posts.blog.destroyed_permanently",
        }
    }

    fn error_key(self) -> &'static str {
        match self {
            Op::Delete => "posts.blog.delete_failed",
            Op::Restore => "posts.blog.restore_failed",
            Op::Permanent => "posts.blog.destroy_permanently_failed",
        }
    }
}

/// 행 동작이 성공하면 목록을 다시 받고, 실패하면 화면 위 알림을 켠다.
#[derive(Clone, Copy)]
struct Manage {
    reload: Callback<()>,
    failed_key: RwSignal<Option<&'static str>>,
}

/// `/account/blog`.
#[component]
pub fn BlogManagePage() -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let api_base = config.api_base.clone();
    let leave_wait_limit = use_context::<LeaveSaveWaitLimit>().map(|limit| limit.0);
    let list = LocalResource::new(move || {
        let api_base = api_base.clone();
        async move {
            // 편집기를 떠나며 시작한 저장이 있으면 커밋 완료 뒤에 목록을 받는다(상한 초과 시 바로 진행).
            wait_for_any_leave_save(leave_wait_limit).await;
            api::get::<BlogPostList>(&api_base, BLOG_POSTS_PATH).await
        }
    });
    let failed_key = RwSignal::new(None::<&'static str>);
    provide_context(Manage {
        reload: Callback::new(move |_| list.refetch()),
        failed_key,
    });
    let login_url = config.login_url.clone();
    Effect::new(move |_| {
        if let Some(Err(ApiError::Unauthorized)) = list.get() {
            api::redirect_to_login(&login_url);
        }
    });
    let error = i18n.t("error.generic");
    let retry = i18n.t("retry");
    let i18n_error = i18n.clone();

    view! {
        <div class="max-w-2xl mx-auto py-10 px-4 sm:px-6">
            <div class="mb-6 px-1 flex flex-wrap items-center justify-between gap-3">
                <h1 class="scroll-m-20 lg:text-4xl text-2xl font-bold text-content tracking-tight">{i18n.t("posts.blog.manage_heading")}</h1>
                <a
                    href="/blog_posts/new"
                    class="inline-flex min-h-11 items-center justify-center whitespace-nowrap rounded-md bg-brand-solid px-4 py-2 text-sm font-medium text-brand-foreground transition-colors hover:bg-brand-solid-hover focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app"
                >
                    {i18n.t("posts.blog.new_post")}
                </a>
            </div>
            <p role="alert" class="mb-4 px-1 text-sm text-danger-text empty:hidden">
                {move || failed_key.get().map(|key| i18n_error.t(key))}
            </p>
            {move || match list.get() {
                None | Some(Err(ApiError::Unauthorized)) => view! { <LoadingStatus /> }.into_any(),
                Some(Err(_)) => view! {
                    <p role="alert" class="text-sm text-danger-text">{error.clone()}</p>
                    <button type="button" class="min-h-11 text-link" on:click=move |_| list.refetch()>{retry.clone()}</button>
                }.into_any(),
                Some(Ok(data)) => view! {
                    <div class="flex flex-col gap-8">
                        <BlogSection section=Section::Drafts items=data.drafts />
                        <BlogSection section=Section::Published items=data.published />
                        <BlogSection section=Section::Trash items=data.trash />
                    </div>
                }.into_any(),
            }}
        </div>
    }
}

#[component]
fn BlogSection(section: Section, items: Vec<BlogPostItem>) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let (heading, empty) = match section {
        Section::Drafts => (
            "profiles.blog_list.drafts_heading",
            "profiles.blog_list.drafts_empty",
        ),
        Section::Published => (
            "profiles.blog_list.published_heading",
            "profiles.blog_list.published_empty",
        ),
        Section::Trash => (
            "profiles.blog_list.trash_heading",
            "profiles.blog_list.trash_empty",
        ),
    };
    let body = if items.is_empty() {
        view! { <div class="text-center py-8 text-content-muted"><p>{i18n.t(empty)}</p></div> }
            .into_any()
    } else {
        view! {
            <div class="flex flex-col gap-2">
                {items.into_iter().map(|item| view! { <BlogRow item section /> }).collect_view()}
            </div>
        }
        .into_any()
    };
    view! {
        <section class="flex flex-col gap-3">
            <h2 class="text-sm font-semibold text-content">{i18n.t(heading)}</h2>
            {body}
        </section>
    }
}

#[component]
fn BlogRow(item: BlogPostItem, section: Section) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let flash = expect_context::<Flash>();
    let manage = expect_context::<Manage>();
    let api_base = config.api_base.clone();
    let slug = item.id.clone();
    let action = Action::new_local(move |op: &Op| {
        let op = *op;
        let (method, suffix) = op.request();
        let path = blog_post_path(&slug, suffix);
        let api_base = api_base.clone();
        async move { (op, api::send::<IgnoredAny>(method, &api_base, &path).await) }
    });
    let open = RwSignal::new(false);
    let trigger = NodeRef::<html::Button>::new();
    let login_url = config.login_url.clone();
    let i18n_effect = i18n.clone();
    Effect::new(move |_| match action.value().get() {
        Some((op, Ok(_))) => {
            open.set(false);
            flash.push("notice", i18n_effect.t(op.notice_key()));
            manage.reload.run(());
        }
        Some((_, Err(ApiError::Unauthorized))) => api::redirect_to_login(&login_url),
        Some((op, Err(err))) => {
            open.set(false);
            manage.failed_key.set(Some(op.error_key()));
            if matches!(err, ApiError::NotFound) {
                manage.reload.run(());
            }
        }
        None => {}
    });
    let run = move |op: Op| {
        if !action.pending().get_untracked() {
            manage.failed_key.set(None);
            action.dispatch(op);
        }
    };
    let title = if item.title.is_empty() {
        i18n.t("posts.blog.untitled_draft")
    } else {
        item.title.clone()
    };
    let edit_href = format!("/blog_posts/{}/edit", encode_component(&item.id));
    let (confirm_op, message, confirm_label) = if section == Section::Trash {
        (
            Op::Permanent,
            "posts.blog.destroy_permanently_confirm",
            "posts.blog.destroy_permanently",
        )
    } else {
        (Op::Delete, "posts.blog.delete_confirm", "posts.blog.delete")
    };
    let open_button = view! {
        <button
            type="button"
            node_ref=trigger
            class=format!("{ROW_ACTION} cursor-pointer hover:text-danger-text")
            on:click=move |_| {
                manage.failed_key.set(None);
                open.set(true);
            }
        >
            {i18n.t(confirm_label)}
        </button>
    };
    let (title_view, actions) = match section {
        Section::Drafts => (
            view! { <a href=edit_href class=ROW_TITLE>{title.clone()}</a> }.into_any(),
            open_button.into_any(),
        ),
        Section::Published => (
            view! { <a href=item.permalink.clone().unwrap_or_default() class=ROW_TITLE>{title.clone()}</a> }.into_any(),
            view! {
                <a href=edit_href class=format!("{ROW_ACTION} hover:text-content")>{i18n.t("posts.blog.edit")}</a>
                {open_button}
            }
            .into_any(),
        ),
        Section::Trash => (
            view! { <span class="min-w-0 flex-1 truncate text-sm text-content">{title.clone()}</span> }.into_any(),
            view! {
                <button
                    type="button"
                    class=format!("{ROW_ACTION} cursor-pointer hover:text-content")
                    aria-disabled=move || action.pending().get().to_string()
                    on:click=move |_| run(Op::Restore)
                >
                    {i18n.t("posts.blog.restore")}
                </button>
                {open_button}
            }
            .into_any(),
        ),
    };

    view! {
        <div class="flex items-center justify-between gap-3 rounded-md border border-border-muted bg-app/40 px-3 py-2">
            {title_view}
            <div class="flex items-center gap-2 shrink-0">{actions}</div>
        </div>
        <ConfirmDialog
            open
            message=i18n.t(message)
            confirm_label=i18n.t(confirm_label)
            description=title
            pending=action.pending().into()
            on_confirm=Callback::new(move |_| run(confirm_op))
            trigger
        />
    }
}
