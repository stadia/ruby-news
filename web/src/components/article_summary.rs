//! 기사 상세 본문(Rails `Components::Articles::Show::Summary`와 같은 구성, DESIGN.md §4 AI Summary Box):
//! 핵심 요약 박스(번호 목록) → 도입 박스 → 본문 → 결론 박스.

use std::sync::Arc;

use leptos::prelude::*;

use crate::components::icon::{CHECK_CIRCLE, Icon};
use crate::i18n::I18n;

#[component]
pub fn ArticleSummary(
    summary_key: Vec<String>,
    introduction: Option<String>,
    body_html: Option<String>,
    conclusion: Option<String>,
) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let summary_box = (!summary_key.is_empty()).then(|| {
        view! {
            <section class="mb-8 lg:mb-12" aria-labelledby="summary-heading">
                <div class="rounded-lg bg-linear-to-r from-brand-solid to-brand-solid-hover p-6">
                    <h2 id="summary-heading" class="mb-4 flex scroll-m-20 items-center text-2xl font-bold tracking-tight text-brand-foreground">
                        <Icon path=CHECK_CIRCLE class="mr-2 size-6" />
                        {i18n.t("show.summary_heading")}
                    </h2>
                    <ol class="space-y-3">
                        {summary_key
                            .into_iter()
                            .enumerate()
                            .map(|(index, item)| view! {
                                <li class="flex items-start">
                                    <span aria-hidden="true" class="mt-0.5 mr-2 w-5 shrink-0 text-right text-sm font-semibold text-brand-foreground/60 tabular-nums">
                                        {index + 1}"."
                                    </span>
                                    <span class="leading-relaxed text-brand-foreground">{item}</span>
                                </li>
                            })
                            .collect_view()}
                    </ol>
                </div>
            </section>
        }
    });
    let intro_heading = i18n.t("show.intro_heading");
    let conclusion_heading = i18n.t("show.conclusion_heading");

    view! {
        <div class="p-4 md:p-6 lg:p-8">
            {summary_box}
            <section class="prose prose-lg max-w-none dark:prose-invert prose-headings:text-prose-heading-accent prose-strong:text-prose-strong-accent">
                {introduction.filter(|text| !text.is_empty()).map(|text| view! {
                    <div class="mb-8 rounded-xl border-l-4 border-state-info bg-surface-muted p-6">
                        <h3 class="mb-3 scroll-m-20 text-xl font-semibold tracking-tight text-info-text">{intro_heading}</h3>
                        <div class="text-base leading-relaxed text-content-secondary">{text}</div>
                    </div>
                })}
                // body_html은 서버가 sanitize한 HTML이다(계약). id는 JSON-LD speakable 선택자다.
                {body_html.filter(|html| !html.is_empty()).map(|html| view! {
                    <div class="mb-8" id="article-detail-body">
                        <div
                            class="prose max-w-none leading-loose text-content-secondary dark:prose-invert prose-headings:text-prose-heading-accent prose-h1:text-2xl prose-h2:text-xl prose-h3:text-lg prose-h4:text-base prose-strong:text-prose-strong-accent"
                            inner_html=html
                        ></div>
                    </div>
                })}
                {conclusion.filter(|text| !text.is_empty()).map(|text| view! {
                    <div class="rounded-xl border-l-4 border-brand bg-surface-muted p-6">
                        <h3 class="mb-3 scroll-m-20 text-xl font-semibold tracking-tight text-accent-text">{conclusion_heading}</h3>
                        <div class="text-base leading-relaxed text-content-secondary">{text}</div>
                    </div>
                })}
            </section>
        </div>
    }
}
