//! 검색 화면 Google 탭. 예전 Rails Google 검색 컴포넌트와 Stimulus 컨트롤러(지금은 삭제됨)를 옮겼다.

use std::cell::{Cell, RefCell};
use std::sync::Arc;
use std::time::Duration;

use js_sys::{Function, Object, Promise, Reflect};
use leptos::prelude::*;
use wasm_bindgen::{JsCast, JsValue};
use wasm_bindgen_futures::JsFuture;

use crate::api::encode_component;
use crate::config::{Config, DEFAULT_GOOGLE_CSE_ID};
use crate::i18n::I18n;

const SCRIPT_ID: &str = "google-programmable-search-script";
const DEFAULT_GNAME_PREFIX: &str = "ruby-news-programming-search";

thread_local! {
    /// 여러 탭이 같은 스크립트 로드를 기다리도록 공유한다(JS의 `googleSearchPromise`).
    static LOADING: RefCell<Option<(String, Promise)>> = const { RefCell::new(None) };
    static GNAME_COUNTER: Cell<u32> = const { Cell::new(0) };
}

#[derive(Clone, Copy, PartialEq)]
enum State {
    Loading,
    Ready,
    Failed,
}

fn get(target: &JsValue, key: &str) -> Option<JsValue> {
    Reflect::get(target, &key.into())
        .ok()
        .filter(|value| !value.is_undefined() && !value.is_null())
}

fn call(target: &JsValue, method: &str, arg: &JsValue) -> Result<JsValue, JsValue> {
    get(target, method)
        .ok_or_else(|| JsValue::from_str(method))?
        .unchecked_into::<Function>()
        .call1(target, arg)
}

/// `window.google.search.cse.element`
fn cse_element() -> Option<JsValue> {
    ["google", "search", "cse", "element"]
        .into_iter()
        .try_fold(JsValue::from(window()), |value, key| get(&value, key))
}

fn remove_script() {
    if let Some(script) = document().get_element_by_id(SCRIPT_ID) {
        script.remove();
    }
}

/// `cse.js`를 한 번만 넣고, 로드가 끝나면(`__gcse.callback`) 풀리는 Promise를 돌려준다.
fn load_google_search(engine_id: &str) -> Promise {
    if cse_element().is_some() {
        return Promise::resolve(&JsValue::UNDEFINED);
    }
    if let Some((loaded_id, promise)) = LOADING.with_borrow(Clone::clone)
        && loaded_id == engine_id
    {
        return promise;
    }
    let promise = Promise::new(&mut |resolve, reject| {
        let gcse = Object::new();
        let _ = Reflect::set(&gcse, &"parsetags".into(), &"explicit".into());
        let _ = Reflect::set(&gcse, &"callback".into(), &resolve);
        let _ = Reflect::set(&window(), &"__gcse".into(), &gcse);

        remove_script();
        let document = document();
        let Ok(script) = document.create_element("script") else {
            let _ = reject.call0(&JsValue::NULL);
            return;
        };
        script.set_id(SCRIPT_ID);
        let _ = script.set_attribute("async", "");
        let _ = script.set_attribute(
            "src",
            &format!(
                "https://cse.google.com/cse.js?cx={}",
                encode_component(engine_id)
            ),
        );
        let _ = Reflect::set(&script, &"onerror".into(), &reject);
        if let Some(head) = document.head() {
            let _ = head.append_child(&script);
        }
    });
    LOADING.set(Some((engine_id.to_string(), promise.clone())));
    promise
}

/// 로드가 실패하면 공유 Promise와 스크립트를 지워 다음 렌더가 다시 시도하게 한다.
fn forget_failed_load(failed: &Promise) {
    let is_same = LOADING.with_borrow(|current| {
        current
            .as_ref()
            .is_some_and(|(_, promise)| Object::is(promise, failed))
    });
    if is_same {
        LOADING.set(None);
        remove_script();
    }
}

/// 테스트 격리용: 공유 로드와 스크립트를 잊는다. 앞 테스트의 로드가 성공(풀린 Promise)했거나
/// 끝나지 않은 채 남으면, 다음 테스트가 `window.google` 없이 그 Promise를 재사용하게 된다.
#[doc(hidden)]
pub fn reset_loader_for_tests() {
    LOADING.set(None);
    remove_script();
}

fn render_results(container: &JsValue, gname: &str, query: &str) -> Result<(), JsValue> {
    let element = cse_element().ok_or_else(|| JsValue::from_str("cse"))?;
    let options = Object::new();
    let attributes = Object::new();
    Reflect::set(&attributes, &"linkTarget".into(), &"_blank".into())?;
    Reflect::set(&options, &"div".into(), container)?;
    Reflect::set(&options, &"tag".into(), &"searchresults-only".into())?;
    Reflect::set(&options, &"gname".into(), &gname.into())?;
    Reflect::set(&options, &"attributes".into(), &attributes)?;
    call(&element, "render", &options)?;
    if !query.is_empty() {
        let search = call(&element, "getElement", &gname.into())?;
        call(&search, "execute", &query.into())?;
    }
    Ok(())
}

fn cleanup_element(gname: &str) {
    let search = cse_element().and_then(|element| call(&element, "getElement", &gname.into()).ok());
    if let Some(search) = search {
        // CSE 내부 상태가 이미 해제된 경우는 무시한다.
        let _ = call(&search, "cleanup", &JsValue::UNDEFINED);
    }
}

#[component]
pub fn GoogleSearch(query: String, #[prop(default = 10_000)] timeout_ms: u32) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let config = use_context::<Arc<Config>>();
    let engine_id = config
        .as_ref()
        .and_then(|cfg| cfg.search.google_cse_id())
        .unwrap_or(DEFAULT_GOOGLE_CSE_ID)
        .to_string();
    let gname_prefix = config
        .as_ref()
        .map(|cfg| cfg.search.gname_prefix(&cfg.service_name))
        .unwrap_or_else(|| DEFAULT_GNAME_PREFIX.to_string());
    let gname = GNAME_COUNTER.with(|counter| {
        counter.set(counter.get() + 1);
        format!("{gname_prefix}-{}", counter.get())
    });
    let state = RwSignal::new(State::Loading);
    let container = NodeRef::<leptos::html::Div>::new();

    let timeout = set_timeout(
        move || state.set(State::Failed),
        Duration::from_millis(timeout_ms.into()),
    )
    .ok();

    let render_gname = gname.clone();
    leptos::task::spawn_local(async move {
        let promise = load_google_search(&engine_id);
        let loaded = JsFuture::from(promise.clone()).await;
        if loaded.is_err() {
            forget_failed_load(&promise);
        }
        // 언마운트됐거나 이미 타임아웃이면 그리지 않는다.
        if state.try_get_untracked() != Some(State::Loading) {
            return;
        }
        let Some(div) = container.get_untracked() else {
            return;
        };
        let rendered = loaded.and_then(|_| render_results(&div, &render_gname, &query));
        if let Some(timeout) = timeout {
            timeout.clear();
        }
        state.set(if rendered.is_ok() {
            State::Ready
        } else {
            State::Failed
        });
    });

    on_cleanup(move || {
        if let Some(timeout) = timeout {
            timeout.clear();
        }
        cleanup_element(&gname);
    });

    let error = i18n.t("articles.index.google.error");
    view! {
        <div>
            <p class="mb-6 text-content-secondary">{i18n.t("articles.index.google.description")}</p>
            <p role="status" class="text-content-muted" hidden=move || state.get() != State::Loading>
                {i18n.t("articles.index.google.loading")}
            </p>
            <div node_ref=container></div>
            <p role="alert" class="text-danger-text" hidden=move || state.get() != State::Failed>{error}</p>
        </div>
    }
}
