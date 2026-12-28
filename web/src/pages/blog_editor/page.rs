//! 블로그 편집기 화면(Rails `Views::BlogPosts::Edit` + `Components::Posts::BlogEditor`).
//! 마크업·클래스는 Rails와 같고, form·`name`·`_method` 대신 JSON API로 저장한다.

use std::cell::{Cell, RefCell};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

use leptos::prelude::*;
use leptos_router::NavigateOptions;
use leptos_router::hooks::{use_location, use_navigate, use_params_map, use_query_map};
use serde::Serialize;
use wasm_bindgen::JsValue;

use super::autosave::{Autosave, SaveOutcome, SaveRequest, SaveStatus};
use crate::api::{
    self, ApiError, BLOG_POSTS_PATH, Method, blog_draft_path, blog_post_path, encode_component,
};
use crate::components::flash_messages::Flash;
use crate::components::icon::{ARROW_LEFT, Icon};
use crate::components::lexxy_editor::{LexxyEditor, LexxyRef, lexxy_value};
use crate::components::ui::LoadingStatus;
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::{BlogDraftBody, BlogPostEditor, BlogPostPublished, BlogPostSaved};

/// 자동저장 주기(ms). 기본 30초, 테스트는 짧은 값을 문맥으로 넣는다.
#[derive(Clone, Copy)]
pub struct AutosaveInterval(pub u32);

/// 블로그 관리 목록이 편집기 이탈 저장을 기다리는 최대 시간(ms). 기본 5초, 테스트는 짧은 값을 문맥으로 넣는다.
#[derive(Clone, Copy)]
pub struct LeaveSaveWaitLimit(pub u32);

const DEFAULT_INTERVAL_MS: u32 = 30_000;
const DEFAULT_LEAVE_SAVE_WAIT_LIMIT_MS: u32 = 5_000;
const LEAVE_SAVE_POLL_MS: u32 = 50;

// RubyUI::Button(md) 공통 클래스에 터치 영역(min-h-11)을 더했다. Rails 토큰(secondary·ring)은 SPA 토큰으로 옮겼다.
const BUTTON: &str = "whitespace-nowrap inline-flex items-center justify-center rounded-md font-medium transition-colors disabled:pointer-events-none disabled:opacity-50 focus-visible:outline-none focus-visible:ring-1 focus-visible:ring-brand px-4 py-2 h-9 min-h-11 text-sm";
const SECONDARY: &str = "bg-surface-muted text-content hover:bg-surface-hover";
const PUBLISH: &str = "shadow bg-brand-solid hover:bg-brand-solid-hover text-brand-foreground";

#[derive(Serialize)]
struct PostPayload {
    post: PostFields,
}

#[derive(Serialize)]
struct PostFields {
    title: String,
    body: String,
}

/// 편집기 초기값.
#[derive(Clone, Default)]
struct Draft {
    id: Option<String>,
    title: String,
    body: String,
    tags: Vec<String>,
    published: bool,
    /// 피드에서 넘긴 본문은 아직 저장 전이다.
    dirty: bool,
    /// `draft_key`의 보관본이 이미 없다.
    expired: bool,
}

thread_local! {
    /// 떠난 편집기의 요청(떠날 때의 저장, 진행 중이던 자동저장·발행)이 아직 끝나지 않은 항목.
    /// 기존 글은 `Some(id)`, 아직 id가 없는 새 글은 `None`으로 기록한다. 같은 글을 연달아 떠나면 여러 번 들어간다.
    /// 앞의 `u64`는 등록마다 다른 토큰이라, 가드는 키가 같은 남의 항목이 아니라 자기 항목만 지운다.
    static LEAVING: RefCell<Vec<(u64, Option<String>)>> = const { RefCell::new(Vec::new()) };
    static NEXT_LEAVING_TOKEN: Cell<u64> = const { Cell::new(0) };
}

/// 테스트 격리용: 끝나지 않은 떠날 때의 저장(붙잡힌 요청)을 잊는다.
#[doc(hidden)]
pub fn reset_leave_saves_for_tests() {
    LEAVING.set(Vec::new());
}

/// 테스트 격리용: 떠날 때의 저장이 아직 남아 있는지 본다(테스트가 시작한 저장을 끝까지 기다릴 때 쓴다).
#[doc(hidden)]
pub fn leave_saves_pending_for_tests() -> bool {
    LEAVING.with_borrow(|entries| !entries.is_empty())
}

/// 떠날 때의 저장이 끝나기 전에 같은 글을 다시 열면, 저장 전 내용을 받아 서로 덮어쓰지 않도록 끝나길 기다린다.
/// 편집기는 불러온 뒤에야 생기므로 그 뒤의 저장도 이 순서를 따른다.
/// shortcut: 상한이 없다. 앞 요청과 떠날 때의 저장이 각각 180초 안전망까지 걸리면 다시 열기가 그만큼 로딩에 묶인다.
async fn wait_for_leave_save(id: &str) {
    while LEAVING.with_borrow(|entries| {
        entries
            .iter()
            .any(|(_, leaving)| leaving.as_deref() == Some(id))
    }) {
        sleep(50).await;
    }
}

/// 편집기를 떠나며 진행 중인 저장(기존 글 수정·새 글 생성·발행)이 끝나길 최대 `limit_ms`까지 기다린다.
/// 블로그 관리 목록(`/account/blog`)이 저장 커밋 전에 옛 목록을 받지 않도록 호출하되, 느린 요청이 목록 전체를
/// 끝없이 막지 않도록 상한을 넘기면 경고를 남기고 그대로 진행한다.
pub async fn wait_for_any_leave_save(limit_ms: Option<u32>) {
    // 라우트 전환 시 새 화면의 LocalResource가 이전 화면(BlogEditor)의 on_cleanup보다 먼저 첫 poll을
    // 실행하므로, 한 틱 양보해 on_cleanup이 LeavingGuard를 등록한 뒤에 확인한다.
    // 회귀 근거: `web/tests/web.rs`의 `feed_off_blog_editor_back_to_manage_waits_for_leave_save`,
    // `blog_editor_new_draft_back_to_manage_waits_for_leave_save`.
    leptos::task::tick().await;
    let limit = limit_ms.unwrap_or(DEFAULT_LEAVE_SAVE_WAIT_LIMIT_MS);
    // 타이머가 늦게 깨어나도 상한이 늘어나지 않도록 폴링 횟수가 아니라 실제 경과 시간으로 잰다.
    let started = js_sys::Date::now();
    while LEAVING.with_borrow(|entries| !entries.is_empty()) {
        if js_sys::Date::now() - started >= f64::from(limit) {
            leptos::logging::warn!(
                "편집기 이탈 저장 대기가 {limit}ms 상한을 넘어 블로그 관리 목록을 먼저 조회합니다."
            );
            break;
        }
        sleep(LEAVE_SAVE_POLL_MS as i32).await;
    }
}

async fn load_draft(
    api_base: String,
    id: Option<String>,
    draft_key: Option<String>,
) -> Result<Draft, ApiError> {
    match (id, draft_key) {
        (Some(id), _) => {
            wait_for_leave_save(&id).await;
            let post: BlogPostEditor = api::get(&api_base, &blog_post_path(&id, "")).await?;
            Ok(Draft {
                id: Some(post.id),
                title: post.title,
                body: post.body,
                tags: post.tag_list,
                published: post.status == "published",
                ..Draft::default()
            })
        }
        (None, Some(key)) => {
            match api::get::<BlogDraftBody>(&api_base, &blog_draft_path(&key)).await {
                Ok(draft) => Ok(Draft {
                    body: draft.body,
                    dirty: true,
                    ..Draft::default()
                }),
                Err(ApiError::NotFound) => Ok(Draft {
                    expired: true,
                    ..Draft::default()
                }),
                Err(error) => Err(error),
            }
        }
        (None, None) => Ok(Draft::default()),
    }
}

/// `/blog_posts/new`(`?draft_key=`)와 `/blog_posts/:id/edit`.
#[component]
pub fn BlogEditorPage() -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    // 연합이 꺼진 서비스는 블로그 관리 목록으로 돌아간다.
    let (back_href, back_label) = if config.features.federation {
        ("/feed", "posts.show.back_to_feed")
    } else {
        ("/account/blog", "posts.blog.back_to_manage")
    };
    // 같은 Route 안에서 id나 `?draft_key=`가 바뀌면 다시 불러온다(#1293). 값이 같으면 Memo가 알리지 않는다.
    // 새 글의 첫 저장은 라우터를 거치지 않고 주소만 바꾸므로(`replace_with_edit_url`) 편집기를 다시 만들지 않는다.
    // 대상이 바뀌어 편집기를 버릴 때도 다른 Route로 떠날 때처럼 마지막 변경을 한 번 저장한다(`BlogEditor`의 `on_cleanup`, #1309).
    let params = use_params_map();
    let query = use_query_map();
    let target = Memo::new(move |_| {
        (
            params.with(|params| params.get("id")),
            query.with(|query| query.get("draft_key")),
        )
    });
    let api_base = config.api_base.clone();
    // 결과(성공·오류 모두)에 요청 번호와 대상을 붙인다. 진행 중에 대상이 바뀌어도 앞 요청의 완료가 게시되므로
    // (d1 → d2 → d1에서 늦게 온 d2), 지금 대상의 마지막 요청 결과만 쓴다. 대상이 바뀐 뒤 그 결과가 오기 전에는 로딩이다.
    // `LocalResource`는 앞 요청이 끝나야 다음 요청을 보내므로, 느린 d2 중에 d1로 돌아오면 d2 완료(또는 타임아웃) 뒤에 d1을 부른다.
    // 같은 대상의 재시도는 요청 번호만 바뀌어 화면에 알리지 않으므로, 응답 전까지 이전 오류가 남는다.
    let request = StoredValue::new(0_u64);
    let initial = LocalResource::new(move || {
        let loading = target.get();
        let api_base = api_base.clone();
        let sent = request.get_value() + 1;
        request.set_value(sent);
        async move {
            let (id, draft_key) = loading.clone();
            (sent, loading, load_draft(api_base, id, draft_key).await)
        }
    });
    let current = move || {
        initial
            .get()
            .filter(|(sent, loaded, _)| *sent == request.get_value() && *loaded == target.get())
            .map(|(_, _, result)| result)
    };
    let login_url = config.login_url.clone();
    Effect::new(move |_| {
        if let Some(Err(ApiError::Unauthorized)) = current() {
            api::redirect_to_login(&login_url);
        }
    });
    let error = i18n.t("error.generic");
    let retry = i18n.t("retry");

    view! {
        <div class="max-w-4xl mx-auto py-8 px-4 sm:px-6 space-y-6">
            <a href=back_href class="inline-flex min-h-11 items-center gap-1.5 text-sm text-content-muted hover:text-content transition-colors">
                <Icon path=ARROW_LEFT />
                {i18n.t(back_label)}
            </a>
            <h1 class="sr-only">{i18n.t("posts.blog.edit_heading")}</h1>
            {move || match current() {
                None | Some(Err(ApiError::Unauthorized)) => view! { <LoadingStatus /> }.into_any(),
                Some(Err(_)) => view! {
                    <p role="alert" class="text-sm text-danger-text">{error.clone()}</p>
                    <button type="button" class="min-h-11 text-link" on:click=move |_| initial.refetch()>{retry.clone()}</button>
                }.into_any(),
                Some(Ok(draft)) => view! { <BlogEditor draft /> }.into_any(),
            }}
        </div>
    }
}

/// 저장에 쓰는 화면 상태. 모두 Copy라 타이머·클릭·비동기 작업이 함께 쓴다.
#[derive(Clone, Copy)]
struct Editor {
    api_base: StoredValue<String>,
    autosave: RwSignal<Autosave>,
    title: RwSignal<String>,
    body: LexxyRef,
    /// 저장 요청이 서버에 가 있는 동안 참. 편집기가 사라진 뒤에도 떠날 때의 저장이 앞 요청을 기다리도록 신호 밖에 둔다.
    in_flight: StoredValue<Arc<AtomicBool>>,
}

impl Editor {
    /// 지금 화면의 제목·본문. 편집기가 사라졌으면 빈 본문으로 덮지 않도록 `None`.
    fn fields(self) -> Option<PostPayload> {
        let body = lexxy_value(&self.body.get_untracked()?);
        Some(PostPayload {
            post: PostFields {
                title: self.title.try_get_untracked()?,
                body,
            },
        })
    }

    /// 저장 하나를 보내고 결과를 상태 기계에 돌려준다. `force`면 변경이 없어도 보낸다.
    /// 보낼 것이 없거나(진행 중·변경 없음) 화면이 사라졌으면 `None`.
    async fn save(self, force: bool) -> Option<(SaveRequest, Result<BlogPostSaved, ApiError>)> {
        let payload = self.fields()?;
        let request = self
            .autosave
            .try_update(|autosave| {
                if force {
                    autosave.mark_dirty();
                }
                autosave.tick()
            })
            .flatten()?;
        let api_base = self.api_base.get_value();
        let in_flight = self.in_flight.get_value();
        in_flight.store(true, Ordering::Relaxed);
        let result = send_save(&api_base, &request, &payload).await;
        in_flight.store(false, Ordering::Relaxed);
        // 401도 실패로만 남긴다(작성 중 본문을 잃지 않게 로그인으로 보내지 않는다).
        // Create의 네트워크·Decode 오류와 프록시 타임아웃(502·504·524)은 서버 커밋 여부가 불확실하므로 중복 생성을 막는다.
        let created_id = match (&request, &result) {
            (SaveRequest::Create, Ok(saved)) => Some(saved.id.clone()),
            _ => None,
        };
        let outcome = match (&request, &result) {
            (SaveRequest::Create, Ok(saved)) => SaveOutcome::Created {
                id: saved.id.clone(),
                saved_at: saved.saved_at.clone(),
            },
            (SaveRequest::Update { .. }, Ok(saved)) => SaveOutcome::Updated {
                saved_at: saved.saved_at.clone(),
            },
            (
                SaveRequest::Create,
                Err(
                    ApiError::Network(_)
                    | ApiError::Decode(_)
                    | ApiError::Status(502 | 504 | 524, _),
                ),
            ) => SaveOutcome::UncertainCreate,
            (
                _,
                Err(
                    ApiError::Unauthorized
                    | ApiError::NotFound
                    | ApiError::Invalid { .. }
                    | ApiError::Status(400..=499, _),
                ),
            ) => SaveOutcome::Rejected,
            (_, Err(_)) => SaveOutcome::Failed,
        };
        self.autosave
            .try_update(|autosave| autosave.finish(outcome))?;
        if let Some(id) = created_id {
            replace_with_edit_url(&id);
        }
        Some((request, result))
    }

    /// 편집기를 버릴 때 할 일. 지금 값을 동기로 읽어 둔다. 편집기가 이미 사라졌으면 `None`.
    /// 거절·일시 실패로 남은 변경과 진행 중인 갱신(실패할 수 있다)도 다시 보낸다. 같은 내용을 한 번 더 보내도 해가 없다.
    fn leave_plan(self) -> Option<Leave> {
        let in_flight = self.in_flight.try_get_value()?;
        let (id, request, unsavable) = self.autosave.try_with_untracked(|a| {
            // shortcut: 진행 중인 생성은 응답의 id를 받을 곳이 없고, 불확실한 생성은 다시 보내면 중복될 수 있어 보내지 않는다.
            // 그 뒤의 입력은 잃으므로 알리기만 한다. 생성 응답을 편집기 밖에 남기면 이어서 저장할 수 있다.
            if a.create_uncertain() || (a.creating() && a.dirty()) {
                return (None, None, true);
            }
            if a.creating() {
                return (None, None, false);
            }
            let unsaved = a.dirty() || a.saving() || *a.status() == SaveStatus::Failed;
            let request = unsaved.then(|| {
                a.id()
                    .map_or(SaveRequest::Create, |id| SaveRequest::Update {
                        id: id.to_owned(),
                    })
            });
            (a.id().map(str::to_owned), request, false)
        })?;
        if unsavable {
            return Some(Leave::Unsavable { in_flight });
        }
        if request.is_none() && !in_flight.load(Ordering::Relaxed) {
            return Some(Leave::Nothing);
        }
        let save = match request {
            Some(request) => Some((request, self.fields()?)),
            None => None,
        };
        Some(Leave::Save {
            id,
            save,
            api_base: self.api_base.try_get_value()?,
            in_flight,
        })
    }

    /// 진행 중인 저장(생성·갱신)이 끝나길 기다린다. 취소하지 않는다. 화면이 사라지면 거짓.
    async fn settle(self) -> bool {
        loop {
            match self.autosave.try_with_untracked(Autosave::saving) {
                Some(true) => sleep(50).await,
                Some(false) => return true,
                None => return false,
            }
        }
    }
}

/// 편집기를 버릴 때 할 일(`Editor::leave_plan`).
enum Leave {
    Nothing,
    /// 생성이 진행 중이거나 불확실해 보내지 못한 입력이 있다.
    /// 진행 중인 생성(`in_flight`)은 관리 목록 조회가 커밋을 기다릴 수 있도록 추적한다.
    Unsavable {
        in_flight: Arc<AtomicBool>,
    },
    /// 진행 중인 요청(자동저장·발행)이 끝나길 기다린 뒤 `save`가 있으면 보낸다.
    /// 그동안 같은 글(`id`)을 다시 열면 불러오기가 기다린다.
    Save {
        id: Option<String>,
        save: Option<(SaveRequest, PostPayload)>,
        api_base: String,
        in_flight: Arc<AtomicBool>,
    },
}

/// 떠난 편집기의 요청이 끝날 때까지 같은 글의 불러오기와 관리 목록 조회를 막는다. 사라질 때 푼다.
struct LeavingGuard(u64);

impl LeavingGuard {
    fn new(id: Option<String>) -> Self {
        let token = NEXT_LEAVING_TOKEN.replace(NEXT_LEAVING_TOKEN.get().wrapping_add(1));
        LEAVING.with_borrow_mut(|entries| entries.push((token, id)));
        Self(token)
    }
}

impl Drop for LeavingGuard {
    fn drop(&mut self) {
        LEAVING.with_borrow_mut(|entries| entries.retain(|(token, _)| *token != self.0));
    }
}

async fn send_save(
    api_base: &str,
    request: &SaveRequest,
    payload: &PostPayload,
) -> Result<BlogPostSaved, ApiError> {
    match request {
        SaveRequest::Create => {
            api::send_json_as(Method::Post, api_base, BLOG_POSTS_PATH, payload).await
        }
        SaveRequest::Update { id } => {
            api::send_json_as(Method::Patch, api_base, &blog_post_path(id, ""), payload).await
        }
    }
}

async fn sleep(ms: i32) {
    let promise = js_sys::Promise::new(&mut |resolve, _| {
        let _ = window().set_timeout_with_callback_and_timeout_and_arguments_0(&resolve, ms);
    });
    let _ = wasm_bindgen_futures::JsFuture::from(promise).await;
}

/// 새 글이 처음 저장되면(자동저장·미리보기 모두) 편집기에 머문 채 주소만 편집 경로로 바꾼다(라우터가 화면을 다시 만들지 않게).
fn replace_with_edit_url(id: &str) {
    let url = format!("/blog_posts/{}/edit", encode_component(id));
    if let Ok(history) = window().history() {
        let _ = history.replace_state_with_url(&JsValue::NULL, "", Some(&url));
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Submit {
    Preview,
    Publish,
}

#[component]
fn BlogEditor(draft: Draft) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let flash = use_context::<Flash>();
    let navigate = use_navigate();
    if draft.expired
        && let Some(flash) = flash
    {
        flash.push("notice", i18n.t("posts.blog.draft_expired"));
    }
    let editor = Editor {
        api_base: StoredValue::new(config.api_base.clone()),
        autosave: RwSignal::new(Autosave::new(draft.id.clone(), draft.dirty)),
        title: RwSignal::new(draft.title),
        body: LexxyRef::new(),
        in_flight: StoredValue::new(Arc::new(AtomicBool::new(false))),
    };
    let autosave = editor.autosave;
    // 미리보기·발행이 진행 중이면 자동저장을 멈추고 버튼을 막는다.
    let busy = RwSignal::new(false);
    let errors = RwSignal::new(Vec::<String>::new());

    let interval = use_context::<AutosaveInterval>().map_or(DEFAULT_INTERVAL_MS, |i| i.0);
    let tick = move || {
        if busy.get_untracked() {
            return;
        }
        leptos::task::spawn_local(async move {
            editor.save(false).await;
        });
    };
    match set_interval(tick, Duration::from_millis(interval.into())) {
        Ok(handle) => on_cleanup(move || handle.clear()),
        Err(error) => leptos::logging::error!("자동저장 타이머를 만들지 못했습니다: {error:?}"),
    }
    // 다른 화면으로 떠나거나 대상이 바뀌어 편집기를 버릴 때 마지막 변경을 한 번 저장하고, 실패하면 알린다(#1309).
    // 정리 함수는 신호를 버리기 전에 돌므로 여기서 제목·본문을 읽을 수 있다.
    // shortcut: 탭 닫기·새로고침·Rails 화면으로의 전체 이동은 정리 함수가 돌지 않아 저장하지 않는다(`pagehide` + keepalive가 후속).
    let leave_failed = i18n.t("posts.blog.leave_save_failed");
    let leave_unsavable = i18n.t("posts.blog.leave_unsavable");
    // 앱 안 이동은 위치 신호를 먼저 바꾸고 주소창은 새 화면을 그린 뒤 바꾼다(popstate는 주소창이 먼저다).
    // 어느 쪽이든 정리 시점의 위치 신호는 새 위치이므로 이것으로 비교한다. `replace_with_edit_url`은 라우터를 거치지 않아 바꾸지 않는다.
    let location = use_location();
    let route = move || {
        Some((
            location.pathname.try_get_untracked()?,
            location.search.try_get_untracked()?,
        ))
    };
    let opened_at = route();
    on_cleanup(move || {
        // shortcut: 위치가 그대로면 떠난 것이 아니라 앱이 통째로 내려가는 중(테스트의 unmount)으로 보고 저장하지 않는다.
        // 위치를 바꾸지 않고 편집기를 다시 그리는 경로가 생기면 그 입력은 알림 없이 사라지므로 그때 조건을 바꾼다.
        if route() == opened_at {
            return;
        }
        let Some(plan) = editor.leave_plan() else {
            return;
        };
        let (id, save, api_base, in_flight) = match plan {
            Leave::Nothing => return,
            Leave::Unsavable { in_flight } => {
                if let Some(flash) = flash {
                    flash.push("alert", leave_unsavable);
                }
                if in_flight.load(Ordering::Relaxed) {
                    let guard = LeavingGuard::new(None);
                    leptos::task::spawn_local(async move {
                        let _guard = guard;
                        while in_flight.load(Ordering::Relaxed) {
                            sleep(LEAVE_SAVE_POLL_MS as i32).await;
                        }
                    });
                }
                return;
            }
            Leave::Save {
                id,
                save,
                api_base,
                in_flight,
            } => (id, save, api_base, in_flight),
        };
        let guard = LeavingGuard::new(id);
        leptos::task::spawn_local(async move {
            let _guard = guard;
            // 앞 요청보다 먼저 커밋돼 옛 내용에 덮이지 않게 기다린다.
            while in_flight.load(Ordering::Relaxed) {
                sleep(50).await;
            }
            let Some((request, payload)) = save else {
                return;
            };
            if let Err(error) = send_save(&api_base, &request, &payload).await {
                leptos::logging::error!("편집기를 떠날 때 저장하지 못했습니다: {error:?}");
                if let Some(flash) = flash {
                    flash.push("alert", leave_failed);
                }
            }
        });
    });
    // 피드에서 넘긴 본문은 주기를 기다리지 않고 바로 초안으로 만든다(성공 시 주소도 편집 경로로 바꾼다).
    if draft.dirty {
        tick();
    }
    let mark_dirty = Callback::new(move |_| autosave.update(Autosave::mark_dirty));

    let i18n_submit = i18n.clone();
    let submit = move |kind: Submit| {
        if busy.get_untracked() {
            return;
        }
        busy.set(true);
        errors.set(Vec::new());
        let navigate = navigate.clone();
        let i18n = i18n_submit.clone();
        leptos::task::spawn_local(async move {
            let was_new = autosave.with_untracked(|a| a.id().is_none());
            if !editor.settle().await {
                // 앞 저장을 기다리는 사이 편집기를 떠났다. 발행은 보내지 않았다(변경은 떠날 때 저장한다).
                if kind == Submit::Publish
                    && let Some(flash) = flash
                {
                    flash.push("alert", i18n.t("posts.blog.leave_publish_failed"));
                }
                return;
            }
            // 첫 생성이 불확실하면 다시 만들지 않는다. 저장 여부를 목록에서 확인하게 한다.
            if autosave.try_with_untracked(Autosave::create_uncertain) == Some(true) {
                errors.try_set(vec![i18n.t("posts.blog.create_uncertain")]);
                busy.try_set(false);
                return;
            }
            let lost = i18n.t("posts.blog.leave_save_failed");
            let done = match kind {
                Submit::Preview => preview(editor, was_new).await,
                Submit::Publish => {
                    publish(editor, move || {
                        if let Some(flash) = flash {
                            flash.push("alert", lost);
                        }
                    })
                    .await
                }
            };
            // 편집기를 떠난 뒤 발행이 실패했으면 오류 상자 대신 알림으로 알린다.
            if kind == Submit::Publish
                && busy.try_get_untracked().is_none()
                && !matches!(done, Some(Done::Navigate { .. }))
                && let Some(flash) = flash
            {
                flash.push("alert", i18n.t("posts.blog.leave_publish_failed"));
            }
            match done {
                Some(Done::Navigate { permalink, notice }) => {
                    // 편집기를 떠난 뒤 늦게 도착한 응답은 현재 화면을 이동시키지 않는다. 발행 결과만 알린다.
                    let left = busy.try_get_untracked().is_none();
                    if (!left || kind == Submit::Publish)
                        && let Some(flash) = flash
                    {
                        flash.push("notice", i18n.t(notice));
                    }
                    if !left {
                        navigate(&permalink, NavigateOptions::default());
                    }
                }
                Some(Done::Stay(messages)) => {
                    errors.try_set(messages);
                    busy.try_set(false);
                }
                Some(Done::Failed) => {
                    // 발행·미리보기가 직접 보낸 생성이 불확실하게 끝났으면 일반 실패 대신 확인 방법을 안내한다.
                    let key =
                        if autosave.try_with_untracked(Autosave::create_uncertain) == Some(true) {
                            "posts.blog.create_uncertain"
                        } else {
                            "posts.post_form.submit_failed"
                        };
                    errors.try_set(vec![i18n.t(key)]);
                    busy.try_set(false);
                }
                None => {
                    busy.try_set(false);
                }
            }
        });
    };

    let status = {
        let i18n = i18n.clone();
        move || {
            let status = autosave.with(|a| a.status().clone());
            let text = i18n.t(status.message_key());
            match status {
                SaveStatus::Saved(saved_at) => format!("{text} {saved_at}"),
                _ => text,
            }
        }
    };
    let tags = if draft.tags.is_empty() {
        i18n.t("posts.blog.no_tags")
    } else {
        draft.tags.join(", ")
    };
    let state = i18n.t(if draft.published {
        "posts.blog.status_published"
    } else {
        "posts.blog.status_draft"
    });
    let submit_preview = submit.clone();
    let title_placeholder = i18n.t("posts.blog.title_placeholder");

    view! {
        <div class="space-y-5">
            {move || {
                let messages = errors.get();
                (!messages.is_empty()).then(|| view! {
                    <div role="alert" class="rounded-lg border border-danger-solid/20 bg-danger-solid/10 p-4 text-sm text-danger-text">
                        <ul class="list-disc list-inside space-y-1">
                            {messages.into_iter().map(|message| view! { <li>{message}</li> }).collect_view()}
                        </ul>
                    </div>
                })
            }}
            <div class="flex items-center justify-between gap-3">
                <p class="text-sm text-content-muted" aria-live="polite">{status}</p>
                <div class="flex items-center gap-2">
                    <button
                        type="button"
                        class=format!("{BUTTON} {SECONDARY}")
                        disabled=move || busy.get()
                        on:click=move |_| submit_preview(Submit::Preview)
                    >
                        {i18n.t("posts.blog.preview")}
                    </button>
                    <button
                        type="button"
                        class=format!("{BUTTON} {PUBLISH}")
                        disabled=move || busy.get()
                        on:click=move |_| submit(Submit::Publish)
                    >
                        {i18n.t("posts.blog.publish")}
                    </button>
                </div>
            </div>
            <input
                type="text"
                aria-label=title_placeholder.clone()
                placeholder=title_placeholder
                readonly=move || busy.get()
                class="w-full bg-transparent border-0 border-b border-input text-3xl font-bold text-content placeholder:text-content-muted focus:ring-0 focus:border-brand read-only:opacity-75"
                prop:value=move || editor.title.get()
                on:input=move |event| {
                    editor.title.set(event_target_value(&event));
                    mark_dirty.run(());
                }
            />
            // 미리보기·발행 중에는 본문 입력을 막는다(키보드 포함). 보낸 뒤의 입력은 발행 내용에 없다.
            <div
                inert=move || busy.get()
                class:pointer-events-none=move || busy.get()
                class:opacity-75=move || busy.get()
            >
                <LexxyEditor
                    initial_value=draft.body
                    placeholder=i18n.t("posts.blog.body_placeholder")
                    node_ref=editor.body
                    on_change=mark_dirty
                />
            </div>
            <div class="flex flex-wrap items-center justify-between gap-3 border-t border-border-subtle pt-4 text-sm text-content-muted">
                <span>{tags}</span>
                <span>{state}</span>
            </div>
        </div>
    }
}

/// 미리보기·발행의 결과.
enum Done {
    Navigate {
        permalink: String,
        notice: &'static str,
    },
    /// 편집기에 머문다. 검증 실패 문구가 있으면 오류 상자에 보인다.
    Stay(Vec<String>),
    /// 요청이 검증 외의 이유(네트워크·서버 오류)로 실패했다.
    Failed,
}

/// 검증 실패는 서버 문구를, 그 밖의 실패는 공통 실패 문구를 오류 상자에 보인다.
fn failed(error: ApiError) -> Done {
    match error {
        ApiError::Invalid { messages, .. } => Done::Stay(messages),
        _ => Done::Failed,
    }
}

/// 저장된 글은 PATCH 뒤 블로그 상세로, 새 글은 생성(뒤 바뀐 내용은 PATCH) 뒤 편집기에 머문다.
async fn preview(editor: Editor, was_new: bool) -> Option<Done> {
    let force = !was_new || editor.autosave.try_with_untracked(|a| a.id().is_none())?;
    let saved = match editor.save(force).await {
        Some((_, Err(error))) => return Some(failed(error)),
        Some((_, Ok(saved))) => Some(saved),
        // 생성이 이미 끝났고 바뀐 내용이 없다.
        None => None,
    };
    if was_new {
        let id = editor
            .autosave
            .try_with_untracked(|a| a.id().map(str::to_owned))??;
        replace_with_edit_url(&id);
        return Some(Done::Stay(Vec::new()));
    }
    Some(match saved.and_then(|saved| saved.permalink) {
        Some(permalink) => Done::Navigate {
            permalink,
            notice: "posts.blog.updated",
        },
        None => Done::Stay(Vec::new()),
    })
}

/// (새 글이면 생성 뒤) 현재 제목·본문으로 발행한다.
/// 편집기를 떠난 뒤 발행이 실패하면 떠날 때의 저장 대신 그 내용을 한 번 저장하고, 그것도 실패하면 `lost`를 부른다.
async fn publish(editor: Editor, lost: impl FnOnce()) -> Option<Done> {
    if editor.autosave.try_with_untracked(|a| a.id().is_none())?
        && let Some((_, Err(error))) = editor.save(true).await
    {
        return Some(failed(error));
    }
    let id = editor
        .autosave
        .try_with_untracked(|a| a.id().map(str::to_owned))??;
    let payload = editor.fields()?;
    let api_base = editor.api_base.get_value();
    let in_flight = editor.in_flight.get_value();
    let path = blog_post_path(&id, "/publish");
    // 발행이 지금 내용을 보내므로, 성공해 이동할 때 떠날 때의 저장이 (첫 발행으로 바뀐) 예전 slug로 다시 보내지 않게 한다.
    // 진행 중 표시는 떠날 때의 저장과 같은 글 다시 열기가 이 요청을 기다리게 한다.
    editor.autosave.try_update(Autosave::sent_elsewhere)?;
    in_flight.store(true, Ordering::Relaxed);
    let done =
        match api::send_json_as::<BlogPostPublished, _>(Method::Patch, &api_base, &path, &payload)
            .await
        {
            Ok(published) => Done::Navigate {
                permalink: published.permalink,
                notice: "posts.blog.published",
            },
            Err(error) => {
                if editor.autosave.try_update(Autosave::mark_dirty).is_none() {
                    let request = SaveRequest::Update { id };
                    if let Err(error) = send_save(&api_base, &request, &payload).await {
                        leptos::logging::error!(
                            "발행에 실패한 내용을 저장하지 못했습니다: {error:?}"
                        );
                        lost();
                    }
                }
                failed(error)
            }
        };
    in_flight.store(false, Ordering::Relaxed);
    Some(done)
}
