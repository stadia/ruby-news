//! Slack·Discord 연동 결과 화면(`/slack/result`, `/discord/result`). 예전 Rails `Views::Oauth::Result`(삭제됨)의
//! 카드 구성·순서(결과 카드 → 성공일 때만 알림 안내 카드 → 홈 링크)와 문구를 옮겼다.
//! 서버 상태가 없어 쿼리(`success`, `channel_name`, `error`)만 읽는다. 쿼리 값은 텍스트로만 그린다.
//! 문서 제목은 셸이 정하므로 건드리지 않는다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_query_map;

use crate::components::icon::{CHECK_CIRCLE, Icon, X_CIRCLE};
use crate::i18n::I18n;

const CARD: &str = "rounded-xl border border-border-muted bg-surface text-content shadow";

/// `provider`는 `slack` 또는 `discord`(경로표가 정적 Route로 제한한다).
#[component]
pub fn OauthResultPage(provider: &'static str) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let query = use_query_map();
    let success = query.with_untracked(|q| q.get("success").as_deref() == Some("true"));
    let channel = query
        .with_untracked(|q| q.get("channel_name"))
        .filter(|name| !name.is_empty());
    let error = query
        .with_untracked(|q| q.get("error"))
        .filter(|error| !error.is_empty());
    let name = match provider {
        "slack" => "Slack",
        _ => "Discord",
    };
    let vars = [("provider", name)];
    let title = i18n.t_with(
        if success {
            "oauth.result.success_title"
        } else {
            "oauth.result.failure_title"
        },
        &vars,
    );
    let message = if !success {
        i18n.t_with("oauth.result.failure_message", &vars)
    } else if let Some(channel) = channel {
        let kind = i18n.t(if provider == "slack" {
            "oauth.result.workspace"
        } else {
            "oauth.result.server"
        });
        i18n.t_with(
            "oauth.result.channel_connected",
            &[("channel", &channel), ("kind", &kind)],
        )
    } else {
        i18n.t_with("oauth.result.provider_connected", &vars)
    };

    view! {
        <div class="max-w-lg mx-auto mt-16 px-4 space-y-6">
            <div class=CARD>
                <div class="flex flex-col space-y-1.5 p-6">
                    <div class="flex items-center gap-3">
                        {if success {
                            view! { <Icon path=CHECK_CIRCLE class="w-8 h-8 text-success-text" /> }.into_any()
                        } else {
                            view! { <Icon path=X_CIRCLE class="w-8 h-8 text-danger-text" /> }.into_any()
                        }}
                        <h2 class="scroll-m-20 text-2xl font-bold tracking-tight text-content">{title}</h2>
                    </div>
                </div>
                <div class="p-6 pt-0 space-y-2">
                    <p class="text-content-secondary">{message}</p>
                    {error.filter(|_| !success).map(|error| view! {
                        <p class="text-sm text-danger-text bg-danger-solid/10 rounded px-3 py-2">{error}</p>
                    })}
                </div>
            </div>
            {success.then(|| view! {
                <div class=CARD>
                    <div class="flex flex-col space-y-1.5 p-6">
                        <h3 class="scroll-m-20 text-xl font-bold tracking-tight text-content">{i18n.t("oauth.result.notification_guide_heading")}</h3>
                    </div>
                    <div class="p-6 pt-0 space-y-3 text-sm text-content-secondary">
                        <p>{i18n.t_with("oauth.result.webhook_configured", &vars)}</p>
                        <p>{i18n.t("oauth.result.no_bot_required")}</p>
                    </div>
                </div>
            })}
            <div class="text-center">
                <a href="/" class="inline-flex min-h-11 items-center justify-center px-4 text-link underline-offset-4 hover:text-link-hover hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app rounded-md">
                    {i18n.t("oauth.result.back_to_home")}
                </a>
            </div>
        </div>
    }
}
