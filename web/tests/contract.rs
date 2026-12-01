//! `contract/` fixture(백엔드 rswag 응답과 같은 모양)가 SPA 타입으로 읽히는지 확인한다.
//! shortcut: 실제 서버 응답과 fixture 사이의 드리프트는 감지하지 않는다. API를 바꾸는 PR에서 fixture도 함께 고친다.

use news_spa::types::{ArticleEnvelope, ArticlesPage, Comments, ErrorBody, Meta, SimilarArticles};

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
    assert!(comments.posts[0].reply_url.is_some());
    assert!(comments.posts[1].reply_url.is_none());
}

#[test]
fn meta_fixture() {
    let meta: Meta = fixture(include_str!("../contract/meta_article.json"));
    assert_eq!(meta.lang, "ko");
    assert_eq!(meta.robots, "index, follow");
}

#[test]
fn error_fixture() {
    let error: ErrorBody = fixture(include_str!("../contract/error_not_found.json"));
    assert_eq!(error.error, "not_found");
}
