//! 기사 등록 화면. 예전 Rails 등록 화면과 폼(지금은 삭제됨)의 구성·순서·문구를 옮겼다.
//! Rails와 다른 점: 버튼·링크는 터치 영역 기준(44px)에 맞춰 min-h-11, 그라데이션은 success 토큰,
//! URL 입력은 오류 때 aria-invalid를 단다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_navigate;

use crate::api::{self, ApiError};
use crate::components::flash_messages::Flash;
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::SubmittedArticle;

const INPUT: &str = "block shadow-sm rounded-md border px-3 py-2 mt-2 w-full bg-app text-content placeholder:text-content-muted focus:outline-none focus:ring-2 focus:border-transparent transition-colors duration-200";
const SUBMIT: &str = "whitespace-nowrap items-center justify-center transition-colors disabled:pointer-events-none disabled:opacity-50 focus-visible:outline-none focus-visible:ring-1 focus-visible:ring-brand px-4 py-2 min-h-11 text-base shadow w-full sm:w-auto rounded-md bg-brand-solid hover:bg-brand-solid-hover text-brand-foreground inline-block font-medium cursor-pointer focus:outline-none focus:ring-2 focus:ring-brand focus:ring-offset-2 focus:ring-offset-app";
const BACK_LINK: &str = "whitespace-nowrap focus-visible:outline-none focus-visible:ring-1 focus-visible:ring-brand min-h-11 text-base shadow inline-flex items-center justify-center rounded-xl px-4 py-2.5 border border-border-muted bg-surface/80 hover:bg-surface-hover text-content font-semibold transition-all focus:outline-none focus:ring-2 focus:ring-brand focus:ring-offset-2 focus:ring-offset-app";

/// 등록은 서버가 요청 안에서 원문을 가져온다(리다이렉트 4회까지, 회마다 연결 5초·응답 10초).
/// 공통 15초로 끊으면 저장이 끝날 요청도 실패로 보이므로 서버 최악치(약 75초)보다 길게 둔다.
const SUBMIT_TIMEOUT_MS: u32 = 90_000;

/// 오류 상자 문구와 URL 입력 아래 문구.
#[derive(Clone, Debug, Default, PartialEq)]
struct FormErrors {
    messages: Vec<String>,
    url_messages: Vec<String>,
}

/// 제출 결과로 화면이 할 일.
#[derive(Debug, PartialEq)]
enum Outcome {
    /// 기사로 이동하고 `notice`(로케일 키) 알림을 띄운다.
    Moved {
        path: String,
        notice: &'static str,
    },
    Login,
    Errors(FormErrors),
}

fn outcome(result: Result<SubmittedArticle, ApiError>, t: impl Fn(&str) -> String) -> Outcome {
    let error = match result {
        Ok(article) => {
            let notice = if article.status == "exists" {
                "articles.create.already_exists"
            } else {
                "articles.create.success"
            };
            return Outcome::Moved {
                path: api::article_path(&article.slug, ""),
                notice,
            };
        }
        Err(ApiError::Unauthorized) => return Outcome::Login,
        Err(error) => error,
    };
    let (messages, url_messages) = match error {
        ApiError::Invalid {
            messages,
            mut fields,
        } => {
            let url_messages = fields.remove("url").unwrap_or_default();
            if messages.is_empty() {
                (vec![t("articles.form.submit_failed")], url_messages)
            } else {
                (messages, url_messages)
            }
        }
        ApiError::RateLimited(message) => (vec![message], Vec::new()),
        // 서버가 등록을 마쳤을 수 있다. 같은 URL을 다시 내면 등록된 글로 이동한다는 문구를 띄운다.
        ApiError::Network(_) | ApiError::Decode(_) | ApiError::Status(408 | 500..=599, _) => {
            (vec![t("articles.form.submit_uncertain")], Vec::new())
        }
        _ => (vec![t("articles.form.submit_failed")], Vec::new()),
    };
    Outcome::Errors(FormErrors {
        messages,
        url_messages,
    })
}

#[component]
pub fn ArticleNew() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let config = expect_context::<Arc<Config>>();
    let flash = expect_context::<Flash>();
    let navigate = use_navigate();
    let url = RwSignal::new(String::new());
    let errors = RwSignal::new(FormErrors::default());

    let api_base = config.api_base.clone();
    let submit = Action::new_local(move |url: &String| {
        let api_base = api_base.clone();
        let body = serde_json::json!({ "article": { "url": url } });
        async move {
            api::send_json_with_timeout::<SubmittedArticle, _>(
                &api_base,
                "/articles",
                &body,
                SUBMIT_TIMEOUT_MS,
            )
            .await
        }
    });
    let login_url = config.login_url.clone();
    let done_i18n = i18n.clone();
    Effect::new(move |_| {
        let Some(result) = submit.value().get() else {
            return;
        };
        match outcome(result, |key| done_i18n.t(key)) {
            Outcome::Moved { path, notice } => {
                flash.push("notice", done_i18n.t(notice));
                navigate(&path, Default::default());
            }
            Outcome::Login => api::redirect_to_login(&login_url),
            Outcome::Errors(form_errors) => errors.set(form_errors),
        }
    });

    let on_submit = move |event: leptos::ev::SubmitEvent| {
        event.prevent_default();
        if !submit.pending().get_untracked() {
            errors.set(FormErrors::default());
            submit.dispatch(url.get_untracked());
        }
    };
    let heading_i18n = i18n.clone();
    let error_box = move || {
        let messages = errors.get().messages;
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
    let has_url_error = move || !errors.read().url_messages.is_empty();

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
            <div class="border text-content relative overflow-hidden rounded-2xl border-border-strong/70 bg-app/70 shadow-2xl p-5 sm:p-7 lg:p-8 backdrop-blur-sm">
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
                                    .url_messages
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

    fn t(key: &str) -> String {
        key.to_string()
    }

    fn errors(messages: &[&str], url_messages: &[&str]) -> Outcome {
        let owned = |v: &[&str]| v.iter().map(|s| s.to_string()).collect();
        Outcome::Errors(FormErrors {
            messages: owned(messages),
            url_messages: owned(url_messages),
        })
    }

    fn submitted(slug: &str, status: &str) -> Result<SubmittedArticle, ApiError> {
        Ok(SubmittedArticle {
            slug: slug.into(),
            status: status.into(),
        })
    }

    #[test]
    fn moves_to_the_article_with_a_notice() {
        assert_eq!(
            outcome(submitted("ruby-3-4", "created"), t),
            Outcome::Moved {
                path: "/articles/ruby-3-4".into(),
                notice: "articles.create.success"
            }
        );
        assert_eq!(
            outcome(submitted("ruby-3-4", "exists"), t),
            Outcome::Moved {
                path: "/articles/ruby-3-4".into(),
                notice: "articles.create.already_exists"
            }
        );
    }

    #[test]
    fn unauthorized_goes_to_login() {
        assert_eq!(outcome(Err(ApiError::Unauthorized), t), Outcome::Login);
    }

    #[test]
    fn splits_server_messages_and_falls_back_to_submit_failed() {
        let invalid = |messages: Vec<String>| ApiError::Invalid {
            messages,
            fields: [("url".into(), vec!["b".into()])].into(),
        };
        assert_eq!(
            outcome(Err(invalid(vec!["a".into()])), t),
            errors(&["a"], &["b"])
        );
        assert_eq!(
            outcome(Err(invalid(vec![])), t),
            errors(&["articles.form.submit_failed"], &["b"])
        );
        assert_eq!(
            outcome(Err(ApiError::RateLimited("잠시 후".into())), t),
            errors(&["잠시 후"], &[])
        );
        assert_eq!(
            outcome(Err(ApiError::Status(403, None)), t),
            errors(&["articles.form.submit_failed"], &[])
        );
    }

    /// 서버가 저장을 마쳤을 수 있는 실패는 재제출을 안내하는 문구다.
    #[test]
    fn uncertain_failures_use_the_uncertain_message() {
        for error in [
            ApiError::Network("timeout".into()),
            ApiError::Decode("slug".into()),
            ApiError::Status(408, None),
            ApiError::Status(502, None),
        ] {
            assert_eq!(
                outcome(Err(error), t),
                errors(&["articles.form.submit_uncertain"], &[])
            );
        }
    }
}
