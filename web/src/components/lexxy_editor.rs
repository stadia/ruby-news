//! `<lexxy-editor>` 연결(Rails `lexxy_rich_textarea`). lexxy는 처음 쓸 때 CDN에서 한 번만 불러온다(Node·번들 없음).
//! 이미지 업로드는 지원하지 않는다. `attachments`를 끄면 기존 본문의 첨부(이미지)가 사라지므로 켜 둔 채
//! 새 파일만 `lexxy:file-accept`에서 거부하고, 툴바 업로드 버튼은 `app.css`가 숨긴다.

use std::cell::RefCell;
use std::sync::Arc;

use js_sys::{Promise, Reflect};
use leptos::html;
use leptos::prelude::*;
use wasm_bindgen::prelude::*;
use wasm_bindgen_futures::JsFuture;

use crate::i18n::I18n;

/// `?bundle`: 하위 의존성까지 한 파일로 받아 버전 범위로 흔들리지 않게 한다.
pub const LEXXY_MODULE_URL: &str = "https://esm.sh/@37signals/lexxy@1.0.4?bundle";
pub const LEXXY_CSS_URL: &str =
    "https://unpkg.com/@37signals/lexxy@1.0.4/dist/stylesheets/lexxy.css";

/// Rails `Components::Posts::BlogEditor#body_field`와 같은 클래스.
const EDITOR_CLASS: &str = "post-composer-editor lexxy-content w-full min-h-[520px] text-content";

pub type LexxyRef = NodeRef<html::Custom<&'static str>>;

#[wasm_bindgen(inline_js = r#"
export function import_module(url) { return import(url); }
export function lexxy_defined() { return customElements.get("lexxy-editor") !== undefined; }
"#)]
extern "C" {
    fn import_module(url: &str) -> Promise;
    fn lexxy_defined() -> bool;
}

/// lexxy 불러오기. `defined`가 참이면 건너뛰고, 아니면 `load`를 앱 수명 동안 한 번만 부른다.
/// 테스트는 네트워크 대신 가짜를 문맥으로 넣는다.
#[derive(Clone, Copy)]
pub struct LexxyLoader {
    pub defined: fn() -> bool,
    pub load: fn() -> Promise,
}

impl Default for LexxyLoader {
    fn default() -> Self {
        Self {
            defined: lexxy_defined,
            load: load_from_cdn,
        }
    }
}

thread_local! {
    static LOADING: RefCell<Option<Promise>> = const { RefCell::new(None) };
}

fn load_from_cdn() -> Promise {
    let document = document();
    if let (Ok(link), Some(head)) = (document.create_element("link"), document.head()) {
        let _ = link.set_attribute("rel", "stylesheet");
        let _ = link.set_attribute("href", LEXXY_CSS_URL);
        let _ = head.append_child(&link);
    }
    import_module(LEXXY_MODULE_URL)
}

// 실패해도 다시 시도하지 않는다(안내 문구가 새로고침을 권한다).
fn ensure_loaded(loader: LexxyLoader) -> Promise {
    if (loader.defined)() {
        return Promise::resolve(&JsValue::UNDEFINED);
    }
    LOADING.with_borrow_mut(|loading| loading.get_or_insert_with(loader.load).clone())
}

/// 테스트 격리용: 공유 로드를 잊는다.
#[doc(hidden)]
pub fn reset_lexxy_loader_for_tests() {
    LOADING.set(None);
}

/// 편집기 본문. lexxy가 올린 `value` 프로퍼티를 읽고, 아직 업그레이드 전이면 속성을 읽는다.
/// lexxy는 분리될 때 편집기를 비우고 직전 값을 `valueBeforeDisconnect`에 남기므로, 화면을 떠난 뒤에는 그 값을 읽는다.
/// 공개 API가 아닌 1.0.4의 구현 세부다. `LEXXY_MODULE_URL`을 올리면 이 동작이 그대로인지 확인한다.
pub fn lexxy_value(element: &web_sys::HtmlElement) -> String {
    let property = if element.is_connected() {
        "value"
    } else {
        "valueBeforeDisconnect"
    };
    Reflect::get(element, &property.into())
        .ok()
        .and_then(|value| value.as_string())
        .or_else(|| element.get_attribute("value"))
        .unwrap_or_default()
}

#[component]
pub fn LexxyEditor(
    /// 요소를 만들 때 `value` 속성으로 넣는다(lexxy가 연결될 때 읽는다).
    initial_value: String,
    placeholder: String,
    node_ref: LexxyRef,
    on_change: Callback<()>,
) -> impl IntoView {
    let failed = RwSignal::new(false);
    let loading = ensure_loaded(use_context::<LexxyLoader>().unwrap_or_default());
    leptos::task::spawn_local(async move {
        if let Err(error) = JsFuture::from(loading).await {
            leptos::logging::error!("lexxy를 불러오지 못했습니다: {error:?}");
            failed.try_set(true);
        }
    });
    let message = expect_context::<Arc<I18n>>().t("posts.blog.editor_load_failed");
    let editor = view! {
        <lexxy-editor
            node_ref=node_ref
            class=EDITOR_CLASS
            class:hidden=move || failed.get()
            toolbar="true"
            placeholder=placeholder
            autocomplete="off"
            value=initial_value
            on:input=move |_| on_change.run(())
        ></lexxy-editor>
    }
    .into_inner()
    .on(
        leptos::ev::Custom::new("lexxy:change"),
        move |_: web_sys::Event| on_change.run(()),
    )
    // 붙여넣기·끌어놓기·선택한 새 파일을 모두 거부한다.
    .on(
        leptos::ev::Custom::new("lexxy:file-accept"),
        |event: web_sys::Event| event.prevent_default(),
    );
    view! {
        {move || {
            failed
                .get()
                .then(|| view! { <p role="alert" class="text-sm text-danger-text">{message.clone()}</p> })
        }}
        {editor}
    }
}
