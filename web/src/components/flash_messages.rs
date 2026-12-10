//! 셸 head의 `meta[name=spa-flash]`로 받은 Rails flash와 화면이 `Flash::push`한 알림을 main 상단에 그린다.
//! Rails 레이아웃의 `Components::Flash`(RubyUI::Alert + AlertDescription)와 같은 구조·클래스다.

use leptos::prelude::*;
use leptos_router::hooks::use_location;
use serde::Deserialize;

#[derive(Clone, Debug, Deserialize, PartialEq, Eq)]
pub struct FlashMessage {
    #[serde(rename = "type")]
    pub kind: String,
    pub message: String,
}

/// 서버가 만든 JSON 배열을 읽는다. 잘못된 값은 알림 없이 기록만 남긴다.
pub fn parse_flash(json: &str) -> Vec<FlashMessage> {
    serde_json::from_str(json).unwrap_or_else(|error| {
        leptos::logging::warn!("spa-flash meta를 읽지 못했습니다: {error}");
        Vec::new()
    })
}

fn read_flash() -> Vec<FlashMessage> {
    document()
        .query_selector(r#"meta[name="spa-flash"]"#)
        .ok()
        .flatten()
        .and_then(|meta| meta.get_attribute("content"))
        .map(|content| parse_flash(&content))
        .unwrap_or_default()
}

const BASE: &str = "relative w-full ring-1 ring-inset rounded-lg px-4 py-4 text-sm mb-5";

// app/components/ruby_ui/alert/alert.rb#colors와 같다(notice→success, alert→destructive).
// Tailwind가 소스에서 클래스를 찾으므로 완성된 문자열로 둔다.
fn colors(kind: &str) -> &'static str {
    match kind {
        "notice" => "ring-success/20 bg-success/5 text-success-text",
        "alert" => "ring-destructive/20 bg-destructive/5 text-danger-text",
        "warning" => "ring-warning/20 bg-warning/5 text-warning-text",
        _ => "ring-border-strong bg-surface-muted/20 text-content",
    }
}

fn role(kind: &str) -> &'static str {
    if kind == "alert" { "alert" } else { "status" }
}

/// 화면이 띄우는 앱 알림. `FlashMessages`가 문맥으로 제공한다.
/// 각 항목의 `bool`은 다음 경로·쿼리 변경을 한 번 넘길지 여부다.
#[derive(Clone, Copy)]
pub struct Flash(RwSignal<Vec<(FlashMessage, bool)>>);

impl Flash {
    /// 등록 뒤 이동처럼 push 직후 화면을 바꾸는 경우를 위해, push한 알림은 첫 경로·쿼리 변경 뒤에도 남고
    /// 그다음 변경에서 사라진다.
    pub fn push(&self, kind: &str, message: String) {
        let flash = Self::message(kind, message);
        // Flash는 앱 수준 신호라 화면을 떠나도 남는다. 앱이 통째로 내려간 뒤(테스트의 unmount) 늦게 끝난 요청이 알려도 패닉하지 않게 한다.
        self.0.try_update(|messages| messages.push((flash, true)));
    }

    /// 같은 화면에서 다시 실패해도 알림이 쌓이지 않게, 떠 있는 알림을 이것 하나로 바꾼다.
    pub fn replace(&self, kind: &str, message: String) {
        self.0.set(vec![(Self::message(kind, message), true)]);
    }

    /// 현재 떠 있는 알림 중 지정한 문구의 alert가 있는지 확인한다(예: OAuth 실패 뒤 미확인 안내).
    pub fn has_alert(&self, message: &str) -> bool {
        self.0.with_untracked(|items| {
            items
                .iter()
                .any(|(item, _)| item.kind == "alert" && item.message == message)
        })
    }

    fn message(kind: &str, message: String) -> FlashMessage {
        FlashMessage {
            kind: kind.to_string(),
            message,
        }
    }
}

#[component]
pub fn FlashMessages() -> impl IntoView {
    let messages = RwSignal::new(
        read_flash()
            .into_iter()
            .map(|flash| (flash, false))
            .collect::<Vec<_>>(),
    );
    provide_context(Flash(messages));
    let location = use_location();
    let page = move || (location.pathname.get(), location.search.get());
    // Rails에서 flash가 다음 화면에 없는 것처럼, 클라이언트 이동(경로나 쿼리)이 있으면 사라진다.
    // 해시만 바뀌는 건 같은 화면 안의 이동이라 그대로 둔다.
    // 첫 실행 전에 이동이 끝날 수 있으므로 비교 기준은 마운트 시점 화면에서 시작한다.
    let initial_page = untrack(page);
    Effect::new(move |previous: Option<(String, String)>| {
        let current = page();
        if previous.unwrap_or_else(|| initial_page.clone()) != current
            && !messages.read_untracked().is_empty()
        {
            messages.update(|messages| {
                messages.retain(|(_, keep)| *keep);
                messages.iter_mut().for_each(|(_, keep)| *keep = false);
            });
        }
        current
    });
    view! {
        {move || {
            messages
                .get()
                .into_iter()
                .map(|(flash, _)| {
                    let class = format!("{BASE} {}", colors(&flash.kind));
                    view! {
                        <div role=role(&flash.kind) class=class>
                            <div class="text-sm [&_p]:leading-relaxed">{flash.message}</div>
                        </div>
                    }
                })
                .collect_view()
        }}
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_flash_array() {
        let flash = parse_flash(r#"[{"type":"notice","message":"계정이 삭제되었습니다."}]"#);

        assert_eq!(
            flash,
            vec![FlashMessage {
                kind: "notice".into(),
                message: "계정이 삭제되었습니다.".into()
            }]
        );
    }

    #[test]
    fn invalid_json_is_empty() {
        for json in ["", "not json", r#"{"type":"notice"}"#, r#"[{"type":1}]"#] {
            assert!(parse_flash(json).is_empty(), "{json}");
        }
    }

    #[test]
    fn alert_is_the_only_assertive_role() {
        assert_eq!(role("alert"), "alert");
        for kind in ["notice", "warning", "custom"] {
            assert_eq!(role(kind), "status", "{kind}");
        }
    }

    #[test]
    fn maps_flash_keys_to_alert_variants() {
        assert!(colors("notice").contains("bg-success/5"));
        assert!(colors("alert").contains("bg-destructive/5"));
        assert!(colors("warning").contains("bg-warning/5"));
        assert!(colors("custom").contains("bg-surface-muted/20"));
    }
}
