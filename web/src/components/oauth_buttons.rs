//! 로그인 화면의 OAuth 버튼 줄. 예전 Rails `Components::OauthButton::{Google,Apple,Github}`(지금은 삭제됨)의
//! 마크업·로고·클래스를 옮겼다. 브랜드 가이드라인을 따르느라 시맨틱 토큰 대신 지정 색을 쓴다.
//! Rails와 다른 점: Google·GitHub 버튼 높이를 터치 영역 기준(44px)에 맞춰 h-11로 올렸다.
//!
//! OmniAuth는 POST와 Rails CSRF 토큰을 요구하므로, 셸 head의 `csrf-param`·`csrf-token`·`spa-oauth` meta로
//! 일반 폼을 만든다(전체 페이지 제출).

use std::sync::Arc;

use leptos::prelude::*;

use crate::i18n::I18n;
use crate::types::OauthProvider;

const FORM: &str = "w-full sm:w-auto";

const GOOGLE: &str = "inline-flex w-full items-center justify-center gap-3 h-11 px-3 rounded-md cursor-pointer border border-[#747775] bg-white text-[#1F1F1F] font-medium text-sm leading-none hover:bg-[#F8F9FA] active:bg-[#F1F3F4] focus:outline-none focus:ring-2 focus:ring-[#4285F4] focus:ring-offset-2 dark:border-[#8E918F] dark:bg-[#131314] dark:text-[#E3E3E3] dark:hover:bg-[#1F1F1F]";
const APPLE: &str = "inline-flex w-full items-center justify-center gap-2 h-11 px-4 rounded-md cursor-pointer bg-black text-white font-medium text-[15px] leading-none hover:bg-[#1A1A1A] active:bg-[#2A2A2A] focus:outline-none focus:ring-2 focus:ring-white focus:ring-offset-2 focus:ring-offset-black dark:bg-white dark:text-black dark:hover:bg-[#F2F2F2] dark:focus:ring-black dark:focus:ring-offset-white";
const GITHUB: &str = "inline-flex h-11 w-full items-center justify-center gap-3 rounded-md border border-border-muted bg-surface px-3 text-sm font-medium leading-none text-content cursor-pointer hover:bg-surface-hover active:bg-surface-muted focus:outline-none focus:ring-2 focus:ring-brand focus:ring-offset-2 focus:ring-offset-app";

/// CSRF 필드 이름·값과 provider 목록. 하나라도 없거나 깨졌으면 `None`이다.
fn read_meta() -> Option<(String, String, Vec<OauthProvider>)> {
    let content = |name: &str| {
        document()
            .query_selector(&format!(r#"meta[name="{name}"]"#))
            .ok()
            .flatten()
            .and_then(|meta| meta.get_attribute("content"))
    };
    let (Some(param), Some(token), Some(oauth)) = (
        content("csrf-param"),
        content("csrf-token"),
        content("spa-oauth"),
    ) else {
        leptos::logging::warn!("로그인 셸의 csrf·spa-oauth meta가 없습니다");
        return None;
    };
    match serde_json::from_str(&oauth) {
        Ok(providers) => Some((param, token, providers)),
        Err(error) => {
            leptos::logging::warn!("spa-oauth meta를 읽지 못했습니다: {error}");
            None
        }
    }
}

fn logo(provider: &str) -> AnyView {
    match provider {
        "google_oauth2" => view! {
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="20" height="20" aria-hidden="true">
                <path d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z" fill="#4285F4" />
                <path d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z" fill="#34A853" />
                <path d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z" fill="#FBBC05" />
                <path d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z" fill="#EA4335" />
            </svg>
        }
        .into_any(),
        "apple" => view! {
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 170 170" width="18" height="18" aria-hidden="true" fill="currentColor">
                <path d="M150.37 130.25c-2.45 5.66-5.35 10.87-8.71 15.66-4.58 6.53-8.33 11.05-11.22 13.56-4.48 4.12-9.28 6.23-14.42 6.35-3.69 0-8.14-1.05-13.32-3.18-5.2-2.12-9.97-3.17-14.34-3.17-4.58 0-9.49 1.05-14.75 3.17-5.26 2.13-9.5 3.24-12.74 3.35-4.93.21-9.84-1.96-14.75-6.52-3.13-2.73-7.04-7.41-11.73-14.04-5.03-7.08-9.17-15.29-12.41-24.65-3.47-10.11-5.21-19.9-5.21-29.38 0-10.86 2.35-20.22 7.04-28.07 3.69-6.3 8.61-11.27 14.76-14.92 6.15-3.65 12.79-5.51 19.95-5.63 3.91 0 9.05 1.21 15.43 3.59 6.36 2.39 10.45 3.6 12.24 3.6 1.34 0 5.88-1.42 13.57-4.24 7.27-2.62 13.42-3.7 18.45-3.27 13.63 1.1 23.87 6.47 30.68 16.15-12.19 7.39-18.22 17.73-18.1 31 .11 10.34 3.86 18.94 11.23 25.77 3.34 3.17 7.07 5.62 11.22 7.36-.9 2.61-1.85 5.11-2.86 7.51zM119.11 7.24c0 8.1-2.96 15.67-8.86 22.67-7.12 8.32-15.73 13.13-25.07 12.37-.12-.97-.19-1.99-.19-3.07 0-7.78 3.39-16.1 9.4-22.91 3-3.45 6.82-6.31 11.45-8.6 4.62-2.25 8.99-3.5 13.1-3.71.12 1.08.17 2.17.17 3.24z" />
            </svg>
        }
        .into_any(),
        _ => view! {
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16" width="20" height="20" aria-hidden="true" fill="currentColor">
                <path d="M6.766 11.328c-2.063-.25-3.516-1.734-3.516-3.656 0-.781.281-1.625.75-2.188-.203-.515-.172-1.609.063-2.062.625-.078 1.468.25 1.968.703.594-.187 1.219-.281 1.985-.281.765 0 1.39.094 1.953.265.484-.437 1.344-.765 1.969-.687.218.422.25 1.515.046 2.047.5.593.766 1.39.766 2.203 0 1.922-1.453 3.375-3.547 3.64.531.344.89 1.094.89 1.954v1.625c0 .468.391.734.86.547C13.781 14.359 16 11.53 16 8.03 16 3.61 12.406 0 7.984 0 3.563 0 0 3.61 0 8.031a7.88 7.88 0 0 0 5.172 7.422c.422.156.828-.125.828-.547v-1.25c-.219.094-.5.156-.75.156-1.031 0-1.64-.562-2.078-1.609-.172-.422-.36-.672-.719-.719-.187-.015-.25-.093-.25-.187 0-.188.313-.328.625-.328.453 0 .844.281 1.25.86.313.452.64.655 1.031.655s.641-.14 1-.5c.266-.265.47-.5.657-.656" />
            </svg>
        }
        .into_any(),
    }
}

/// provider의 (버튼 클래스, 문구 키). 모르는 provider는 `None`.
fn style(provider: &str) -> Option<(&'static str, &'static str)> {
    match provider {
        "google_oauth2" => Some((GOOGLE, "sessions.new.continue_with_google")),
        "apple" => Some((APPLE, "sessions.new.continue_with_apple")),
        "github" => Some((GITHUB, "sessions.new.continue_with_github")),
        _ => None,
    }
}

#[component]
pub fn OauthButtons() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let Some((param, token, providers)) = read_meta() else {
        return ().into_any();
    };
    providers
        .into_iter()
        .filter_map(|OauthProvider { provider, url }| {
            let Some((class, label)) = style(&provider) else {
                leptos::logging::warn!("알 수 없는 OAuth provider: {provider}");
                return None;
            };
            Some(view! {
                <form method="post" action=url class=FORM>
                    <input type="hidden" name=param.clone() value=token.clone() />
                    <button type="submit" class=class>
                        {logo(&provider)}
                        <span>{i18n.t(label)}</span>
                    </button>
                </form>
            })
        })
        .collect_view()
        .into_any()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn styles_only_known_providers() {
        assert_eq!(
            style("github").map(|s| s.1),
            Some("sessions.new.continue_with_github")
        );
        assert_eq!(style("twitter"), None);
    }
}
