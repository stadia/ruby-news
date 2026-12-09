//! `contract/` fixture(백엔드 rswag 응답과 같은 모양)가 SPA 타입으로 읽히는지 확인한다.
//! 실제 응답·OpenAPI와의 일치는 저장소 루트의 SPA 계약 요청 스펙에서 검증한다.

use news_spa::api::{ApiError, FormError};
use news_spa::types::{
    Account, ActivityItem, ActivityPage, ArticleEnvelope, ArticlesPage, BlogDraft, Comments,
    ErrorBody, FeedPage, FollowPage, FollowStatus, HomeFeed, LoginResponse, Meta, OauthSignupInfo,
    PostThread, ProfileResponse, SearchPage, Sidebar, SimilarArticles,
};

fn fixture<T: serde::de::DeserializeOwned>(json: &str) -> T {
    serde_json::from_str(json).expect("fixture must match SPA types")
}

#[test]
fn articles_index_fixture() {
    let page: ArticlesPage = fixture(include_str!("../contract/articles_index.json"));
    assert!(!page.articles.is_empty());
    assert_eq!(page.pagination.next_page, None);
    assert_eq!(page.pagination.count, page.articles.len() as u32);
}

#[test]
fn articles_search_fixture() {
    let page: SearchPage = fixture(include_str!("../contract/articles_search.json"));
    assert_eq!(page.articles.len(), 1);
    assert_eq!((page.count, page.page, page.pages), (1, 1, 1));
    assert!(page.suggestions.is_empty());
}

#[test]
fn article_show_fixture() {
    let envelope: ArticleEnvelope = fixture(include_str!("../contract/article_show.json"));
    assert_eq!(envelope.article.base.slug, "ruby-3-4-features");
    assert!(envelope.article.body_html.unwrap().contains("<h2>"));
    assert!(envelope.article.thumbnail_url.is_some());
    assert!(envelope.article.thumbnail_card_url.is_some());
}

#[test]
fn article_similar_fixture() {
    let similar: SimilarArticles = fixture(include_str!("../contract/article_similar.json"));
    assert!(
        similar
            .articles
            .iter()
            .all(|a| a.slug != "ruby-3-4-features")
    );
}

#[test]
fn article_posts_fixture() {
    let comments: Comments = fixture(include_str!("../contract/article_posts.json"));
    let depths: Vec<u8> = comments.posts.iter().map(|c| c.depth).collect();
    assert_eq!(depths, vec![0, 1]);
    // fixture는 비로그인 응답이다.
    assert!(!comments.can_comment);
    assert!(comments.posts.iter().all(|c| !c.deletable && !c.replyable));
}

#[test]
fn meta_fixture() {
    let meta: Meta = fixture(include_str!("../contract/meta_article.json"));
    assert_eq!(meta.lang, "ko");
    assert!(!meta.title.is_empty());
    assert!(
        meta.description
            .is_some_and(|description| !description.is_empty())
    );
    assert_eq!(meta.robots, "index, follow");
}

#[test]
fn error_fixture() {
    let error: ErrorBody = fixture(include_str!("../contract/error_not_found.json"));
    assert_eq!(error.error, "not_found");
}

#[test]
fn account_fixture() {
    let account: Account = fixture(include_str!("../contract/account.json"));
    assert_eq!(
        account.links.profile,
        format!("/@{}", account.user.username)
    );
}

#[test]
fn oauth_signup_fixture() {
    let info: OauthSignupInfo = fixture(include_str!("../contract/oauth_signup.json"));
    assert_eq!(info.username, "oauth_contract");
}

#[test]
fn sidebar_fixture() {
    let sidebar: Sidebar = fixture(include_str!("../contract/sidebar.json"));
    assert_eq!(sidebar.tags.first().map(String::as_str), Some("ruby"));
    let post = &sidebar.recent_blog_posts[0];
    assert_eq!(post.url, "/@john/blog/lf-published");
    assert_eq!(post.author.url, "/@john/blog");
    assert_eq!(post.author.avatar_url, None);
}

#[test]
fn home_fixture_deserializes() {
    let home: HomeFeed = fixture(include_str!("../contract/home.json"));
    assert!(!home.featured.is_empty());
    assert!(!home.articles.is_empty());
    // fixture에서 썸네일이 있는 건 첫 주요 기사뿐이다.
    assert!(home.featured[0].hero_srcset().is_some());
    assert!(home.featured[1].hero_srcset().is_none());
    let comment = &home.recent_comments[0];
    assert!(!comment.excerpt.is_empty());
    assert_eq!(
        comment.article_url.as_deref(),
        Some("/articles/ruby-3-4-features")
    );
}

#[test]
fn meta_home_fixture_has_preload_field() {
    let meta: Meta = fixture(include_str!("../contract/meta_home.json"));
    let preload = meta.preload_image.expect("home meta has preload_image");
    assert!(preload.srcset.contains("600w") && preload.srcset.contains("1200w"));
    assert_eq!(preload.sizes, news_spa::types::HERO_SIZES);
    // 기사 meta에는 preload_image가 없어도 읽힌다.
    let article: Meta = fixture(include_str!("../contract/meta_article.json"));
    assert!(article.preload_image.is_none());
}

#[test]
fn post_thread_fixture() {
    let thread: PostThread = fixture(include_str!("../contract/post_thread.json"));
    assert_eq!(thread.root.author_username.as_deref(), Some("john"));
    assert_eq!(
        thread.root.article.as_ref().map(|a| a.slug.as_str()),
        Some("ruby-3-4-features")
    );
    assert_eq!(thread.replies.len(), 1);
    assert_eq!(thread.replies[0].parent_id, Some(thread.root.id));
    assert!(thread.can_reply);
    assert_eq!(thread.canonical_slug, None);
}

#[test]
fn blog_thread_fixture() {
    let thread: PostThread = fixture(include_str!("../contract/blog_thread.json"));
    assert!(thread.root.is_blog());
    assert_eq!(thread.root.title.as_deref(), Some("발행된 긴 글"));
    assert_eq!(thread.root.permalink, "/@john/blog/lf-published");
    assert_eq!(thread.canonical_slug.as_deref(), Some("lf-published"));
    assert!(thread.replies.is_empty());
}

#[test]
fn profile_fixture() {
    let profile: ProfileResponse = fixture(include_str!("../contract/profile.json"));
    assert_eq!(profile.user.username, "john");
    assert_eq!(profile.user.avatar_url, None);
    assert_eq!(
        profile.user.fediverse_handle.as_deref(),
        Some("@john@localhost")
    );
    assert!(!profile.user.own);
}

#[test]
fn profile_posts_fixture() {
    let page: ActivityPage = fixture(include_str!("../contract/profile_posts.json"));
    assert_eq!((page.page, page.pages, page.count), (2, 2, 17));
    assert!(!page.items.is_empty());
    assert!(
        page.items
            .iter()
            .all(|item| matches!(item, ActivityItem::Post { .. }))
    );
}

#[test]
fn profile_likes_fixture_reads_as_activity_page() {
    let page: ActivityPage = fixture(include_str!("../contract/profile_likes.json"));
    assert!(
        page.items
            .iter()
            .any(|item| matches!(item, ActivityItem::Post { .. }))
    );
    assert!(
        page.items
            .iter()
            .any(|item| matches!(item, ActivityItem::Article { .. }))
    );
}

#[test]
fn profile_followers_fixture_has_both_states() {
    let page: FollowPage = fixture(include_str!("../contract/profile_followers.json"));
    let statuses: Vec<_> = page.items.iter().map(|item| item.status).collect();
    assert_eq!(statuses, [FollowStatus::Pending, FollowStatus::Accepted]);
    let remote = &page.items[0].actor;
    assert_eq!(remote.handle, "@alice@remote.example");
    assert_eq!(remote.profile_path, None);
    assert_eq!(page.items[1].actor.profile_path.as_deref(), Some("/@jane"));
}

#[test]
fn profile_boosts_fixture_mixes_both_kinds() {
    let page: ActivityPage = fixture(include_str!("../contract/profile_boosts.json"));
    assert!(
        page.items
            .iter()
            .any(|item| matches!(item, ActivityItem::Post { .. }))
    );
    assert!(
        page.items
            .iter()
            .any(|item| matches!(item, ActivityItem::Article { .. }))
    );
}

#[test]
fn meta_profile_fixture_has_fediverse_creator() {
    let meta: Meta = fixture(include_str!("../contract/meta_profile.json"));
    assert_eq!(meta.fediverse_creator.as_deref(), Some("@john@localhost"));
    let article: Meta = fixture(include_str!("../contract/meta_article.json"));
    assert_eq!(article.fediverse_creator, None);
}

#[test]
fn blog_draft_fixture_has_hex_key() {
    let draft: BlogDraft = fixture(include_str!("../contract/blog_draft.json"));
    assert_eq!(draft.draft_key.len(), 16);
}

#[test]
fn feed_fixture_has_a_boosted_post() {
    let page: FeedPage = fixture(include_str!("../contract/feed.json"));
    assert_eq!(page.posts.len() as u32, page.pagination.limit);
    assert_eq!(page.pagination.next_page, Some(2));
    assert_eq!(page.posts[0].boosted_by.as_deref(), Some("존 도"));
    assert!(page.posts[1..].iter().all(|post| post.boosted_by.is_none()));
}

#[test]
fn auth_login_session_fixture_has_redirect_to() {
    let login: LoginResponse = fixture(include_str!("../contract/auth_login_session.json"));
    assert_eq!(login.redirect_to, "/");
}

#[test]
fn auth_validation_failed_fixture_is_a_form_error_with_fields() {
    let body = include_str!("../contract/auth_validation_failed.json");
    match FormError::from_response(422, body) {
        FormError::Invalid { messages, fields } => {
            assert!(!messages.is_empty());
            assert!(!fields.is_empty());
        }
        other => panic!("{other:?}"),
    }
}

/// 컨트롤러 검증 실패 봉투(#1311). 기사 등록은 `fields.url`을 URL 칸 아래 보인다.
#[test]
fn article_validation_failed_fixture_is_invalid_with_url_field() {
    let body = include_str!("../contract/article_validation_failed.json");
    match ApiError::from_response(422, body) {
        ApiError::Invalid { messages, fields } => {
            assert!(!messages.is_empty());
            assert!(fields.get("url").is_some_and(|url| !url.is_empty()));
        }
        other => panic!("{other:?}"),
    }
}
