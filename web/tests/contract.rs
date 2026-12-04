//! `contract/` fixture(백엔드 rswag 응답과 같은 모양)가 SPA 타입으로 읽히는지 확인한다.
//! 실제 응답·OpenAPI와의 일치는 저장소 루트의 SPA 계약 요청 스펙에서 검증한다.

use news_spa::types::{
    Account, ArticleEnvelope, ArticlesPage, Comments, ErrorBody, Meta, Sidebar, SimilarArticles,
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
    assert_eq!(account.links.logout, "/logout");
    assert_eq!(
        account.links.profile,
        format!("/@{}", account.user.username)
    );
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
