//! 셸 head의 `meta[name=spa-flash]`로 받은 Rails flash를 main 상단 알림으로 그린다.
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

#[component]
pub fn FlashMessages() -> impl IntoView {
    let messages = RwSignal::new(read_flash());
    let location = use_location();
    let page = move || (location.pathname.get(), location.search.get());
    let initial_page = untrack(page);
    // Rails에서 flash가 다음 화면에 없는 것처럼, 클라이언트 이동(경로나 쿼리)이 있으면 사라진다.
    // 해시만 바뀌는 건 같은 화면 안의 이동이라 그대로 둔다.
    Effect::new(move |_| {
        if page() != initial_page && !messages.read_untracked().is_empty() {
            messages.set(Vec::new());
        }
    });
    view! {
        {move || {
            messages
                .get()
                .into_iter()
                .map(|flash| {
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
