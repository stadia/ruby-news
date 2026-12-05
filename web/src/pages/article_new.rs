//! 기사 등록 화면. Rails `Views::Articles::New`·`Components::Articles::Form`과 같은 구성·클래스다.
//! RubyUI 버튼·링크의 h-10(40px)은 터치 영역 기준(44px)에 맞춰 min-h-11로 둔다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_navigate;

use crate::api::{self, ApiError};
use crate::components::flash_messages::Flash;
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::SubmittedArticle;

const INPUT: &str = "block shadow-sm rounded-md border px-3 py-2 mt-2 w-full bg-app text-content placeholder:text-content-muted focus:outline-none focus:ring-2 focus:border-transparent transition-colors duration-200";
const SUBMIT: &str = "whitespace-nowrap items-center justify-center transition-colors disabled:pointer-events-none disabled:opacity-50 focus-visible:outline-none focus-visible:ring-1 focus-visible:ring-ring px-4 py-2 min-h-11 text-base shadow w-full sm:w-auto rounded-md bg-brand-solid hover:bg-brand-solid-hover text-brand-foreground inline-block font-medium cursor-pointer focus:outline-none focus:ring-2 focus:ring-brand focus:ring-offset-2 focus:ring-offset-app";
const BACK_LINK: &str = "whitespace-nowrap focus-visible:outline-none focus-visible:ring-1 focus-visible:ring-ring min-h-11 text-base shadow inline-flex items-center justify-center rounded-xl px-4 py-2.5 border border-border-muted bg-surface/80 hover:bg-surface-hover text-content font-semibold transition-all focus:outline-none focus:ring-2 focus:ring-brand focus:ring-offset-2 focus:ring-offset-app";

/// 실패 응답을 (오류 상자 문구, URL 입력 아래 문구)로 나눈다. 서버 문구가 없으면 일반 오류 문구를 쓴다.
fn form_errors(error: ApiError, generic: String) -> (Vec<String>, Vec<String>) {
    match error {
        ApiError::Invalid {
            messages,
            url_messages,
        } if !messages.is_empty() => (messages, url_messages),
        ApiError::Invalid { url_messages, .. } => (vec![generic], url_messages),
        ApiError::RateLimited(message) => (vec![message], Vec::new()),
        _ => (vec![generic], Vec::new()),
    }
}

#[component]
pub fn ArticleNew() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let config = expect_context::<Arc<Config>>();
    let flash = expect_context::<Flash>();
    let navigate = use_navigate();
    let url = RwSignal::new(String::new());
    let errors = RwSignal::new((Vec::<String>::new(), Vec::<String>::new()));

    let api_base = config.api_base.clone();
    let submit = Action::new_local(move |url: &String| {
        let api_base = api_base.clone();
        let body = serde_json::json!({ "article": { "url": url } });
        async move { api::send_json::<SubmittedArticle, _>(&api_base, "/articles", &body).await }
    });
    let login_url = config.login_url.clone();
    let done_i18n = i18n.clone();
    Effect::new(move |_| match submit.value().get() {
        Some(Ok(article)) => {
            let key = if article.status == "exists" {
                "articles.create.already_exists"
            } else {
                "articles.create.success"
            };
            flash.push("notice", done_i18n.t(key));
            navigate(&api::article_path(&article.slug, ""), Default::default());
        }
        Some(Err(ApiError::Unauthorized)) => api::redirect_to_login(&login_url),
        Some(Err(error)) => errors.set(form_errors(error, done_i18n.t("error.generic"))),
        None => {}
    });

    let on_submit = move |event: leptos::ev::SubmitEvent| {
        event.prevent_default();
        if !submit.pending().get_untracked() {
            submit.dispatch(url.get_untracked());
        }
    };
    let heading_i18n = i18n.clone();
    let error_box = move || {
        let (messages, _) = errors.get();
        (!messages.is_empty()).then(|| {
            let count = messages.len().to_string();
            view! {
                <div id="error_explanation" role="alert" class="bg-danger-solid/10 text-danger-text px-3 py-2 font-medium rounded-md mt-3 border border-danger-solid/30">
                    <h2>{heading_i18n.t_with("articles.form.errors_heading", &[("count", &count)])}</h2>
                    <ul class="list-disc ml-6">
                        {messages.into_iter().map(|message| view! { <li>{message}</li> }).collect_view()}
                    </ul>
                </div>
            }
        })
    };
    let has_url_error = move || !errors.read().1.is_empty();

    view! {
        <section class="max-w-2xl mx-auto py-12 px-4 sm:px-6">
            <div class="mb-6 sm:mb-8">
                // RubyUI::Badge(variant: :emerald, size: :sm)
                <span class="inline-flex items-center rounded-md font-medium ring-1 ring-inset px-1.5 py-0.5 text-xs text-success-text bg-success/10 ring-success/20 mb-2 tracking-[0.22em] uppercase">
                    {i18n.t("articles.new.badge")}
                </span>
                <h1 class="scroll-m-20 font-bold tracking-tight text-content text-3xl sm:text-4xl">
                    {i18n.t("articles.new.heading")}
                </h1>
                <p class="mt-2 text-content-secondary/80 text-sm sm:text-base">{i18n.t("articles.new.subtitle")}</p>
            </div>
            <div class="border text-card-foreground relative overflow-hidden rounded-2xl border-border-strong/70 bg-app/70 shadow-2xl p-5 sm:p-7 lg:p-8 backdrop-blur-sm">
                // Rails의 rgba(16,185,129,0.16) 원형 그라데이션을 success 토큰으로 옮겼다.
                <div class="pointer-events-none absolute inset-0 bg-radial-[circle_at_top_right] from-success/16 to-transparent to-42%"></div>
                <div class="relative">
                    <form class="contents" on:submit=on_submit>
                        {error_box}
                        <div class="flex flex-col gap-2 my-5">
                            <label for="article_url" class="empty:hidden text-sm font-medium leading-none">
                                {i18n.t("activerecord.attributes.article.url")}
                            </label>
                            <input
                                type="text"
                                id="article_url"
                                name="article[url]"
                                bind:value=url
                                aria-invalid=move || has_url_error().then_some("true")
                                class=move || {
                                    let state = if has_url_error() {
                                        "border-danger-text focus:ring-danger-solid"
                                    } else {
                                        "border-input focus:ring-brand"
                                    };
                                    format!("{INPUT} {state}")
                                }
                            />
                            {move || {
                                errors
                                    .get()
                                    .1
                                    .into_iter()
                                    .map(|message| view! { <p class="empty:hidden text-sm font-medium text-danger-text">{message}</p> })
                                    .collect_view()
                            }}
                        </div>
                        <div class="inline">
                            <button type="submit" class=SUBMIT disabled=move || submit.pending().get()>
                                {i18n.t("articles.form.submit")}
                            </button>
                        </div>
                    </form>
                </div>
            </div>
            <div class="mt-5 flex items-center justify-end">
                <a href="/articles" class=BACK_LINK>{i18n.t("articles.new.back_to_list")}</a>
            </div>
        </section>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn splits_server_messages_and_falls_back_to_generic() {
        let generic = || "오류".to_string();
        assert_eq!(
            form_errors(
                ApiError::Invalid {
                    messages: vec!["a".into()],
                    url_messages: vec!["b".into()]
                },
                generic()
            ),
            (vec!["a".to_string()], vec!["b".to_string()])
        );
        assert_eq!(
            form_errors(
                ApiError::Invalid {
                    messages: vec![],
                    url_messages: vec!["b".into()]
                },
                generic()
            ),
            (vec!["오류".to_string()], vec!["b".to_string()])
        );
        assert_eq!(
            form_errors(ApiError::RateLimited("잠시 후".into()), generic()),
            (vec!["잠시 후".to_string()], vec![])
        );
        assert_eq!(
            form_errors(ApiError::Network("x".into()), generic()),
            (vec!["오류".to_string()], vec![])
        );
    }
}
