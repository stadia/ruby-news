//! 목록 카드. 위계: 출처·시간 → 제목 → 요약 → 태그·반응 수 (DESIGN.md §4 Article Card).

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::encode_component;
use crate::components::icon::{ARROW_PATH, CHAT_BUBBLE, HEART, Icon};
use crate::i18n::I18n;
use crate::types::Article;

/// 카드 요약은 핵심 항목 앞쪽 두 개만 보인다.
pub fn summary_lines(article: &Article) -> Vec<String> {
    article
        .summary_key
        .iter()
        .flatten()
        .take(2)
        .cloned()
        .collect()
}

#[component]
pub fn ArticleCard(
    article: Article,
    /// 제목 heading 수준. 목록은 h2, 상세의 유사 기사처럼 h2 섹션 안에서는 3.
    #[prop(default = 2)]
    heading_level: u8,
) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let href = format!("/articles/{}", encode_component(&article.slug));
    let date = article.date().to_string();
    let reactions = i18n.t_with(
        "articles.reactions",
        &[
            ("likes", &article.likers_count.to_string()),
            ("boosts", &article.boosts_count.to_string()),
            ("comments", &article.posts_count.to_string()),
        ],
    );
    let summary = summary_lines(&article);
    let tags = article.tags.clone();

    view! {
        <article class="relative bg-surface-elevated rounded-xl p-4 md:p-5 border border-border-strong dark:border-transparent">
            <p class="text-xs text-content-muted">
                {article.host.clone().unwrap_or_default()}
                " · "
                <time datetime=date.clone()>{i18n.format_date(&date)}</time>
            </p>
            {
                // 제목 링크가 카드 전체를 덮는다. 태그 링크는 z-10으로 그 위에 둔다.
                let link = view! {
                    <a
                        href=href
                        class="after:absolute after:inset-0 after:rounded-xl focus-visible:outline-none focus-visible:after:ring-2 focus-visible:after:ring-brand focus-visible:after:ring-offset-2 focus-visible:after:ring-offset-app"
                    >
                        {article.list_title().to_string()}
                    </a>
                };
                let class = "mt-1 text-base md:text-lg font-bold text-content";
                if heading_level == 3 {
                    view! { <h3 class=class>{link}</h3> }.into_any()
                } else {
                    view! { <h2 class=class>{link}</h2> }.into_any()
                }
            }
            <Show when={
                let empty = summary.is_empty();
                move || !empty
            }>
                <ul class="mt-2 space-y-1 text-sm leading-relaxed text-content-secondary">
                    {summary.clone().into_iter().map(|line| view! { <li class="line-clamp-2">{line}</li> }).collect_view()}
                </ul>
            </Show>
            <div class="mt-3 flex items-center justify-between gap-3 text-xs text-content-muted">
                <ul class="flex flex-wrap gap-2">
                    {tags
                        .into_iter()
                        .map(|tag| {
                            let href = format!("/tag/{}", encode_component(&tag));
                            view! {
                                <li>
                                    <a href=href class="relative z-10 hover:text-link-hover">
                                        "#"{tag}
                                    </a>
                                </li>
                            }
                        })
                        .collect_view()}
                </ul>
                <p class="flex shrink-0 items-center gap-3">
                    <span class="sr-only">{reactions}</span>
                    <span class="flex items-center gap-1" aria-hidden="true">
                        <Icon path=HEART />
                        {article.likers_count}
                    </span>
                    <span class="flex items-center gap-1" aria-hidden="true">
                        <Icon path=ARROW_PATH />
                        {article.boosts_count}
                    </span>
                    <span class="flex items-center gap-1" aria-hidden="true">
                        <Icon path=CHAT_BUBBLE />
                        {article.posts_count}
                    </span>
                </p>
            </div>
        </article>
    }
}
