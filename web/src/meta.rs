//! 클라이언트 라우팅으로 경로가 바뀌면 meta 계약(`GET /meta?path=`)으로 문서 제목과 설명을 갱신한다.
//! 첫 화면의 `<head>`는 셸 서빙 쪽이 같은 계약으로 렌더링한다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos::task::spawn_local;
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
    Effect::new(move |_| {
        let pathname = location.pathname.get();
        let path = meta_path(&pathname);
        let api_base = config.api_base.clone();
        spawn_local(async move {
            // 응답 전에 다른 경로로 이동했으면 늦게 온 meta를 버린다.
            if let Ok(meta) = api::get::<Meta>(&api_base, &path).await
                && location.pathname.get_untracked() == pathname
            {
                apply(&meta);
            }
        });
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
