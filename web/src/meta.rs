//! Rails가 첫 응답의 `<head>`를 채운다. 이후 경로의 메타데이터는 `/meta` 계약에서 가져온다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_location;
use wasm_bindgen::{JsCast, JsValue};
use web_sys::js_sys::{Function, Object, Reflect};
use web_sys::{Document, HtmlHeadElement};

use crate::api;
use crate::config::Config;
use crate::types::Meta;

pub fn meta_path(pathname: &str) -> String {
    format!("/meta?path={}", api::encode_component(pathname))
}

// og:site_name, og:locale, twitter:card, twitter:site 등 사이트 공통 태그는 유지한다.
const PAGE_TAGS: &str = concat!(
    "link[rel=canonical], meta[name=description], meta[name=keywords], meta[name=robots], ",
    "meta[property='og:title'], meta[property='og:description'], meta[property='og:type'], ",
    "meta[property='og:url'], meta[property='og:image'], meta[property^='article:'], ",
    "meta[name='twitter:title'], meta[name='twitter:description'], meta[name='twitter:image'], ",
    "script[type='application/ld+json'], meta[name='fediverse:creator']"
);

fn clear_page_tags(head: &HtmlHeadElement) {
    if let Ok(tags) = head.query_selector_all(PAGE_TAGS) {
        for index in 0..tags.length() {
            if let Some(tag) = tags.item(index)
                && let Err(error) = head.remove_child(&tag)
            {
                // 남으면 이전 경로의 canonical·noindex가 노출되므로 흔적을 남긴다.
                leptos::logging::warn!("Failed to remove page meta tag: {error:?}");
            }
        }
    }
}

/// 셸이 낸 검색 결과 ItemList JSON-LD를 지운다. 경로가 같아도 쿼리(검색어·페이지·탭)가 바뀌면 맞지 않는다.
/// `/meta` 계약은 검색을 돌리지 않아 ItemList를 다시 내지 않는다.
fn remove_item_lists(head: &HtmlHeadElement) {
    let Ok(scripts) = head.query_selector_all("script[type='application/ld+json']") else {
        return;
    };
    for index in 0..scripts.length() {
        if let Some(script) = scripts.item(index)
            && script
                .text_content()
                .is_some_and(|json| json.contains("ItemList"))
        {
            let _ = head.remove_child(&script);
        }
    }
}

/// `/meta` 실패 시 쓸 canonical. 쿼리·프래그먼트는 빼고 현재 경로만 쓴다(셸 서빙 쪽과 같은 규칙).
pub fn fallback_canonical(origin: &str, pathname: &str) -> String {
    format!("{origin}{pathname}")
}

fn apply_fallback(pathname: &str) {
    let document = document();
    let Some(head) = document.head() else { return };
    let origin = window().location().origin().unwrap_or_default();
    append_tag(
        &document,
        &head,
        "link",
        &[
            ("rel", "canonical"),
            ("href", &fallback_canonical(&origin, pathname)),
        ],
        None,
    );
}

fn append_tag(
    document: &Document,
    head: &HtmlHeadElement,
    kind: &str,
    attributes: &[(&str, &str)],
    text: Option<&str>,
) {
    if let Ok(tag) = document.create_element(kind) {
        for (name, value) in attributes {
            let _ = tag.set_attribute(name, value);
        }
        tag.set_text_content(text);
        let _ = head.append_child(&tag);
    }
}

pub fn apply(meta: &Meta) {
    let document = document();
    let Some(head) = document.head() else { return };
    clear_page_tags(&head);
    document.set_title(&meta.title);
    if let Some(root) = document.document_element() {
        let _ = root.set_attribute("lang", &meta.lang);
    }
    let add = |key: &str, name: &str, content: &str| {
        append_tag(
            &document,
            &head,
            "meta",
            &[(key, name), ("content", content)],
            None,
        );
    };
    append_tag(
        &document,
        &head,
        "link",
        &[("rel", "canonical"), ("href", &meta.canonical)],
        None,
    );
    add("name", "robots", &meta.robots);
    add("property", "og:title", &meta.title);
    add("property", "og:url", &meta.canonical);
    add("name", "twitter:title", &meta.title);
    if let Some(description) = &meta.description {
        add("name", "description", description);
        add("property", "og:description", description);
        add("name", "twitter:description", description);
    }
    if let Some(keywords) = &meta.keywords {
        add("name", "keywords", keywords);
    }
    if let Some(og) = &meta.og {
        add("property", "og:type", &og.page_type);
        if let Some(image) = &og.image {
            add("property", "og:image", image);
            add("name", "twitter:image", image);
        }
        if let Some(time) = &og.published_time {
            add("property", "article:published_time", time);
        }
        if let Some(time) = &og.modified_time {
            add("property", "article:modified_time", time);
        }
        for tag in &og.tag {
            add("property", "article:tag", tag);
        }
    }
    if let Some(creator) = &meta.fediverse_creator {
        add("name", "fediverse:creator", creator);
    }
    for data in &meta.json_ld {
        append_tag(
            &document,
            &head,
            "script",
            &[("type", "application/ld+json")],
            Some(&data.to_string()),
        );
    }
}

fn track_page_view(meta: &Meta, referrer: &str) {
    // 첫 방문은 서버의 gtag('config')가 기록한다. gtag가 없는 Trunk 개발 셸에서는 생략한다.
    let Ok(gtag) =
        Reflect::get(&window(), &JsValue::from_str("gtag")).and_then(JsCast::dyn_into::<Function>)
    else {
        return;
    };
    let data = Object::new();
    for (key, value) in [
        ("page_location", meta.canonical.as_str()),
        ("page_title", &meta.title),
        ("page_referrer", referrer),
    ] {
        let _ = Reflect::set(&data, &JsValue::from_str(key), &JsValue::from_str(value));
    }
    let _ = gtag.call3(
        &JsValue::UNDEFINED,
        &"event".into(),
        &"page_view".into(),
        &data,
    );
}

#[component]
pub fn MetaSync() -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let location = use_location();
    let initial_path = location.pathname.get_untracked();
    let initial_url = window().location().href().unwrap_or_default();
    let server_meta = document()
        .query_selector("link[rel=canonical]")
        .ok()
        .flatten()
        .is_some();
    let requested = RwSignal::new((!server_meta).then(|| initial_path.clone()));
    let service_name = config.service_name.clone();
    let meta = LocalResource::new(move || {
        let pathname = requested.get();
        let api_base = config.api_base.clone();
        async move {
            let pathname = pathname?;
            let result = api::get::<Meta>(&api_base, &meta_path(&pathname)).await;
            Some((pathname, result))
        }
    });
    Effect::new(move |previous: Option<String>| {
        let path = location.pathname.get();
        if previous.as_ref().is_some_and(|previous| previous != &path) {
            // 로딩 중에도 이전 기사의 canonical·noindex·JSON-LD를 노출하지 않는다.
            if let Some(head) = document().head() {
                clear_page_tags(&head);
            }
            document().set_title(&service_name);
            requested.set(Some(path.clone()));
        }
        path
    });
    Effect::new(move |previous: Option<String>| {
        let query = location.search.get();
        if previous.is_some_and(|previous| previous != query)
            && let Some(head) = document().head()
        {
            remove_item_lists(&head);
        }
        query
    });
    Effect::new(move |previous: Option<(String, String)>| {
        let (mut last_path, mut referrer) =
            previous.unwrap_or_else(|| (initial_path.clone(), initial_url.clone()));
        if let Some(Some((path, result))) = meta.get()
            && requested.get_untracked().as_ref() == Some(&path)
        {
            match result {
                Ok(meta) => {
                    apply(&meta);
                    if path != last_path {
                        track_page_view(&meta, &referrer);
                        last_path = path;
                        referrer = meta.canonical;
                    }
                }
                Err(error) => {
                    // api.rs는 404·401을 기록하지 않으므로 여기서 남긴다. 제목은 이동 시 서비스 이름으로 둔다.
                    leptos::logging::warn!("Failed to load meta for {path}: {error:?}");
                    apply_fallback(&path);
                    // 실패한 경로도 지나간 것으로 기록해, 이전 경로로 돌아올 때 page_view가 빠지지 않게 한다.
                    last_path = path;
                }
            }
        }
        (last_path, referrer)
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fallback_canonical_uses_origin_and_path_only() {
        assert_eq!(
            fallback_canonical("https://ruby-news.dev", "/articles/ruby-3-4"),
            "https://ruby-news.dev/articles/ruby-3-4"
        );
    }

    #[test]
    fn encodes_the_spa_path_as_query_value() {
        assert_eq!(
            meta_path("/tag/ruby on rails"),
            "/meta?path=%2Ftag%2Fruby%20on%20rails"
        );
    }
}
