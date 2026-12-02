//! 클라이언트 라우팅으로 경로가 바뀌면 meta 계약(`GET /meta?path=`)으로 문서 제목과 설명을 갱신한다.
//! 첫 화면의 `<head>`는 셸 서빙 쪽이 같은 계약으로 렌더링한다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_location;

use crate::api;
use crate::config::Config;
use crate::types::Meta;

pub fn meta_path(pathname: &str) -> String {
    format!("/meta?path={}", api::encode_component(pathname))
}

pub fn apply(meta: &Meta) {
    let Some(document) = web_sys::window().and_then(|w| w.document()) else {
        return;
    };
    document.set_title(&meta.title);
    if let Ok(Some(tag)) = document.query_selector(r#"meta[name="description"]"#) {
        let _ = tag.set_attribute("content", meta.description.as_deref().unwrap_or_default());
    }
}

#[component]
pub fn MetaSync() -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let location = use_location();
    // LocalResource는 경로가 바뀌면 진행 중인 이전 로드를 폐기한다.
    let meta = LocalResource::new(move || {
        let path = meta_path(&location.pathname.get());
        let api_base = config.api_base.clone();
        async move { api::get::<Meta>(&api_base, &path).await }
    });
    Effect::new(move |_| {
        if let Some(Ok(meta)) = meta.get() {
            apply(&meta);
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encodes_the_spa_path_as_query_value() {
        assert_eq!(
            meta_path("/tag/ruby on rails"),
            "/meta?path=%2Ftag%2Fruby%20on%20rails"
        );
    }
}
