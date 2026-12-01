//! 핵심 컴포넌트를 실제 DOM에 그려 확인한다. 실행: `wasm-pack test --headless --chrome`.
#![cfg(target_arch = "wasm32")]

use std::sync::Arc;

use leptos::prelude::*;
use news_spa::components::article_card::ArticleCard;
use news_spa::components::comment_tree::CommentList;
use news_spa::components::like_boost_buttons::ArticleActions;
use news_spa::config::Config;
use news_spa::i18n::{I18n, Locale};
use news_spa::types::{ArticlesPage, Comments};
use wasm_bindgen::JsCast;
use wasm_bindgen_test::*;

wasm_bindgen_test_configure!(run_in_browser);

/// 컴포넌트를 새 컨테이너에 마운트하고 그 컨테이너를 돌려준다.
fn render<F, V>(view: F) -> web_sys::HtmlElement
where
    F: FnOnce() -> V + 'static,
    V: IntoView + 'static,
{
    let document = document();
    let container: web_sys::HtmlElement =
        document.create_element("section").unwrap().unchecked_into();
    document.body().unwrap().append_child(&container).unwrap();
    let config = Config::parse(
        r#"{"service_name":"Ruby-News","logo_url":null,"login_url":"/login","api_base":"/api/v1"}"#,
    )
    .unwrap();
    leptos::mount::mount_to(container.clone(), move || {
        provide_context(Arc::new(I18n::new(Locale::Ko)));
        provide_context(Arc::new(config));
        view()
    })
    .forget();
    container
}

fn has_class(element: &web_sys::Element, name: &str) -> bool {
    element.class_name().split_whitespace().any(|c| c == name)
}

fn first_article() -> news_spa::types::Article {
    let page: ArticlesPage =
        serde_json::from_str(include_str!("../contract/articles_index.json")).unwrap();
    page.articles[0].clone()
}

#[wasm_bindgen_test]
fn article_card_links_title_to_detail_and_formats_date() {
    let article = first_article();
    let container = render(move || view! { <ArticleCard article /> });

    let link = container.query_selector("h2 a").unwrap().unwrap();
    assert_eq!(
        link.get_attribute("href").as_deref(),
        Some("/articles/ruby-3-4-features")
    );
    assert_eq!(
        link.text_content().as_deref(),
        Some("Ruby 3.4의 놀라운 새 기능들")
    );
    let time = container.query_selector("time").unwrap().unwrap();
    assert_eq!(time.text_content().as_deref(), Some("2026년 11월 29일"));
    let reactions = container.query_selector(".sr-only").unwrap().unwrap();
    assert!(reactions.text_content().unwrap().contains("좋아요 0"));
}

#[wasm_bindgen_test]
fn comment_list_indents_replies_and_links_only_root_replies() {
    let comments: Comments =
        serde_json::from_str(include_str!("../contract/article_posts.json")).unwrap();
    let container = render(move || view! { <CommentList comments=comments.posts /> });

    let items = container.query_selector_all("li[data-depth]").unwrap();
    assert_eq!(items.length(), 2);
    let reply: web_sys::Element = items.item(1).unwrap().unchecked_into();
    assert!(reply.class_name().contains("ml-6"));
    let reply_links = container.query_selector_all("a[rel=external]").unwrap();
    assert_eq!(reply_links.length(), 1);
}

#[wasm_bindgen_test]
fn article_actions_expose_pressed_state() {
    let container = render(|| {
        view! {
            <ArticleActions
                slug="ruby-3-4-features".to_string()
                original_url=Some("https://example.com/a".to_string())
                liked=true
                likes_count=3
                boosted=false
                boosts_count=0
            />
        }
    });

    let buttons = container
        .query_selector_all("button[aria-pressed]")
        .unwrap();
    assert_eq!(buttons.length(), 2);
    let like: web_sys::Element = buttons.item(0).unwrap().unchecked_into();
    assert_eq!(like.get_attribute("aria-pressed").as_deref(), Some("true"));
    assert!(like.text_content().unwrap().contains('3'));
    assert!(has_class(&like, "ring-brand"));
    assert!(like.inner_html().contains(r#"fill="currentColor""#));
    assert_eq!(
        like.get_attribute("aria-disabled").as_deref(),
        Some("false")
    );
    let boost: web_sys::Element = buttons.item(1).unwrap().unchecked_into();
    assert!(!has_class(&boost, "ring-brand"));
    assert!(!boost.inner_html().contains(r#"fill="currentColor""#));
    assert_eq!(
        boost.get_attribute("aria-disabled").as_deref(),
        Some("false")
    );
    let original = container
        .query_selector("a[target=_blank]")
        .unwrap()
        .unwrap();
    assert_eq!(
        original.get_attribute("href").as_deref(),
        Some("https://example.com/a")
    );
}
