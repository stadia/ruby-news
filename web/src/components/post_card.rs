//! 글 카드(Rails `Components::Posts::PostCard`와 같은 구성): 헤더(아바타·이름·시각 퍼머링크) → 본문 →
//! 태그 → 미디어 → 연결된 기사 → 반응·답글 버튼. 상세 화면은 답글 배지를 그리지 않는다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::article_path;
use crate::components::comment_tree::seconds_since;
use crate::components::icon::{
    ARROW_UTURN_LEFT, ARROWS_RIGHT_LEFT, CHAT_BUBBLE_LEFT, Icon, NEWSPAPER,
};
use crate::components::like_boost_buttons::{
    Reaction, ReactionTarget, Reactions, is_http_url, visible_count,
};
use crate::components::ui::{Badge, BadgeSize, UserAvatar};
use crate::config::{Config, Features};
use crate::i18n::I18n;
use crate::types::{MediaAttachment, Post, PostArticle, ReactionState};

/// 로컬 회원은 프로필(`/@username`), 원격 작성자는 연합이 켜져 있을 때만 actor 화면으로 잇는다.
pub fn author_path(post: &Post, features: Features) -> Option<String> {
    post.author_username
        .as_ref()
        .map(|username| format!("/@{username}"))
        .or_else(|| {
            post.author_actor_path
                .as_ref()
                .filter(|_| features.federation)
                .cloned()
        })
}

/// 미디어 주소는 http(s)나 같은 출처 경로만 쓴다(`javascript:` 등 차단).
fn media_url(attachment: &MediaAttachment) -> Option<String> {
    attachment
        .url
        .clone()
        .filter(|url| is_http_url(url) || url.starts_with('/'))
}

const POST_PERMALINK_PREFIX: &str = "/posts/";

/// 기능 토글(`config.features`)에 따라 글 퍼머링크가 열린 라우트인지 판정한다.
/// 블로그 글은 `blog`가 꺼지면 경로와 무관하게 닫고, `/posts/...` 경로는 `federation`이 켜져 있을 때만 링크로 둔다.
pub fn permalink_enabled(post: &Post, features: Features) -> bool {
    if post.is_blog() && !features.blog {
        return false;
    }
    if post.permalink.starts_with(POST_PERMALINK_PREFIX) {
        features.federation
    } else {
        true
    }
}

#[component]
pub fn PostCard(
    post: Post,
    /// "답글" 버튼을 누르면 글 id로 부른다. 없으면 버튼을 그리지 않는다.
    #[prop(optional_no_strip)]
    on_reply: Option<Callback<u64>>,
    /// 좋아요·부스트가 바뀌면 글 id와 함께 부른다.
    #[prop(optional_no_strip)]
    on_reaction: Option<Callback<(u64, Reaction, ReactionState)>>,
    /// 프로필 등 목록 화면에서 부모 글 작성자 배지를 표시한다(상세 화면은 false).
    #[prop(default = false)]
    show_reply_badge: bool,
) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let features = expect_context::<Arc<Config>>().features;
    let has_permalink = permalink_enabled(&post, features);
    let elapsed = seconds_since(&post.created_at)
        .map(|seconds| i18n.time_ago(seconds))
        .unwrap_or_else(|| post.created_at.clone());
    let name = post.author_name.clone();
    let author = match author_path(&post, features) {
        Some(href) => view! {
            <a href=href class="inline-flex min-h-11 min-w-11 items-center font-semibold text-content text-sm hover:underline">{name.clone()}</a>
        }
        .into_any(),
        None => view! { <span class="font-semibold text-content text-sm">{name.clone()}</span> }.into_any(),
    };
    let timestamp = if has_permalink {
        view! {
            <a href=post.permalink.clone() class="inline-flex min-h-11 min-w-11 items-center text-xs text-content-muted hover:text-content transition-colors">
                <time datetime=post.created_at.clone()>{elapsed}</time>
            </a>
        }
        .into_any()
    } else {
        view! {
            <time datetime=post.created_at.clone() class="inline-flex items-center text-xs text-content-muted">{elapsed}</time>
        }
        .into_any()
    };
    let body = if post.is_blog() {
        let title = if has_permalink {
            view! { <a href=post.permalink.clone() class="hover:text-accent-text transition-colors">{post.title.clone()}</a> }
                .into_any()
        } else {
            post.title.clone().into_any()
        };
        let read_more = has_permalink.then(|| {
            view! { <a href=post.permalink.clone() class="text-sm font-medium text-accent-text hover:underline">{i18n.t("posts.blog.read_more")}</a> }
        });
        view! {
            <div class="space-y-2">
                <h2 class="text-xl font-semibold text-content">{title}</h2>
                <p class="text-sm leading-relaxed text-content-secondary wrap-break-word">{post.summary.clone()}</p>
                {read_more}
            </div>
        }
        .into_any()
    } else {
        // body_html은 서버가 정제한 HTML이다(계약).
        view! {
            <div class="post-content text-content leading-relaxed wrap-break-word prose prose-sm dark:prose-invert max-w-none" inner_html=post.body_html.clone()></div>
        }
        .into_any()
    };
    let tags = (!post.tags.is_empty()).then(|| {
        view! {
            <div class="flex flex-wrap gap-1 mt-1">
                {post.tags.iter().map(|tag| view! { <span class="text-xs text-link">{format!("#{tag}")}</span> }).collect_view()}
            </div>
        }
    });
    let media: Vec<(String, String)> = post
        .media_attachments
        .iter()
        .filter_map(|a| media_url(a).map(|url| (url, a.name.clone().unwrap_or_default())))
        .collect();
    let media = (!media.is_empty()).then(|| {
        let columns = if media.len() == 1 { "grid-cols-1" } else { "grid-cols-2" };
        view! {
            <div class=format!("grid {columns} gap-1 rounded-xl overflow-hidden mt-2")>
                {media.into_iter().map(|(url, name)| { let href = url.clone(); view! {
                    <a href=href rel="external">
                        <img src=url alt=name loading="lazy" class="w-full object-cover max-h-72 bg-surface-muted hover:opacity-90 transition-opacity" />
                    </a>
                }}).collect_view()}
            </div>
        }
    });
    let article = post
        .article
        .clone()
        .map(|article| view! { <ArticlePreview article /> });
    let id = post.id;
    let on_change = on_reaction.map(|on_reaction| {
        Callback::new(move |(reaction, state): (Reaction, ReactionState)| {
            on_reaction.run((id, reaction, state));
        })
    });
    let children = visible_count(post.children_count);
    let reply = on_reply.map(|on_reply| {
        view! {
            // Rails 버튼(p-0 아이콘)과 같은 모양에 44px 누름 영역을 둔다.
            <button
                type="button"
                data-reply=""
                class="inline-flex min-h-11 min-w-11 items-center gap-1 md:-my-3.5 text-content-muted hover:text-info-text transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface"
                on:click=move |_| on_reply.run(id)
            >
                <Icon path=CHAT_BUBBLE_LEFT />
                <span class="sr-only">{i18n.t("show.reply")}</span>
                {children.map(|n| view! { <span class="tabular-nums">{n}</span> })}
            </button>
        }
    });

    // Rails `booster_name`처럼 이름이 비면 "알 수 없음"으로 대신한다.
    let booster = post.boosted_by.as_deref().map(|name| {
        let name = match name.trim() {
            "" => i18n.t("posts.post_card.unknown_author"),
            name => name.to_string(),
        };
        let label = i18n.t_with("posts.post_card.boosted_by", &[("name", &name)]);
        view! {
            <div class="flex items-center gap-1.5 text-xs text-content-muted">
                <Icon path=ARROWS_RIGHT_LEFT class="size-3" />
                {label}
            </div>
        }
    });

    let reply_badge = show_reply_badge
        .then(|| post.parent_author_name.clone())
        .flatten()
        .map(|parent_name| {
            let label = i18n.t_with("posts.post_card.reply_to", &[("name", &parent_name)]);
            view! {
                <Badge size=BadgeSize::Sm class="inline-flex items-center gap-1.5">
                    <Icon path=ARROW_UTURN_LEFT class="size-3" />
                    {label}
                </Badge>
            }
        });

    view! {
        <div id=format!("post_{id}")>
            <div class="rounded-xl border bg-surface text-content border-border-strong shadow-sm transition-all duration-200">
                <div class="p-4 sm:p-5 space-y-3">
                    {booster}
                    {reply_badge}
                    <div class="flex items-center gap-3">
                        <UserAvatar name=name.clone() src=post.author_avatar_url.clone() size="size-8 sm:size-10" />
                        <div class="flex-1 min-w-0 flex flex-wrap items-center gap-x-2">
                            {author}
                            {timestamp}
                        </div>
                    </div>
                    {body}
                    {tags}
                    {media}
                    {article}
                    <div class="flex flex-wrap items-center gap-4 text-sm text-content-muted">
                        <Reactions
                            target=ReactionTarget::Post(post.slug.clone())
                            liked=post.liked
                            likes_count=post.likes_count
                            boosted=post.boosted
                            boosts_count=post.boosts_count
                            on_change
                        />
                        {reply}
                    </div>
                </div>
            </div>
        </div>
    }
}

/// 연결된 기사. API는 slug와 표시 제목만 준다.
#[component]
fn ArticlePreview(article: PostArticle) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let title = article
        .title
        .filter(|title| !title.is_empty())
        .unwrap_or_else(|| i18n.t("posts.post_card.view_article"));
    view! {
        // bg-surface-muted 위 글자는 content-secondary로 대비를 지킨다(DESIGN.md).
        <div class="rounded-xl border border-border-strong bg-surface-muted overflow-hidden">
            <div class="p-4 space-y-3">
                <div class="flex items-center gap-2 text-xs text-content-secondary">
                    <Icon path=NEWSPAPER />
                    {i18n.t("posts.post_card.linked_article")}
                </div>
                // 카드 안 링크 이름이라 제목(h3)으로 두지 않는다. 첫 제목이 h3이거나 h1 → h3 건너뜀이 생긴다.
                <p class="text-sm font-semibold text-content leading-snug">
                    <a href=article_path(&article.slug, "") class="inline-flex min-h-11 min-w-11 items-center hover:text-link-hover">{title}</a>
                </p>
            </div>
        </div>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn post(username: Option<&str>, actor: Option<&str>) -> Post {
        let mut json: serde_json::Value =
            serde_json::from_str(include_str!("../../contract/post_thread.json")).unwrap();
        json["root"]["author_username"] = username.into();
        json["root"]["author_actor_path"] = actor.into();
        serde_json::from_value(json["root"].clone()).unwrap()
    }

    #[test]
    fn links_local_authors_to_profiles_and_remote_authors_to_actors() {
        assert_eq!(
            author_path(&post(Some("jane"), None), Features::default()).as_deref(),
            Some("/@jane")
        );
        assert_eq!(
            author_path(&post(None, Some("/actors/7")), Features::default()).as_deref(),
            Some("/actors/7")
        );
        assert_eq!(author_path(&post(None, None), Features::default()), None);
    }

    #[test]
    fn federation_off_keeps_local_author_links_only() {
        let off = Features {
            federation: false,
            blog: true,
        };
        assert_eq!(
            author_path(&post(Some("jane"), None), off).as_deref(),
            Some("/@jane")
        );
        assert_eq!(author_path(&post(None, Some("/actors/7")), off), None);
    }

    #[test]
    fn keeps_only_safe_media_urls() {
        let at = |url: &str| MediaAttachment {
            url: Some(url.into()),
            name: None,
        };
        assert!(media_url(&at("https://a.example/x.png")).is_some());
        assert!(media_url(&at("/rails/active_storage/x")).is_some());
        assert!(media_url(&at("javascript:alert(1)")).is_none());
    }

    #[test]
    fn permalink_enabled_follows_feature_toggles() {
        let mut short = post(Some("jane"), None);
        short.post_type = "comment".into();
        short.permalink = "/posts/123".into();

        let mut blog = post(Some("jane"), None);
        blog.post_type = "blog".into();
        blog.permalink = "/@jane/blog/hello".into();

        let mut fallback_blog = blog.clone();
        fallback_blog.permalink = "/posts/456".into();

        let both = Features {
            federation: true,
            blog: true,
        };
        let blog_only = Features {
            federation: false,
            blog: true,
        };
        let feed_only = Features {
            federation: true,
            blog: false,
        };

        assert!(permalink_enabled(&short, both));
        assert!(!permalink_enabled(&short, blog_only));
        assert!(permalink_enabled(&short, feed_only));

        assert!(permalink_enabled(&blog, both));
        assert!(permalink_enabled(&blog, blog_only));
        assert!(!permalink_enabled(&blog, feed_only));

        assert!(!permalink_enabled(&fallback_blog, blog_only));
        assert!(!permalink_enabled(&fallback_blog, feed_only));
        assert!(permalink_enabled(&fallback_blog, both));
    }
}
