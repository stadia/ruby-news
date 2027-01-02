//! 핵심 컴포넌트를 실제 DOM에 그려 확인한다. 실행: `wasm-pack test --headless --chrome`.
#![cfg(target_arch = "wasm32")]

use std::sync::Arc;

use leptos::prelude::*;
use news_spa::app::{App, AppRoutes, HistoryNavigation, ServerNavigate};
use news_spa::components::article_card::{ArticleCard, CardSize};
use news_spa::components::article_header::ArticleHeader;
use news_spa::components::article_summary::ArticleSummary;
use news_spa::components::comment_form::{CommentActions, CommentForm, CommentTarget};
use news_spa::components::comment_tree::CommentList;
use news_spa::components::featured_articles::FeaturedArticles;
use news_spa::components::flash_messages::{Flash, FlashMessages};
use news_spa::components::google_search::{GoogleSearch, reset_loader_for_tests};
use news_spa::components::lexxy_editor::{LexxyEditor, LexxyLoader, reset_lexxy_loader_for_tests};
use news_spa::components::like_boost_buttons::{ReactionTarget, Reactions};
use news_spa::components::list_sidebar::{RecentBlogPostsSidebar, TagsSidebar};
use news_spa::components::load_more::LoadMore;
use news_spa::components::pagination::Pagination;
use news_spa::components::post_card::PostCard;
use news_spa::components::recent_comments_sidebar::RecentCommentsSidebar;
use news_spa::components::search_tabs::SearchSource;
use news_spa::components::site_footer::SiteFooter;
use news_spa::components::site_header::{
    AccountMenu, AccountPrimaryLinks, AccountState, SiteHeader,
};
use news_spa::components::ui::LoadingStatus;
use news_spa::components::ui::button::{Button, ButtonSize, ButtonVariant, button_class};
use news_spa::components::ui::input::{Input, Label};
use news_spa::config::{Config, Features};
use news_spa::i18n::{I18n, Locale};
use news_spa::pages::article_new::ArticleNew;
use news_spa::pages::article_search::ArticleSearch;
use news_spa::pages::article_show::SimilarCard;
use news_spa::pages::articles_index::ArticlesIndex;
use news_spa::pages::blog_editor::page::{
    leave_saves_pending_for_tests, reset_leave_saves_for_tests,
};
use news_spa::pages::blog_editor::{AutosaveInterval, LeaveSaveWaitLimit};
use news_spa::pages::feed::{FeedPage, FeedState};
use news_spa::pages::home::HomeBody;
use news_spa::pages::post_show::{BlogPostShow, PostShow};
use news_spa::pages::static_docs::{AboutPage, PrivacyPolicyPage};
use news_spa::types::{
    Account, ArticleEnvelope, ArticlesPage, Comments, FeaturedArticle, HomeFeed, RecentComment,
    Sidebar, SimilarArticles,
};
use wasm_bindgen::JsCast;
use wasm_bindgen_test::*;

wasm_bindgen_test_configure!(run_in_browser);

thread_local! {
    static TEST_FEATURES: std::cell::Cell<Option<Features>> = const { std::cell::Cell::new(None) };
}

/// 돌려준 값이 살아 있는 동안 `render`·`mount_routes`가 이 기능 설정으로 그린다(테스트가 패닉해도 되돌린다).
struct FeaturesGuard;

impl Drop for FeaturesGuard {
    fn drop(&mut self) {
        TEST_FEATURES.with(|cell| cell.set(None));
    }
}

fn set_features(federation: bool, blog: bool) -> FeaturesGuard {
    TEST_FEATURES.with(|cell| cell.set(Some(Features { federation, blog })));
    FeaturesGuard
}

fn with_test_features(mut config: Config) -> Config {
    if let Some(features) = TEST_FEATURES.with(std::cell::Cell::get) {
        config.features = features;
    }
    config
}

/// 컴포넌트를 새 컨테이너에 마운트하고 그 컨테이너를 돌려준다.
fn render<F, V>(view: F) -> web_sys::HtmlElement
where
    F: FnOnce() -> V + 'static,
    V: IntoView + 'static,
{
    render_with_config(
        r#"{"service_name":"Ruby-News","logo_url":null,"login_url":"/login","api_base":"/api/v1"}"#,
        view,
    )
}

fn render_with_config<F, V>(config_json: &str, view: F) -> web_sys::HtmlElement
where
    F: FnOnce() -> V + 'static,
    V: IntoView + 'static,
{
    let document = document();
    let container: web_sys::HtmlElement =
        document.create_element("section").unwrap().unchecked_into();
    document.body().unwrap().append_child(&container).unwrap();
    let config = with_test_features(Config::parse(config_json).unwrap());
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

fn ruby_article() -> news_spa::types::Article {
    let page: ArticlesPage =
        serde_json::from_str(include_str!("../contract/articles_index.json")).unwrap();
    page.articles
        .into_iter()
        .find(|article| article.slug == "ruby-3-4-features")
        .expect("Ruby article fixture")
}

fn text(container: &web_sys::HtmlElement, selector: &str) -> String {
    container
        .query_selector(selector)
        .unwrap()
        .unwrap_or_else(|| panic!("{selector} not found"))
        .text_content()
        .unwrap_or_default()
}

/// 요소가 있고 `hidden`이 아니면 참.
fn shown(container: &web_sys::HtmlElement, selector: &str) -> bool {
    container
        .query_selector(selector)
        .unwrap()
        .is_some_and(|element| !element.has_attribute("hidden"))
}

fn google_scripts() -> web_sys::NodeList {
    document()
        .query_selector_all("head script#google-programmable-search-script")
        .unwrap()
}

/// Google CSE 테스트 격리. 시작과 끝(패닉 포함)에 `window.google`·`__gcse`를 지운다.
///
/// CSE 스크립트는 `src`를 `data-src`로 옮긴 뒤 붙여 네트워크 요청·`onload`·`onerror`가 저절로 일어나지 않게 한다.
/// 붙인 횟수는 `__cseAppends`에 센다. 앞 테스트가 남긴 공유 로드와 스크립트는 시작할 때 지운다.
fn cse_sandbox() -> CseSandbox {
    js_sys::eval(
        r#"
        if (!globalThis.__cseNetworkBlocked) {
            globalThis.__cseNetworkBlocked = true;
            const append = Node.prototype.appendChild;
            Node.prototype.appendChild = function (child) {
                if (child.id === "google-programmable-search-script" && child.hasAttribute("src")) {
                    child.dataset.src = child.getAttribute("src");
                    child.removeAttribute("src");
                    globalThis.__cseAppends = (globalThis.__cseAppends || 0) + 1;
                }
                return append.call(this, child);
            };
        }
        "#,
    )
    .unwrap();
    reset_loader_for_tests();
    CseSandbox::clear();
    CseSandbox
}

/// head의 CSE 스크립트에 `error`를 보낸다(브라우저가 로드에 실패한 것처럼).
fn fail_google_script() {
    js_sys::eval(
        r#"document.getElementById("google-programmable-search-script")?.dispatchEvent(new Event("error"))"#,
    )
    .unwrap();
}

/// 샌드박스를 연 뒤 CSE 스크립트를 붙인 횟수.
fn google_script_appends() -> u32 {
    js_sys::eval("globalThis.__cseAppends || 0")
        .unwrap()
        .as_f64()
        .unwrap() as u32
}

struct CseSandbox;

impl CseSandbox {
    fn clear() {
        js_sys::eval(
            "delete globalThis.google; delete globalThis.__gcse; delete globalThis.__cseDiv; globalThis.__cseAppends = 0",
        )
        .unwrap();
    }

    /// 이미 로드된 CSE를 흉내 낸다. 돌려준 배열에 `render`·`getElement`·`execute` 호출이 쌓인다.
    fn install_fake(&self) -> js_sys::Array {
        js_sys::eval(
            r#"
            (() => {
                const calls = [];
                globalThis.google = { search: { cse: { element: {
                    render(o) {
                        globalThis.__cseDiv = o.div;
                        calls.push(["render", o.div.tagName, o.tag, o.gname, o.attributes.linkTarget].join("|"));
                    },
                    getElement(gname) {
                        calls.push("getElement|" + gname);
                        return { execute(q) { calls.push("execute|" + q); }, cleanup() {} };
                    },
                } } } };
                return calls;
            })()
            "#,
        )
        .unwrap()
        .unchecked_into()
    }
}

impl Drop for CseSandbox {
    fn drop(&mut self) {
        Self::clear();
    }
}

// 클릭 후 속성 갱신은 렌더 이펙트가 다음 틱에 반영하므로 매번 기다린다.
#[wasm_bindgen_test]
async fn site_header_collapses_menu_behind_toggle_on_mobile() {
    set_url("/");
    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <SiteHeader />
            </leptos_router::components::Router>
        }
    });

    let search = container
        .query_selector("form[role=search]")
        .unwrap()
        .unwrap();
    assert_eq!(search.get_attribute("action").as_deref(), Some("/articles"));
    for selector in ["input[type=search]", "button[type=submit]"] {
        let control = search.query_selector(selector).unwrap().unwrap();
        assert!(has_class(&control, "min-h-11"), "{selector}");
    }
    // 제출은 클라이언트 라우팅이다(site_header_search_routes_on_the_client).

    let toggle: web_sys::HtmlElement = container
        .query_selector("button[aria-controls=site-menu]")
        .unwrap()
        .expect("menu toggle")
        .unchecked_into();
    let menu = container
        .query_selector("#site-menu")
        .unwrap()
        .expect("menu");
    assert!(has_class(&toggle, "lg:hidden"));
    assert_eq!(
        toggle.get_attribute("aria-expanded").as_deref(),
        Some("false")
    );
    assert!(has_class(&menu, "hidden") && has_class(&menu, "lg:flex"));

    toggle.click();
    leptos::task::tick().await;
    assert_eq!(
        toggle.get_attribute("aria-expanded").as_deref(),
        Some("true")
    );
    assert!(!has_class(&menu, "hidden"));

    toggle.click();
    leptos::task::tick().await;
    assert_eq!(
        toggle.get_attribute("aria-expanded").as_deref(),
        Some("false")
    );
    assert!(has_class(&menu, "hidden"));
}

#[wasm_bindgen_test]
fn article_card_follows_the_rails_card_structure() {
    let article = ruby_article();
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
    assert!(has_class(&link, "focus-visible:after:inset-ring-2"));
    assert_eq!(text(&container, "h2 + p"), "Ruby 3.4 새로운 기능들");
    assert_eq!(text(&container, "span.ring-1"), "rubyweekly.com");
    assert_eq!(text(&container, "ul.list-disc"), "Ruby 3.4의 주요 개선사항");
    let author = container
        .query_selector("a[target=_blank]")
        .unwrap()
        .unwrap();
    assert_eq!(author.text_content().as_deref(), Some("Ruby Weekly"));
    assert!(has_class(&author, "min-h-11") && has_class(&author, "min-w-11"));
    // 모바일에서 줄이 나뉘어도 터치 영역이 겹치지 않게 음수 margin은 md부터만 건다.
    assert!(has_class(&author, "md:-my-3.5") && !has_class(&author, "-my-3.5"));
    assert!(has_class(&author, "focus-visible:ring-2"));
    assert_eq!(
        author.get_attribute("href").as_deref(),
        Some("https://rubyweekly.com")
    );
    assert_eq!(
        container
            .query_selector_all("button[aria-pressed]")
            .unwrap()
            .length(),
        2
    );
}

#[wasm_bindgen_test]
fn article_header_renders_thumbnail_titles_and_meta() {
    let envelope: ArticleEnvelope =
        serde_json::from_str(include_str!("../contract/article_show.json")).unwrap();
    let article = envelope.article;
    let (hero, card) = (
        article.thumbnail_url.clone().unwrap(),
        article.thumbnail_card_url.clone().unwrap(),
    );
    let container = render(move || {
        view! { <ArticleHeader article markdown_url="/api/v1/articles/ruby-3-4-features/markdown".to_string() /> }
    });

    let img = container.query_selector("img").unwrap().unwrap();
    assert_eq!(img.get_attribute("src").as_deref(), Some(hero.as_str()));
    let srcset = img.get_attribute("srcset").unwrap();
    assert!(srcset.contains(&format!("{card} 600w")));
    assert!(srcset.contains(&format!("{hero} 1200w")));
    assert_eq!(
        img.get_attribute("alt").as_deref(),
        Some("Ruby 3.4의 놀라운 새 기능들")
    );
    assert_eq!(text(&container, "h1"), "Ruby 3.4의 놀라운 새 기능들");
    assert_eq!(text(&container, "h1 + p"), "Ruby 3.4 새로운 기능들");
    let header = container.text_content().unwrap();
    assert!(header.contains("작성자"));
    assert!(header.contains("Ruby Weekly"));
    assert!(header.contains("발행일"));
    assert!(header.contains("마크다운 복사"));
    // Rails 상세와 같이 l(t, format: :short) 형식이다.
    assert_eq!(text(&container, "time"), "11월 29일 12:00");
    let source = container
        .query_selector("a[href='https://rubyweekly.com/ruby-3-4-features']")
        .unwrap()
        .unwrap();
    assert_eq!(source.get_attribute("target").as_deref(), Some("_blank"));
}

#[wasm_bindgen_test]
fn article_header_omits_non_http_source_links() {
    let mut envelope: ArticleEnvelope =
        serde_json::from_str(include_str!("../contract/article_show.json")).unwrap();
    envelope.article.base.url = Some("javascript:void(0)".to_string());
    let container = render(move || {
        view! { <ArticleHeader article=envelope.article markdown_url="/unused".to_string() /> }
    });
    assert!(
        container
            .query_selector("a[href^='javascript:']")
            .unwrap()
            .is_none()
    );
}

#[wasm_bindgen_test]
fn load_more_only_dispatches_when_not_pending() {
    let pending = ArcRwSignal::new(true);
    let calls = ArcRwSignal::new(Vec::<String>::new());
    let container = render({
        let pending = pending.clone();
        let calls = calls.clone();
        move || {
            let pending = Signal::derive(move || pending.get());
            let next_page = Signal::derive(|| Some("cursor-2".to_string()));
            view! {
                <LoadMore next_page pending on_load=Callback::new(move |cursor| calls.update(|calls| calls.push(cursor))) />
            }
        }
    });
    let button: web_sys::HtmlElement = container
        .query_selector("button")
        .unwrap()
        .unwrap()
        .unchecked_into();
    button.click();
    assert!(calls.get_untracked().is_empty());
    pending.set(false);
    button.click();
    assert_eq!(calls.get_untracked(), ["cursor-2"]);
}

#[wasm_bindgen_test]
fn similar_card_links_and_shows_read_more() {
    let similar: SimilarArticles =
        serde_json::from_str(include_str!("../contract/article_similar.json")).unwrap();
    let article = similar.articles[0].clone();
    let slug = article.slug.clone();
    let container = render(move || view! { <SimilarCard article /> });

    let link = container.query_selector("a").unwrap().unwrap();
    assert_eq!(
        link.get_attribute("href").as_deref(),
        Some(format!("/articles/{slug}").as_str())
    );
    assert!(link.text_content().unwrap().ends_with("읽어보기 →"));
}

#[wasm_bindgen_test]
fn comment_list_renders_cards_replies_and_links() {
    let mut comments: Comments =
        serde_json::from_str(include_str!("../contract/article_posts.json")).unwrap();
    // 좋아요 수가 0이 아니어도 댓글 카드에 표시되지 않아야 한다(경과 시간 숫자와 겹치지 않는 값 사용).
    comments.posts[0].likes_count = 98765;
    comments.posts[0].author_host = Some("(example.social)".to_string());
    let container = render(move || view! { <CommentList comments=comments.posts /> });

    let items = container.query_selector_all("li[data-depth]").unwrap();
    assert_eq!(items.length(), 2);
    // Rails Comments::Comment처럼 답글은 부모 카드 안의 ml-8 칸에 들어가고 루트는 바깥 목록에 남는다.
    let root = container
        .query_selector("li[data-depth='0']")
        .unwrap()
        .unwrap();
    let reply = container
        .query_selector("li[data-depth='1']")
        .unwrap()
        .unwrap();
    let root_card = root.query_selector(":scope > article").unwrap().unwrap();
    assert!(!has_class(&root.parent_element().unwrap(), "ml-8"));
    assert!(root_card.contains(Some(&reply)));
    assert!(
        has_class(&root_card, "bg-surface-muted") && has_class(&root_card, "border-border-muted")
    );
    assert!(has_class(&reply.parent_element().unwrap(), "ml-8"));
    // 아바타는 옆 이름 텍스트와 중복 낭독되지 않도록 aria-hidden으로 감싸고, 좋아요 수는 보이지 않는다.
    let avatar_wrap = root
        .query_selector("header [aria-hidden=true]")
        .unwrap()
        .unwrap();
    assert_eq!(
        avatar_wrap
            .query_selector(".sr-only")
            .unwrap()
            .unwrap()
            .text_content()
            .as_deref(),
        Some("존 도")
    );
    assert!(avatar_wrap.text_content().unwrap().starts_with('존'));
    // 연합 댓글 호스트는 서버의 괄호를 벗겨 `@host` 형식으로 보인다.
    assert!(
        root.query_selector("header")
            .unwrap()
            .unwrap()
            .text_content()
            .unwrap()
            .contains("존 도 @example.social")
    );
    let body_text = container.text_content().unwrap();
    assert!(!body_text.contains("좋아요") && !body_text.contains("98765"));
    // 비로그인(fixture)에서는 답글·삭제 버튼이 없다.
    assert!(container.query_selector("button").unwrap().is_none());
}

#[wasm_bindgen_test]
fn comment_list_renders_deeper_replies() {
    let mut comments: Comments =
        serde_json::from_str(include_str!("../contract/article_posts.json")).unwrap();
    let mut grandchild = comments.posts[1].clone();
    grandchild.id += 1;
    grandchild.depth = 2;
    grandchild.body_html = "<p>손자 답글</p>".to_string();
    comments.posts.push(grandchild);
    let container = render(move || view! { <CommentList comments=comments.posts /> });

    let depth2 = container
        .query_selector("li[data-depth='2']")
        .unwrap()
        .expect("depth 2 댓글이 누락되지 않아야 한다");
    let depth1_card = container
        .query_selector("li[data-depth='1'] > article")
        .unwrap()
        .unwrap();
    assert!(depth1_card.contains(Some(&depth2)));
    assert!(depth2.text_content().unwrap().contains("손자 답글"));
}

#[wasm_bindgen_test]
fn comment_list_renders_nothing_without_comments() {
    // Rails 댓글 목록은 비어 있을 때 빈 상태 문구를 두지 않는다.
    let container = render(|| view! { <CommentList comments=Vec::new() /> });
    assert_eq!(container.text_content().as_deref(), Some(""));
}

#[wasm_bindgen_test]
fn comment_shows_elapsed_time_like_rails() {
    let mut comments: Comments =
        serde_json::from_str(include_str!("../contract/article_posts.json")).unwrap();
    // 테스트 실행 시각과 무관하게 같은 문구가 나오도록 지금에서 3시간 전으로 둔다.
    let three_hours_ago = js_sys::Date::new(&(js_sys::Date::now() - 3.0 * 3600.0 * 1000.0).into());
    comments.posts[0].created_at = three_hours_ago.to_iso_string().into();
    comments.posts[1].created_at = "bad".to_string();
    let container = render(move || view! { <CommentList comments=comments.posts /> });

    let times = container.query_selector_all("time").unwrap();
    let first: web_sys::Element = times.item(0).unwrap().unchecked_into();
    assert_eq!(first.text_content().as_deref(), Some("대략 3시간"));
    let time_wrap = first.parent_element().unwrap();
    assert!(has_class(&time_wrap, "text-content-secondary"));
    assert!(time_wrap.query_selector("svg").unwrap().is_some());
    let invalid: web_sys::Element = times.item(1).unwrap().unchecked_into();
    assert_eq!(invalid.text_content().as_deref(), Some("bad"));
}

#[wasm_bindgen_test]
fn reactions_show_solid_icon_when_active_and_hide_zero_count() {
    let container = render(|| {
        view! {
            <Reactions
                target=ReactionTarget::Article("ruby-3-4-features".to_string())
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
    assert_eq!(like.text_content().as_deref(), Some("좋아요3"));
    assert!(has_class(&like, "text-danger-text"));
    // Rails 버튼 높이: 개수가 보이면 20px, 아이콘만이면 16px. 음수 margin은 md부터만 건다.
    assert!(has_class(&like, "md:-my-3"));
    assert!(like.inner_html().contains(r#"fill="currentColor""#));
    assert_eq!(
        like.get_attribute("aria-disabled").as_deref(),
        Some("false")
    );
    let boost: web_sys::Element = buttons.item(1).unwrap().unchecked_into();
    assert_eq!(
        boost.get_attribute("aria-pressed").as_deref(),
        Some("false")
    );
    // 0이면 숫자 없이 sr-only 라벨만 남는다.
    assert_eq!(boost.text_content().as_deref(), Some("부스트"));
    assert!(!boost.inner_html().contains(r#"fill="currentColor""#));
    assert!(boost.inner_html().contains(r#"stroke="currentColor""#));
    let status = container.query_selector("[role=status]").unwrap().unwrap();
    assert_eq!(status.text_content().as_deref(), Some(""));
}

// 더 보기·반응 토글·복사는 dispatch가 돌려준 ActionAbortHandle을 버린다. reactive_graph는 Sender drop을
// 취소로 보지 않으므로(oneshot Receiver가 FusedFuture로 종료 처리) 응답이 반영돼야 한다. Leptos를 올려
// 이 동작이 바뀌면 이 테스트가 잡는다.
#[wasm_bindgen_test]
async fn action_applies_result_even_when_abort_handle_is_dropped() {
    let owner = Owner::new();
    owner.set();
    let dropped = Action::new_local(|n: &i32| {
        let n = *n;
        async move {
            leptos::task::tick().await;
            n + 1
        }
    });
    dropped.dispatch(1);
    let kept = Action::new_local(|n: &i32| {
        let n = *n;
        async move {
            leptos::task::tick().await;
            n + 1
        }
    });
    let _handle = kept.dispatch(1);
    for _ in 0..5 {
        leptos::task::tick().await;
    }
    assert_eq!(kept.value().get_untracked(), Some(2), "핸들을 보관한 경우");
    assert_eq!(dropped.value().get_untracked(), Some(2), "핸들을 버린 경우");
}

#[wasm_bindgen_test]
fn meta_apply_creates_description_when_missing() {
    let document = document();
    if let Ok(Some(existing)) = document.query_selector(r#"meta[name="description"]"#) {
        existing.remove();
    }
    news_spa::meta::apply(
        &serde_json::from_str::<news_spa::types::Meta>(
            r#"{"lang":"ko","title":"T","description":"설명","robots":"index, follow","canonical":"/"}"#,
        )
        .unwrap(),
    );
    let tag = document
        .query_selector(r#"meta[name="description"]"#)
        .unwrap()
        .expect("description meta");
    assert_eq!(tag.get_attribute("content").as_deref(), Some("설명"));
}

#[wasm_bindgen_test]
fn meta_apply_replaces_article_tags_when_navigating_to_a_listing() {
    use news_spa::{meta, types::Meta};

    let document = document();
    let article: Meta =
        serde_json::from_str(include_str!("../contract/meta_article.json")).unwrap();
    meta::apply(&article);
    assert_eq!(
        document
            .query_selector("link[rel=canonical]")
            .unwrap()
            .unwrap()
            .get_attribute("href")
            .as_deref(),
        Some(article.canonical.as_str())
    );
    assert!(
        document
            .query_selector("script[type='application/ld+json']")
            .unwrap()
            .is_some()
    );
    assert!(
        document
            .query_selector("meta[property='article:published_time']")
            .unwrap()
            .is_some()
    );
    assert!(
        document
            .query_selector("meta[property='og:image']")
            .unwrap()
            .is_some()
    );

    // 첫 페이지의 로봇 지시와 JSON-LD도 다음 페이지에 남아서는 안 된다.
    let listing: Meta = serde_json::from_str(
        r#"{
        "lang":"ja","title":"記事一覧","robots":"noindex, follow","canonical":"/articles",
        "og":{"type":"website"},"json_ld":[]
    }"#,
    )
    .unwrap();
    meta::apply(&listing);
    assert_eq!(
        document
            .document_element()
            .unwrap()
            .get_attribute("lang")
            .as_deref(),
        Some("ja")
    );
    assert_eq!(
        document
            .query_selector("link[rel=canonical]")
            .unwrap()
            .unwrap()
            .get_attribute("href")
            .as_deref(),
        Some("/articles")
    );
    assert!(
        document
            .query_selector("meta[name=robots][content='noindex, follow']")
            .unwrap()
            .is_some()
    );
    assert!(
        document
            .query_selector("meta[property='og:type'][content=website]")
            .unwrap()
            .is_some()
    );
    assert!(
        document
            .query_selector("script[type='application/ld+json']")
            .unwrap()
            .is_none()
    );
    assert!(
        document
            .query_selector("meta[property^='article:']")
            .unwrap()
            .is_none()
    );
    assert!(
        document
            .query_selector("meta[property='og:image']")
            .unwrap()
            .is_none()
    );
    // 설명이 없는 화면으로 이동하면 앞 화면의 설명이 남지 않는다(셸과 같은 결과, #1199).
    for selector in [
        "meta[name=description]",
        "meta[property='og:description']",
        "meta[name='twitter:description']",
    ] {
        assert!(
            document.query_selector(selector).unwrap().is_none(),
            "{selector}"
        );
    }

    meta::apply(&article);
    assert!(
        document
            .query_selector("meta[name=robots][content='noindex, follow']")
            .unwrap()
            .is_none()
    );
}

fn comment_actions() -> CommentActions {
    CommentActions::new(
        CommentTarget::Article("ruby-3-4-features".to_string()),
        "/api/v1".to_string(),
        "/login".to_string(),
        Callback::new(|_| {}),
    )
}

fn input_text(element: &web_sys::Element, value: &str) {
    let area: web_sys::HtmlTextAreaElement = element.clone().unchecked_into();
    area.set_value(value);
    // leptos는 이벤트를 위임하므로 버블링하는 input 이벤트를 보낸다.
    let event: web_sys::Event = js_sys::eval("new Event('input', { bubbles: true })")
        .unwrap()
        .unchecked_into();
    area.dispatch_event(&event).unwrap();
}

#[wasm_bindgen_test]
async fn comment_form_matches_rails_and_counts_characters() {
    let container = render(|| {
        provide_context(comment_actions());
        view! { <CommentForm can_comment=true /> }
    });
    assert_eq!(text(&container, "h3"), "댓글 작성");
    assert_eq!(text(&container, "label"), "댓글 내용");
    let area = container.query_selector("textarea").unwrap().unwrap();
    assert_eq!(
        area.get_attribute("placeholder").as_deref(),
        Some("댓글을 입력하세요...")
    );
    assert_eq!(area.get_attribute("maxlength").as_deref(), Some("1000"));
    let label = container.query_selector("label").unwrap().unwrap();
    assert_eq!(label.get_attribute("for"), area.get_attribute("id"));
    assert_eq!(text(&container, "[data-counter]"), "0/1000");
    input_text(&area, "안녕하세요😀");
    leptos::task::tick().await;
    // maxlength와 같이 UTF-16 코드 단위로 센다(한글 5 + 서로게이트 쌍 이모지 2 = 7).
    assert_eq!(text(&container, "[data-counter]"), "7/1000");
    assert!(
        container
            .text_content()
            .unwrap()
            .contains("정중하고 건설적인 댓글을 작성해 주세요.")
    );
    let submit = container
        .query_selector("button[type=submit]")
        .unwrap()
        .unwrap();
    assert_eq!(submit.text_content().as_deref(), Some("댓글 작성"));
    assert!(has_class(&submit, "bg-info-solid") && has_class(&submit, "focus-visible:ring-2"));
}

#[wasm_bindgen_test]
fn comment_form_shows_login_prompt_when_signed_out() {
    let container = render(|| {
        provide_context(comment_actions());
        view! { <CommentForm can_comment=false /> }
    });
    assert_eq!(text(&container, "h3"), "댓글 작성");
    assert!(container.query_selector("textarea").unwrap().is_none());
    assert!(
        container
            .text_content()
            .unwrap()
            .contains("댓글을 작성하려면 로그인이 필요합니다.")
    );
    let link = container.query_selector("a").unwrap().unwrap();
    assert_eq!(link.text_content().as_deref(), Some("로그인"));
    assert!(has_class(&link, "min-h-11") && has_class(&link, "min-w-11"));
    assert!(
        link.get_attribute("href")
            .unwrap()
            .starts_with("/login?return_to=")
    );
}

#[wasm_bindgen_test]
async fn comment_actions_show_delete_and_toggle_reply_form() {
    let mut comments: Comments =
        serde_json::from_str(include_str!("../contract/article_posts.json")).unwrap();
    // 교차 조합: 남의 루트(deletable=false, replyable=true), 내 답글(deletable=true, replyable=false).
    comments.posts[0].deletable = false;
    comments.posts[0].replyable = true;
    comments.posts[1].deletable = true;
    comments.posts[1].replyable = false;
    let container = render(move || {
        provide_context(comment_actions());
        view! { <CommentList comments=comments.posts /> }
    });
    let root = container
        .query_selector("li[data-depth='0'] > article")
        .unwrap()
        .unwrap();
    assert!(
        root.query_selector(":scope > div > header button")
            .unwrap()
            .is_none()
    );

    let reply_card = container
        .query_selector("li[data-depth='1'] > article")
        .unwrap()
        .unwrap();
    let delete = reply_card.query_selector("header button").unwrap().unwrap();
    assert_eq!(delete.text_content().as_deref(), Some("삭제"));
    assert!(
        has_class(&delete, "text-danger-text")
            && has_class(&delete, "min-h-11")
            && has_class(&delete, "focus-visible:ring-offset-surface-muted")
    );
    assert!(
        reply_card
            .query_selector("button[aria-expanded]")
            .unwrap()
            .is_none()
    );

    let toggle = root
        .query_selector("button[aria-expanded]")
        .unwrap()
        .unwrap();
    assert_eq!(toggle.text_content().as_deref(), Some("답글"));
    assert_eq!(
        toggle.get_attribute("aria-expanded").as_deref(),
        Some("false")
    );
    assert!(root.query_selector("[data-reply-title]").unwrap().is_none());
    toggle.unchecked_ref::<web_sys::HtmlElement>().click();
    leptos::task::tick().await;
    assert_eq!(
        toggle.get_attribute("aria-expanded").as_deref(),
        Some("true")
    );
    // 답글 양식 이름은 섹션 제목이 아니라 라벨이다(#1200).
    let title = root.query_selector("[data-reply-title]").unwrap().unwrap();
    assert_eq!(title.text_content().as_deref(), Some("답글 작성"));
    // 보이는 이름은 낭독에서 빼고, textarea의 sr-only label이 같은 이름을 한 번만 읽는다.
    assert_eq!(title.get_attribute("aria-hidden").as_deref(), Some("true"));
    let area_id = root.query_selector("textarea").unwrap().unwrap().id();
    assert_eq!(
        text(&container, &format!("label[for='{area_id}']")),
        "답글 작성"
    );
    assert!(heading_levels(&container).is_empty());
    let area = root.query_selector("textarea").unwrap().unwrap();
    assert_eq!(
        area.get_attribute("placeholder").as_deref(),
        Some("답글을 입력하세요...")
    );
    // 취소로 닫으면 토글 버튼으로 포커스가 돌아간다.
    let cancel = root
        .query_selector_all("form button")
        .unwrap()
        .item(0)
        .unwrap()
        .unchecked_into::<web_sys::HtmlElement>();
    assert_eq!(cancel.text_content().as_deref(), Some("취소"));
    cancel.click();
    leptos::task::tick().await;
    assert!(root.query_selector("[data-reply-title]").unwrap().is_none());
    assert_eq!(document().active_element().as_ref(), Some(&toggle));
}

#[wasm_bindgen_test]
async fn comment_form_keeps_draft_when_list_refreshes_with_same_can_comment() {
    let mut initial: Comments =
        serde_json::from_str(include_str!("../contract/article_posts.json")).unwrap();
    initial.can_comment = true;
    initial.posts[0].replyable = true;
    let latest = ArcRwSignal::new(Some(initial.clone()));
    let actions = comment_actions();
    let container = render({
        let latest = latest.clone();
        let actions = actions.clone();
        move || {
            provide_context(actions);
            let latest_for_memo = latest.clone();
            let can_comment =
                Memo::new(move |_| latest_for_memo.get().map(|found| found.can_comment));
            view! {
                <div>
                    {move || can_comment.get().map(|can_comment| view! { <CommentForm can_comment /> })}
                    {move || latest.get().map(|found| view! { <CommentList comments=found.posts /> })}
                </div>
            }
        }
    });
    let area = container.query_selector("#comment_body").unwrap().unwrap();
    input_text(&area, "작성 중인 댓글");
    // 루트 댓글의 답글 폼을 열어 초안과 오류 안내를 설정한다.
    let toggle = container
        .query_selector("button[aria-expanded]")
        .unwrap()
        .unwrap();
    toggle.unchecked_ref::<web_sys::HtmlElement>().click();
    leptos::task::tick().await;
    let reply_area = container
        .query_selector("li[data-depth='0'] textarea")
        .unwrap()
        .unwrap();
    input_text(&reply_area, "작성 중인 답글");
    actions.reply_error.set(Some("comments.submit_uncertain"));
    actions.reply_uncertain.set(true);
    // 루트 입력창에 포커스를 옮긴 뒤 목록이 재조회돼도 답글 폼이 포커스를 빼앗지 않아야 한다.
    area.unchecked_ref::<web_sys::HtmlElement>()
        .focus()
        .unwrap();
    leptos::task::tick().await;

    // 목록이 갱신돼도 상단 작성 초안·포커스와 열린 답글 폼의 초안·오류·잠금이 모두 유지된다.
    let mut refreshed = initial;
    refreshed.posts.truncate(1);
    latest.set(Some(refreshed));
    leptos::task::tick().await;

    let area_after: web_sys::HtmlTextAreaElement = container
        .query_selector("#comment_body")
        .unwrap()
        .unwrap()
        .unchecked_into();
    assert_eq!(area_after.value(), "작성 중인 댓글");
    assert!(!area_after.read_only());
    assert_eq!(
        document().active_element().as_ref(),
        Some(area_after.as_ref())
    );
    let reply_area_after: web_sys::HtmlTextAreaElement = container
        .query_selector("li[data-depth='0'] textarea")
        .unwrap()
        .unwrap()
        .unchecked_into();
    assert_eq!(reply_area_after.value(), "작성 중인 답글");
    assert!(!reply_area_after.read_only());
    assert!(
        container
            .query_selector("li[data-depth='0'] form [role=alert]")
            .unwrap()
            .unwrap()
            .text_content()
            .unwrap()
            .contains("등록 여부를 확인하지 못했습니다")
    );
    let reply_submit = container
        .query_selector("li[data-depth='0'] form button[type=submit]")
        .unwrap()
        .unwrap();
    assert_eq!(
        reply_submit.get_attribute("aria-disabled").as_deref(),
        Some("true")
    );
    // 입력을 수정하면 uncertain 잠금이 풀린다.
    input_text(reply_area_after.as_ref(), "작성 중인 답글 수정");
    leptos::task::tick().await;
    assert_eq!(
        reply_submit.get_attribute("aria-disabled").as_deref(),
        Some("false")
    );
    assert_eq!(
        container
            .query_selector_all("li[data-depth]")
            .unwrap()
            .length(),
        1
    );
}

fn account_container(state: AccountState) -> web_sys::HtmlElement {
    render(move || {
        let menu_state = state.clone();
        view! {
            <ul>
                <AccountPrimaryLinks state=state />
                <AccountMenu state=menu_state login_href="/login?return_to=%2Farticles".to_string() />
            </ul>
        }
    })
}

fn has(container: &web_sys::HtmlElement, selector: &str) -> bool {
    container.query_selector(selector).unwrap().is_some()
}

#[wasm_bindgen_test]
fn account_menu_shows_server_links_for_logged_in_user() {
    let account: Account = serde_json::from_str(include_str!("../contract/account.json")).unwrap();
    let container = account_container(AccountState::User(account));
    // 글 등록은 SPA 화면이라 클라이언트 라우팅으로 연다.
    let new_article = container
        .query_selector(r#"a[href="/articles/new"]"#)
        .unwrap()
        .expect("/articles/new link");
    assert_eq!(new_article.get_attribute("rel"), None);
    // 피드도 SPA 화면이다.
    let feed = container
        .query_selector(r#"a[href="/feed"]"#)
        .unwrap()
        .expect("/feed link");
    assert_eq!(feed.get_attribute("rel"), None);
    for href in ["/@john", "/account/edit"] {
        let link = container
            .query_selector(&format!(r#"a[href="{href}"]"#))
            .unwrap()
            .unwrap_or_else(|| panic!("{href} link"));
        assert_eq!(link.get_attribute("rel").as_deref(), Some("external"));
    }
    assert!(!has(&container, r#"a[href^="/login"]"#));
    // 로그아웃은 DELETE만 받아 링크가 아니라 버튼이다.
    assert!(!has(&container, r#"a[href="/logout"]"#));
    assert!(has(&container, "details button[type=button]"));
    // 사용자 메뉴는 키보드로 열리는 details/summary이고, Rails처럼 아바타를 보인다.
    // 사진이 없으면 머리글자를 보이고 이름은 스크린 리더용 글자로 읽힌다.
    assert_eq!(text(&container, "summary [aria-hidden=true]"), "J");
    assert_eq!(text(&container, "summary .sr-only"), "john");
    assert_eq!(text(&container, "details p"), "john");
}

#[wasm_bindgen_test]
fn account_menu_controls_keep_mobile_touch_targets() {
    let account = serde_json::from_str(include_str!("../contract/account.json")).unwrap();
    let container = account_container(AccountState::User(account));
    let trigger = container.query_selector("summary").unwrap().unwrap();
    assert!(has_class(&trigger, "min-h-11") && has_class(&trigger, "min-w-11"));

    let entries = container
        .query_selector_all("details a, details button")
        .unwrap();
    assert_eq!(entries.length(), 3);
    for i in 0..entries.length() {
        let link = entries
            .item(i)
            .unwrap()
            .dyn_into::<web_sys::Element>()
            .unwrap();
        assert!(has_class(&link, "min-h-11") && has_class(&link, "min-w-11"));
    }
}

#[wasm_bindgen_test]
fn account_menu_shows_avatar_image_when_present() {
    let mut account: Account =
        serde_json::from_str(include_str!("../contract/account.json")).unwrap();
    account.user.avatar_url = Some("https://example.com/a.png".into());
    let container = account_container(AccountState::User(account));
    let img = container
        .query_selector("summary img")
        .unwrap()
        .expect("avatar");
    assert_eq!(
        img.get_attribute("src").as_deref(),
        Some("https://example.com/a.png")
    );
    assert_eq!(img.get_attribute("alt").as_deref(), Some("john"));
}

#[wasm_bindgen_test]
async fn account_avatar_falls_back_for_empty_or_failed_image() {
    let mut account: Account =
        serde_json::from_str(include_str!("../contract/account.json")).unwrap();
    account.user.avatar_url = Some(String::new());
    let empty = account_container(AccountState::User(account.clone()));
    assert_eq!(text(&empty, "summary [aria-hidden=true]"), "J");
    assert!(!has(&empty, "summary img"));

    account.user.avatar_url = Some("/broken-avatar.png".into());
    let broken = account_container(AccountState::User(account));
    let img = broken.query_selector("summary img").unwrap().unwrap();
    img.dispatch_event(&web_sys::Event::new("error").unwrap())
        .unwrap();
    leptos::task::tick().await;
    assert!(!has(&broken, "summary img"));
    assert_eq!(text(&broken, "summary [aria-hidden=true]"), "J");
    assert_eq!(text(&broken, "summary .sr-only"), "john");
}

const FOOTER_CONFIG: &str = r#"{"service_name":"Ruby-News","logo_url":null,"login_url":"/login","api_base":"/api/v1",
    "service_subtitle":{"ko":"루비 AI 뉴스"},
    "footer":{"copyright_year":2025,
      "social_links":[
        {"href":"https://ruby.social/@news_kr","icon":"mastodon","rel_me":true,"label":{"ko":"Mastodon"}},
        {"href":"/rss","icon":"rss","label":{"ko":"RSS 피드"}}],
      "legal_links":[{"href":"/terms","label":{"ko":"이용약관"}}]}}"#;

#[wasm_bindgen_test]
fn site_footer_renders_configured_links_like_rails() {
    let container = render_with_config(FOOTER_CONFIG, || view! { <SiteFooter /> });
    let mastodon = container
        .query_selector(r#"footer a[href="https://ruby.social/@news_kr"]"#)
        .unwrap()
        .expect("mastodon link");
    assert_eq!(mastodon.get_attribute("target").as_deref(), Some("_blank"));
    assert_eq!(
        mastodon.get_attribute("rel").as_deref(),
        Some("me noopener noreferrer")
    );
    assert!(mastodon.query_selector("svg").unwrap().is_some());
    let rss = container
        .query_selector(r#"a[href="/rss"]"#)
        .unwrap()
        .unwrap();
    assert_eq!(
        rss.get_attribute("rel").as_deref(),
        Some("noopener noreferrer")
    );
    let terms = container
        .query_selector(r#"a[href="/terms"]"#)
        .unwrap()
        .unwrap();
    assert_eq!(terms.get_attribute("rel").as_deref(), Some("external"));
    assert!(terms.get_attribute("target").is_none());
    // 홈(/)은 SPA 경로라 router가 클라이언트에서 이동한다.
    let home = container
        .query_selector(r#"footer a[href="/"]"#)
        .unwrap()
        .expect("home link");
    assert!(home.get_attribute("rel").is_none());
    for link in [mastodon, rss, terms] {
        assert!(has_class(&link, "min-h-11") && has_class(&link, "min-w-11"));
    }
    let copyright = text(&container, "footer span.text-center");
    assert_eq!(
        copyright,
        "© 2025 Ruby-News | 루비 AI 뉴스. All Rights Reserved."
    );
}

#[wasm_bindgen_test]
async fn site_footer_theme_toggle_switches_and_persists_both_themes() {
    let root = document().document_element().unwrap();
    let previous_classes = root.class_name();
    let storage = window().local_storage().unwrap().unwrap();
    let previous_theme = storage.get_item("theme").unwrap();
    root.set_class_name("theme-light light unrelated");
    storage.remove_item("theme").unwrap();
    let container = render(|| view! { <SiteFooter /> });
    let button: web_sys::HtmlElement = container
        .query_selector("footer button")
        .unwrap()
        .expect("theme toggle")
        .unchecked_into();
    assert!(has_class(&button, "size-11"));
    assert_eq!(
        button.get_attribute("aria-label").as_deref(),
        Some("다크 모드로 전환")
    );
    for (dark, theme, next_label) in [
        (true, "dark", "라이트 모드로 전환"),
        (false, "light", "다크 모드로 전환"),
    ] {
        button.click();
        leptos::task::tick().await;
        for (name, on) in [
            ("theme-dark", dark),
            ("dark", dark),
            ("theme-light", !dark),
            ("light", !dark),
        ] {
            assert_eq!(root.class_list().contains(name), on, "{name}");
        }
        assert!(root.class_list().contains("unrelated"));
        assert_eq!(storage.get_item("theme").unwrap().as_deref(), Some(theme));
        assert_eq!(
            button.get_attribute("aria-label").as_deref(),
            Some(next_label)
        );
    }
    root.set_class_name(&previous_classes);
    match previous_theme {
        Some(theme) => storage.set_item("theme", &theme).unwrap(),
        None => storage.remove_item("theme").unwrap(),
    }
}

#[wasm_bindgen::prelude::wasm_bindgen(inline_js = r#"
export function clickWithFailingMethod(button, root, failStorage) {
    const target = failStorage ? Storage.prototype : root;
    const method = failStorage ? "setItem" : "setAttribute";
    const original = Object.getOwnPropertyDescriptor(target, method);
    target[method] = () => { throw new DOMException("test failure", "SecurityError"); };
    try { button.click(); } finally {
        if (original) Object.defineProperty(target, method, original);
        else delete target[method];
    }
}
"#)]
extern "C" {
    #[wasm_bindgen::prelude::wasm_bindgen(js_name = clickWithFailingMethod)]
    fn click_with_failing_method(
        button: &web_sys::HtmlElement,
        root: &web_sys::Element,
        fail_storage: bool,
    );
}

#[wasm_bindgen_test]
async fn theme_button_only_advances_when_the_document_theme_changes() {
    let root = document().document_element().unwrap();
    let previous_classes = root.class_name();
    let storage = window().local_storage().unwrap().unwrap();
    let previous_theme = storage.get_item("theme").unwrap();
    root.set_class_name("theme-light light");
    let container = render(|| view! { <SiteFooter /> });
    let button: web_sys::HtmlElement = container
        .query_selector("footer button")
        .unwrap()
        .unwrap()
        .unchecked_into();

    click_with_failing_method(&button, &root, false);
    leptos::task::tick().await;
    let after_dom_failure = (root.class_name(), button.get_attribute("aria-label"));
    let saved_after_dom_failure = storage.get_item("theme").unwrap();
    click_with_failing_method(&button, &root, true);
    leptos::task::tick().await;
    let after_storage_failure = (root.class_name(), button.get_attribute("aria-label"));
    let saved_after_storage_failure = storage.get_item("theme").unwrap();
    root.set_class_name(&previous_classes);
    match &previous_theme {
        Some(theme) => storage.set_item("theme", theme).unwrap(),
        None => storage.remove_item("theme").unwrap(),
    }

    assert_eq!(
        after_dom_failure,
        ("theme-light light".into(), Some("다크 모드로 전환".into()))
    );
    assert_eq!(
        after_storage_failure,
        ("theme-dark dark".into(), Some("라이트 모드로 전환".into()))
    );
    assert_eq!(saved_after_dom_failure, previous_theme);
    assert_eq!(saved_after_storage_failure, previous_theme);
}

#[wasm_bindgen_test]
fn account_menu_shows_only_login_link_for_anonymous() {
    let container = account_container(AccountState::Anonymous);
    let login = container
        .query_selector(r#"a[href="/login?return_to=%2Farticles"]"#)
        .unwrap()
        .expect("login link");
    assert_eq!(login.text_content().as_deref(), Some("로그인"));
    assert!(!has(&container, r#"a[href="/feed"]"#) && !has(&container, "summary"));
}

/// 불러오는 동안 로그인 링크 자리를 보이지 않게 잡아 둬, 응답 뒤에 검색창이 밀리지 않게 한다.
#[wasm_bindgen_test]
fn account_menu_reserves_login_space_while_loading() {
    let container = account_container(AccountState::Loading);
    let placeholder = container
        .query_selector(r#"li[aria-hidden="true"].invisible"#)
        .unwrap()
        .expect("placeholder");
    assert_eq!(placeholder.text_content().as_deref(), Some("로그인"));
    assert!(!has(&container, "a") && !has(&container, "summary"));
}

/// 로그인한 요청의 셸이면(`spa-session`) 피드·글 등록 링크와 아바타 자리를 잡는다.
#[wasm_bindgen_test]
fn account_menu_reserves_user_space_while_loading() {
    let container = account_container(AccountState::LoadingUser);
    let placeholders = container
        .query_selector_all(r#"li[aria-hidden="true"].invisible"#)
        .unwrap();
    assert_eq!(placeholders.length(), 3);
    assert_eq!(
        texts(&container, r#"li[aria-hidden="true"]"#),
        ["피드", "글 등록", ""]
    );
    assert!(has(&container, r#"li[aria-hidden="true"] span.size-8"#));
    assert!(!has(&container, "a") && !has(&container, "summary"));
}

/// `SiteHeader`가 셸 head의 `spa-session` meta를 읽어 `/account` 응답 전 3칸 자리를 잡고, 401 응답 시 로그인 링크로 전환한다.
#[wasm_bindgen_test]
async fn site_header_uses_spa_session_meta_while_loading_account() {
    set_url("/");
    let _meta = HeadMeta::install(&[("spa-session", "user")]);
    let _fetch =
        mock_fetch_status(&[("/api/v1/account", 401, r#"{"error":"unauthorized"}"#.into())]);
    hold_fetch("GET /api/v1/account");

    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <SiteHeader />
            </leptos_router::components::Router>
        }
    });

    assert_eq!(
        container
            .query_selector_all(r#"li[aria-hidden="true"].invisible"#)
            .unwrap()
            .length(),
        3
    );
    assert_eq!(
        texts(&container, r#"li[aria-hidden="true"].invisible"#),
        ["피드", "글 등록", ""]
    );
    assert!(has(
        &container,
        r#"li[aria-hidden="true"].invisible span.size-8"#
    ));

    release_fetch();
    wait_until(|| has(&container, r#"a[href*="/login"]"#)).await;
    assert_eq!(
        container
            .query_selector_all(r#"li[aria-hidden="true"].invisible"#)
            .unwrap()
            .length(),
        0
    );
}

/// 라우터의 `search`에는 `?`가 없으므로, 쿼리가 있는 화면의 로그인 링크가 `?`를 잃지 않는지 확인한다.
#[wasm_bindgen_test]
async fn site_header_login_link_keeps_query_in_return_to() {
    set_url("/articles?q=ruby");
    let _fetch =
        mock_fetch_status(&[("/api/v1/account", 401, r#"{"error":"unauthorized"}"#.into())]);

    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <SiteHeader />
            </leptos_router::components::Router>
        }
    });

    wait_until(|| has(&container, r#"a[href*="/login"]"#)).await;
    assert!(has(
        &container,
        r#"a[href="/login?return_to=%2Farticles%3Fq%3Druby"]"#
    ));
    set_url("/");
}

/// 비밀번호 재설정 화면의 헤더 로그인 링크에는 `return_to`로 재설정 토큰이 실리지 않는다.
#[wasm_bindgen_test]
async fn site_header_login_link_omits_token_on_password_edit() {
    set_url("/passwords/edit?reset_password_token=x");
    let _fetch =
        mock_fetch_status(&[("/api/v1/account", 401, r#"{"error":"unauthorized"}"#.into())]);

    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <SiteHeader />
            </leptos_router::components::Router>
        }
    });

    wait_until(|| has(&container, r#"a[href*="/login"]"#)).await;
    let href = container
        .query_selector(r#"a[href*="/login"]"#)
        .unwrap()
        .unwrap()
        .get_attribute("href")
        .unwrap();
    assert_eq!(href, "/login");
    assert!(!href.contains("reset_password_token"));
    set_url("/");
}

/// 로그인 화면의 헤더 로그인 링크는 기존 `return_to` 목적지를 덮지 않도록 `return_to` 없이 링크한다.
#[wasm_bindgen_test]
async fn site_header_login_link_does_not_overwrite_return_to_on_login() {
    set_url("/login?return_to=%2Ffeed");
    let _fetch =
        mock_fetch_status(&[("/api/v1/account", 401, r#"{"error":"unauthorized"}"#.into())]);

    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <SiteHeader />
            </leptos_router::components::Router>
        }
    });

    wait_until(|| has(&container, r#"a[href*="/login"]"#)).await;
    let href = container
        .query_selector(r#"a[href*="/login"]"#)
        .unwrap()
        .unwrap()
        .get_attribute("href")
        .unwrap();
    assert_eq!(href, "/login");
    set_url("/");
}

/// 설정의 `login_url`이 다른 경로와 쿼리를 써도 그 로그인 화면의 헤더 링크는 설정값 그대로다.
#[wasm_bindgen_test]
async fn site_header_login_link_uses_configured_login_url_on_its_own_page() {
    set_url("/sign_in?return_to=%2Ffeed");
    let _fetch =
        mock_fetch_status(&[("/api/v1/account", 401, r#"{"error":"unauthorized"}"#.into())]);

    let container = render_with_config(
        r#"{"service_name":"Ruby-News","logo_url":null,"login_url":"/sign_in?locale=ja","api_base":"/api/v1"}"#,
        || {
            view! {
                <leptos_router::components::Router>
                    <SiteHeader />
                </leptos_router::components::Router>
            }
        },
    );

    wait_until(|| has(&container, r#"a[href*="/sign_in"]"#)).await;
    assert!(has(&container, r#"a[href="/sign_in?locale=ja"]"#));
    set_url("/");
}

#[wasm_bindgen_test]
fn account_menu_renders_nothing_while_unknown() {
    let container = account_container(AccountState::Hidden);
    assert!(!has(&container, "li"));
    assert!(!has(&container, "a") && !has(&container, "summary"));
}

#[wasm_bindgen_test]
fn account_menu_closes_on_outside_click_and_escape() {
    let account: Account = serde_json::from_str(include_str!("../contract/account.json")).unwrap();
    let container = account_container(AccountState::User(account));
    let details: web_sys::HtmlDetailsElement = container
        .query_selector("details")
        .unwrap()
        .unwrap()
        .unchecked_into();

    details.set_open(true);
    // 메뉴 안 클릭은 닫지 않는다.
    container
        .query_selector("details p")
        .unwrap()
        .unwrap()
        .unchecked_into::<web_sys::HtmlElement>()
        .click();
    assert!(details.open());
    document().body().unwrap().click();
    assert!(!details.open(), "바깥 클릭으로 닫힌다");

    details.set_open(true);
    let init = web_sys::KeyboardEventInit::new();
    init.set_key("Escape");
    let escape =
        web_sys::KeyboardEvent::new_with_keyboard_event_init_dict("keydown", &init).unwrap();
    let summary = details
        .query_selector("summary")
        .unwrap()
        .unwrap()
        .unchecked_into::<web_sys::HtmlElement>();
    let profile = details
        .query_selector("a")
        .unwrap()
        .unwrap()
        .unchecked_into::<web_sys::HtmlElement>();
    profile.focus().unwrap();
    window().dispatch_event(&escape).unwrap();
    assert!(!details.open(), "Esc로 닫힌다");
    assert_eq!(document().active_element().as_ref(), Some(summary.as_ref()));

    details.set_open(true);
    let outside = render(|| view! { <button>"메뉴 바깥"</button> });
    let outside = outside
        .query_selector("button")
        .unwrap()
        .unwrap()
        .unchecked_into::<web_sys::HtmlElement>();
    outside.focus().unwrap();
    window().dispatch_event(&escape).unwrap();
    assert!(!details.open());
    assert_eq!(document().active_element().as_ref(), Some(outside.as_ref()));
}

fn sidebar() -> Sidebar {
    serde_json::from_str(include_str!("../contract/sidebar.json")).unwrap()
}

#[wasm_bindgen_test]
fn tags_sidebar_links_tags_and_marks_the_current_one() {
    let tags = sidebar().tags;
    let container =
        render(move || view! { <TagsSidebar tags current_tag=Some("rails".to_string()) /> });
    assert_eq!(text(&container, "aside h2"), "태그");
    let links = container.query_selector_all("a").unwrap();
    assert_eq!(links.length(), 4);
    let ruby = container
        .query_selector("a[href='/tag/ruby']")
        .unwrap()
        .unwrap();
    assert_eq!(ruby.text_content().as_deref(), Some("#ruby"));
    assert!(ruby.get_attribute("aria-current").is_none());
    assert!(has_class(&ruby, "min-h-11") && has_class(&ruby, "min-w-11"));
    let current = container
        .query_selector("a[href='/tag/rails']")
        .unwrap()
        .unwrap();
    assert_eq!(
        current.get_attribute("aria-current").as_deref(),
        Some("page")
    );
    assert!(has_class(&current, "border-brand"));
    // 색 외의 단서(DESIGN.md: Don't rely on color alone).
    assert!(has_class(&current, "font-semibold") && !has_class(&ruby, "font-semibold"));
    assert!(has_class(&ruby, "focus-visible:ring-2"));
}

#[wasm_bindgen_test]
fn tags_sidebar_shows_empty_message_without_tags() {
    let container = render(|| view! { <TagsSidebar tags=Vec::new() current_tag=None /> });
    assert_eq!(text(&container, "p"), "표시할 태그가 없습니다.");
}

#[wasm_bindgen_test]
fn recent_blog_posts_sidebar_links_author_and_post() {
    let posts = sidebar().recent_blog_posts;
    let container = render(move || view! { <RecentBlogPostsSidebar posts /> });
    assert_eq!(text(&container, "aside h2"), "최신 블로그 글");
    let title = container
        .query_selector("a[href='/@john/blog/lf-published']")
        .unwrap()
        .unwrap();
    assert_eq!(title.text_content().as_deref(), Some("발행된 긴 글"));
    let author = container
        .query_selector("a[href='/@john/blog']")
        .unwrap()
        .unwrap();
    assert!(author.text_content().unwrap().contains("존 도"));
    assert!(
        has_class(&author, "focus-visible:ring-2") && has_class(&title, "focus-visible:ring-2")
    );
    assert_eq!(text(&container, "time"), "11월 29일 12:00");
}

#[wasm_bindgen_test]
fn recent_blog_posts_sidebar_renders_nothing_without_posts() {
    let container = render(|| view! { <RecentBlogPostsSidebar posts=Vec::new() /> });
    assert!(container.query_selector("aside").unwrap().is_none());
}

#[wasm_bindgen_test]
fn article_summary_keeps_speakable_id_escapes_text_and_hides_empty_key_box() {
    let container = render(|| {
        view! {
            <ArticleSummary
                summary_key=Vec::new()
                introduction=Some("<script>alert(1)</script>".to_string())
                body_html=Some("<h2>성능 향상</h2><p>본문</p>".to_string())
                conclusion=Some("<b>결론</b>".to_string())
            />
        }
    });
    // JSON-LD speakable cssSelector 계약(#article-detail-body)을 지킨다.
    assert!(
        container
            .query_selector("#article-detail-body")
            .unwrap()
            .is_some()
    );
    // 요약 키가 비어 있으면 요약 박스를 그리지 않는다.
    assert!(
        container
            .query_selector("#summary-heading")
            .unwrap()
            .is_none()
    );
    // introduction과 conclusion은 HTML이 아니라 텍스트 노드로 이스케이프된다.
    assert!(container.query_selector("script").unwrap().is_none());
    let all_text = container.text_content().unwrap();
    assert!(all_text.contains("<script>alert(1)</script>"));
    assert!(all_text.contains("<b>결론</b>"));
    assert_eq!(text(&container, "h2"), "성능 향상");
}

/// Stitch 시안: 기사 상세는 바깥 `main`의 1400px을 다 쓰고 본문 prose만 56rem(`max-w-4xl`)으로 묶는다.
#[wasm_bindgen_test]
async fn article_show_uses_full_width_and_limits_only_body_prose() {
    let _fetch = mock_fetch(&[(
        "/api/v1/articles/ruby-3-4-features",
        include_str!("../contract/article_show.json").to_string(),
    )]);
    let container = render_app("/articles/ruby-3-4-features");
    wait_until(|| exists(&container, "article")).await;

    let wrapper = container
        .query_selector("article")
        .unwrap()
        .unwrap()
        .parent_element()
        .expect("상세 래퍼");
    assert!(has_class(&wrapper, "space-y-6"));
    assert!(!has_class(&wrapper, "max-w-6xl") && !has_class(&wrapper, "mx-auto"));

    let body = container
        .query_selector("#article-detail-body > .prose")
        .unwrap()
        .expect("본문");
    assert!(has_class(&body, "max-w-4xl") && !has_class(&body, "max-w-none"));
}

fn home_feed() -> HomeFeed {
    serde_json::from_str(include_str!("../contract/home.json")).unwrap()
}

/// 히어로·작은 카드 모두 썸네일을 가진 대표 기사 3개.
fn featured_with_thumbnails() -> Vec<FeaturedArticle> {
    let mut featured = home_feed().featured;
    for (index, article) in featured.iter_mut().enumerate() {
        article.thumbnail_url = Some(format!("/h{index}.png"));
        article.thumbnail_card_url = Some(format!("/c{index}.png"));
    }
    featured
}

#[wasm_bindgen_test]
fn featured_hero_image_uses_srcset_and_eager_loading() {
    let featured = featured_with_thumbnails();
    let container = render(move || view! { <FeaturedArticles articles=featured /> });

    assert_eq!(text(&container, "section h2"), "주요 뉴스");
    let img = container.query_selector("img").unwrap().unwrap();
    assert_eq!(img.get_attribute("src").as_deref(), Some("/h0.png"));
    assert_eq!(
        img.get_attribute("srcset").as_deref(),
        Some("/c0.png 600w, /h0.png 1200w")
    );
    assert_eq!(
        img.get_attribute("sizes").as_deref(),
        Some(news_spa::types::HERO_SIZES)
    );
    assert_eq!(img.get_attribute("loading").as_deref(), Some("eager"));
    assert_eq!(img.get_attribute("decoding").as_deref(), Some("auto"));
    assert_eq!(img.get_attribute("fetchpriority").as_deref(), Some("high"));
    assert_eq!(img.get_attribute("alt").as_deref(), Some("최근 기사 0"));
    assert!(has_class(&img, "aspect-video") && has_class(&img, "object-cover"));
    // 썸네일은 상세 링크로 감싼다.
    let link = img.parent_element().unwrap();
    assert_eq!(
        link.get_attribute("href").as_deref(),
        Some("/articles/recent-article-0")
    );
    // 제목 링크와 중복되므로 보조기기·키보드 이동에서는 뺀다.
    assert_eq!(link.get_attribute("aria-hidden").as_deref(), Some("true"));
    assert_eq!(link.get_attribute("tabindex").as_deref(), Some("-1"));
}

#[wasm_bindgen_test]
fn featured_hero_shows_original_title_and_at_most_three_summary_items() {
    let mut featured = featured_with_thumbnails();
    featured[0].base.summary_key = Some((1..=5).map(|n| format!("항목 {n}")).collect());
    let container = render(move || view! { <FeaturedArticles articles=featured /> });

    let hero = container.query_selector("article").unwrap().unwrap();
    assert_eq!(
        text(&container, "article h3 + p"),
        "최근 글 0",
        "원제는 표시 제목 아래"
    );
    let items = hero.query_selector_all("li > span.line-clamp-2").unwrap();
    assert_eq!(items.length(), 3);
}

#[wasm_bindgen_test]
fn featured_without_thumbnail_renders_card_without_img() {
    let mut featured = featured_with_thumbnails();
    featured.truncate(1);
    featured[0].thumbnail_url = None;
    featured[0].thumbnail_card_url = None;
    let container = render(move || view! { <FeaturedArticles articles=featured /> });

    assert!(container.query_selector("img").unwrap().is_none());
    assert_eq!(text(&container, "article h3 a"), "최근 기사 0");
}

#[wasm_bindgen_test]
fn featured_small_cards_are_lazy_and_have_no_summary() {
    let mut featured = featured_with_thumbnails();
    for article in &mut featured {
        article.base.summary_key = Some(vec!["요약".to_string()]);
    }
    let container = render(move || view! { <FeaturedArticles articles=featured /> });

    let cards = container.query_selector_all("article").unwrap();
    assert_eq!(cards.length(), 3);
    for index in 1..3 {
        let card: web_sys::Element = cards.item(index).unwrap().unchecked_into();
        let img = card.query_selector("img").unwrap().unwrap();
        assert_eq!(
            img.get_attribute("src").as_deref(),
            Some(format!("/c{index}.png").as_str())
        );
        assert!(img.get_attribute("srcset").is_none());
        assert_eq!(img.get_attribute("loading").as_deref(), Some("lazy"));
        assert_eq!(img.get_attribute("decoding").as_deref(), Some("async"));
        assert_eq!(img.get_attribute("fetchpriority").as_deref(), Some("auto"));
        assert!(card.query_selector("ul").unwrap().is_none());
        // 메타 줄: 좋아요·부스트 버튼.
        assert_eq!(
            card.query_selector_all("button[aria-pressed]")
                .unwrap()
                .length(),
            2
        );
    }
    let hero: web_sys::Element = cards.item(0).unwrap().unchecked_into();
    assert!(hero.query_selector("ul").unwrap().is_some());
}

#[wasm_bindgen_test]
fn featured_empty_renders_nothing() {
    let container = render(|| view! { <FeaturedArticles articles=Vec::new() /> });
    // 빈 자리 표시 주석 외에는 요소가 없다.
    assert_eq!(container.children().length(), 0);
    assert_eq!(container.text_content().unwrap_or_default(), "");
}

#[wasm_bindgen_test]
fn home_card_size_uses_home_classes() {
    let article = ruby_article();
    let list = render({
        let article = article.clone();
        move || view! { <ArticleCard article /> }
    });
    let home = render(move || view! { <ArticleCard article size=CardSize::Home /> });

    let card = home.query_selector("article").unwrap().unwrap();
    assert!(has_class(&card, "p-6") && !has_class(&card, "p-3"));
    let title = home.query_selector("h3").unwrap().unwrap();
    for class in ["text-xl", "font-bold", "leading-tight", "mb-2"] {
        assert!(has_class(&title, class), "{class}");
    }
    let subtitle = home.query_selector("h3 + p").unwrap().unwrap();
    assert!(has_class(&subtitle, "text-lg") && has_class(&subtitle, "font-medium"));
    let summary = home.query_selector("div.space-y-2").unwrap().unwrap();
    assert!(has_class(&summary, "text-base") && has_class(&summary, "mb-6"));
    let meta = home.query_selector("div.z-10").unwrap().unwrap();
    assert!(has_class(&meta, "text-sm") && has_class(&meta, "text-content-secondary"));

    // 목록 크기는 그대로다.
    let card = list.query_selector("article").unwrap().unwrap();
    assert!(has_class(&card, "p-3") && has_class(&card, "md:p-6"));
    let title = list.query_selector("h2").unwrap().unwrap();
    assert!(has_class(&title, "font-semibold") && list.query_selector("h3").unwrap().is_none());
    let meta = list.query_selector("div.z-10").unwrap().unwrap();
    assert!(has_class(&meta, "text-xs") && has_class(&meta, "text-content-muted"));
}

fn recent_comments() -> Vec<RecentComment> {
    home_feed().recent_comments
}

#[wasm_bindgen_test]
fn recent_comment_card_shows_excerpt_time_and_article_link() {
    let mut comments = recent_comments();
    comments[0].excerpt = "Tom &amp; <b>Jerry</b>".to_string();
    comments[0].author_host = Some("mastodon.social".to_string());
    comments[0].created_at = js_sys::Date::new(&(js_sys::Date::now() - 5.0 * 60_000.0).into())
        .to_iso_string()
        .into();
    let container = render(move || {
        view! {
            <leptos_router::components::Router>
                <RecentCommentsSidebar comments />
            </leptos_router::components::Router>
        }
    });

    let aside = container
        .query_selector("aside.recent-comments-sidebar")
        .unwrap()
        .unwrap();
    assert_eq!(text(&container, "aside h2"), "최근 댓글");
    let card = aside
        .query_selector("div.space-y-3 > div")
        .unwrap()
        .unwrap();
    let excerpt = card.query_selector("p.line-clamp-2").unwrap().unwrap();
    // 텍스트 노드로 그려 태그와 엔티티가 그대로 보인다.
    assert_eq!(
        excerpt.text_content().as_deref(),
        Some("Tom &amp; <b>Jerry</b>")
    );
    assert!(excerpt.query_selector("b").unwrap().is_none());
    let card_text = card.text_content().unwrap();
    assert!(card_text.contains("제인 스미스"));
    assert!(card_text.contains("mastodon.social"));
    assert!(card_text.contains("5분"), "{card_text}");
    let link = card.query_selector("a").unwrap().unwrap();
    assert_eq!(
        link.get_attribute("href").as_deref(),
        Some("/articles/ruby-3-4-features")
    );
    assert!(link.text_content().unwrap().contains("원문 보기"));
    assert!(has_class(&link, "min-h-11"));
}

#[wasm_bindgen_test]
fn recent_comment_without_article_has_no_link() {
    let mut comments = recent_comments();
    comments.truncate(1);
    comments[0].article_url = None;
    let container = render(move || {
        view! {
            <leptos_router::components::Router>
                <RecentCommentsSidebar comments />
            </leptos_router::components::Router>
        }
    });

    assert!(container.query_selector("a").unwrap().is_none());
    // 아바타가 없으면 이름 첫 글자.
    assert_eq!(text(&container, "span[aria-hidden=true]"), "제");
}

#[wasm_bindgen_test]
fn recent_comments_empty_renders_nothing() {
    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <RecentCommentsSidebar comments=Vec::new() />
            </leptos_router::components::Router>
        }
    });
    assert!(container.query_selector("aside").unwrap().is_none());
}

fn sidebar_fixture() -> Sidebar {
    serde_json::from_str(include_str!("../contract/sidebar.json")).unwrap()
}

fn render_home(feed: HomeFeed, sidebar: Option<Sidebar>) -> web_sys::HtmlElement {
    render(move || {
        view! {
            <leptos_router::components::Router>
                <HomeBody feed sidebar=Signal::stored(sidebar) />
            </leptos_router::components::Router>
        }
    })
}

/// 순서: h1, 대표, 최신 뉴스, 더 보기, 모바일 활동 블록 / 데스크톱 사이드바(블로그, 댓글, 태그).
/// 모바일에서 뉴스를 끊김 없이 먼저 읽도록 활동 블록을 더 보기 뒤에 둔다(Stitch 시안 2026-12-14).
#[wasm_bindgen_test]
fn home_orders_sections() {
    let container = render_home(home_feed(), Some(sidebar_fixture()));
    assert_heading_order(&container);
    let html = container.inner_html();
    let at = |needle: &str| {
        html.find(needle)
            .unwrap_or_else(|| panic!("{needle} missing"))
    };
    let latest = at("id=\"articlesList\"");
    let more = at("지난 글 더 보기");
    let mobile = at("mt-8 space-y-6 lg:hidden");
    let desktop = at("hidden w-72 shrink-0 space-y-6 lg:block");
    assert!(latest < more && more < mobile && mobile < desktop);
    let h1 = container.query_selector("h1").unwrap().unwrap();
    assert!(has_class(&h1, "sr-only"));
    assert_eq!(
        h1.text_content().unwrap(),
        "Ruby·Rails 개발자를 위한 한국어 AI 뉴스"
    );

    let sidebar = container
        .query_selector("div.lg\\:block.w-72")
        .unwrap()
        .expect("desktop sidebar");
    let sidebar_html = sidebar.inner_html();
    let blog = sidebar_html
        .find("최근 블로그")
        .or_else(|| sidebar_html.find("블로그"));
    let comments = sidebar_html.find("최근 댓글");
    let tags = sidebar_html.find("태그");
    assert!(blog.unwrap() < comments.unwrap() && comments.unwrap() < tags.unwrap());

    let cards = container
        .query_selector_all("#articlesList article")
        .unwrap()
        .length();
    assert_eq!(cards as usize, home_feed().articles.len());
    let more = container
        .query_selector("a[href=\"/articles\"]")
        .unwrap()
        .expect("more link");
    assert_eq!(more.text_content().unwrap(), "지난 글 더 보기→");
    assert!(more.get_attribute("rel").is_none());
}

#[wasm_bindgen_test]
fn home_mobile_block_shows_one_blog_and_one_comment() {
    let mut sidebar = sidebar_fixture();
    let post = sidebar.recent_blog_posts[0].clone();
    sidebar.recent_blog_posts.push(post);
    assert!(home_feed().recent_comments.len() >= 2);
    let container = render_home(home_feed(), Some(sidebar));
    let mobile = container
        .query_selector("div.lg\\:hidden.mt-8")
        .unwrap()
        .expect("mobile block");
    assert_eq!(mobile.query_selector_all("h2").unwrap().length(), 2);
    // 블로그 1개 + 댓글 1개
    assert_eq!(mobile.query_selector_all("time").unwrap().length(), 2);
    let desktop = container
        .query_selector("div.lg\\:block.w-72")
        .unwrap()
        .unwrap();
    // 블로그 2개 + 댓글 2개
    assert_eq!(desktop.query_selector_all("time").unwrap().length(), 4);
}

#[wasm_bindgen_test]
fn home_hides_more_link_without_articles() {
    let mut feed = home_feed();
    feed.articles.clear();
    let container = render_home(feed, Some(sidebar_fixture()));
    assert!(
        container
            .query_selector("a[href=\"/articles\"]")
            .unwrap()
            .is_none()
    );
    assert!(container.query_selector("#articlesList").unwrap().is_some());
    // 더 보기 링크가 빠져도 그 뒤의 모바일 활동 블록은 남는다.
    assert!(
        container
            .query_selector("div.lg\\:hidden.mt-8 time")
            .unwrap()
            .is_some()
    );
}

#[wasm_bindgen_test]
fn home_renders_body_when_sidebar_fails() {
    let container = render_home(home_feed(), None);
    assert!(container.query_selector("h1").unwrap().is_some());
    assert!(
        container
            .query_selector("#articlesList article")
            .unwrap()
            .is_some()
    );
    // 댓글은 /home 응답이라 사이드바 실패와 무관하게 남는다. 태그는 /sidebar에서만 온다.
    assert!(container.query_selector("time").unwrap().is_some());
    // 데스크톱 사이드바만이 아니라 모바일 활동 블록에도 댓글이 남아야 한다.
    assert!(
        container
            .query_selector("div.lg\\:hidden.mt-8 time")
            .unwrap()
            .is_some()
    );
    assert!(!container.inner_html().contains("태그"));
}

#[wasm_bindgen_test]
fn site_header_home_links_are_client_routed() {
    set_url("/");
    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <SiteHeader />
            </leptos_router::components::Router>
        }
    });
    let links = container.query_selector_all("a[href=\"/\"]").unwrap();
    assert_eq!(links.length(), 2);
    for index in 0..links.length() {
        let link: web_sys::Element = links.item(index).unwrap().unchecked_into();
        assert!(link.get_attribute("rel").is_none());
    }
}

fn set_flash_meta(content: &str) -> web_sys::Element {
    let meta = document().create_element("meta").unwrap();
    meta.set_attribute("name", "spa-flash").unwrap();
    meta.set_attribute("content", content).unwrap();
    document().head().unwrap().append_child(&meta).unwrap();
    meta
}

fn render_flash() -> web_sys::HtmlElement {
    set_url("/");
    render(|| {
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <button
                    id="flash-next"
                    on:click=move |_| {
                        leptos_router::hooks::use_navigate()("/spa-flash-next", Default::default());
                    }
                >
                    "next"
                </button>
                <button
                    id="flash-query"
                    on:click=move |_| {
                        let path = leptos_router::hooks::use_location().pathname.get_untracked();
                        leptos_router::hooks::use_navigate()(&format!("{path}?page=2"), Default::default());
                    }
                >
                    "query"
                </button>
                <button
                    id="flash-hash"
                    on:click=move |_| {
                        let location = leptos_router::hooks::use_location();
                        let path = location.pathname.get_untracked();
                        let search = location.search.get_untracked();
                        let prefix = if search.is_empty() {
                            path
                        } else {
                            format!("{path}?{search}")
                        };
                        leptos_router::hooks::use_navigate()(&format!("{prefix}#anchor"), Default::default());
                    }
                >
                    "hash"
                </button>
                <leptos_router::components::Routes fallback=|| ()>
                    <leptos_router::components::Route
                        path=leptos_router::path!("/spa-flash-next")
                        view=|| ()
                    />
                </leptos_router::components::Routes>
            </leptos_router::components::Router>
        }
    })
}

#[wasm_bindgen_test]
async fn flash_messages_render_roles_and_plain_text() {
    let meta = set_flash_meta(
        r#"[{"type":"notice","message":"저장했습니다"},{"type":"alert","message":"<b>실패</b>"}]"#,
    );
    let container = render_flash();
    meta.remove();

    let status = container.query_selector("[role=status]").unwrap().unwrap();
    assert_eq!(status.text_content().as_deref(), Some("저장했습니다"));
    assert!(has_class(&status, "mb-5") && has_class(&status, "text-success-text"));
    let alert = container.query_selector("[role=alert]").unwrap().unwrap();
    assert_eq!(alert.text_content().as_deref(), Some("<b>실패</b>"));
    assert!(
        alert.query_selector("b").unwrap().is_none(),
        "메시지는 텍스트 노드로만 그린다"
    );
}

#[wasm_bindgen_test]
async fn flash_messages_render_nothing_without_meta() {
    let container = render_flash();

    assert!(
        container
            .query_selector("[role=status], [role=alert]")
            .unwrap()
            .is_none()
    );
}

#[wasm_bindgen_test]
async fn flash_messages_disappear_when_the_client_route_changes() {
    let meta = set_flash_meta(r#"[{"type":"notice","message":"곧 사라집니다"}]"#);
    let container = render_flash();
    meta.remove();
    assert!(container.query_selector("[role=status]").unwrap().is_some());

    let next: web_sys::HtmlElement = container
        .query_selector("#flash-next")
        .unwrap()
        .unwrap()
        .unchecked_into();
    next.click();
    leptos::task::tick().await;
    leptos::task::tick().await;

    assert!(container.query_selector("[role=status]").unwrap().is_none());
}

#[wasm_bindgen_test]
async fn flash_messages_disappear_when_only_the_query_changes() {
    let meta = set_flash_meta(r#"[{"type":"notice","message":"쿼리만 바뀌어도 사라집니다"}]"#);
    let container = render_flash();
    meta.remove();
    assert!(container.query_selector("[role=status]").unwrap().is_some());

    let query: web_sys::HtmlElement = container
        .query_selector("#flash-query")
        .unwrap()
        .unwrap()
        .unchecked_into();
    query.click();
    leptos::task::tick().await;
    leptos::task::tick().await;

    assert!(container.query_selector("[role=status]").unwrap().is_none());
}

#[wasm_bindgen_test]
async fn flash_messages_stay_when_only_the_hash_changes() {
    let meta = set_flash_meta(r#"[{"type":"notice","message":"해시 이동에는 유지됩니다"}]"#);
    let container = render_flash();
    meta.remove();
    assert!(container.query_selector("[role=status]").unwrap().is_some());

    let hash: web_sys::HtmlElement = container
        .query_selector("#flash-hash")
        .unwrap()
        .unwrap()
        .unchecked_into();
    hash.click();
    leptos::task::tick().await;
    leptos::task::tick().await;

    let status = container.query_selector("[role=status]").unwrap().unwrap();
    assert_eq!(
        status.text_content().as_deref(),
        Some("해시 이동에는 유지됩니다")
    );
}

/// 전역 `fetch`를 가로채 `routes`(API 경로+쿼리 → JSON 본문)로 답한다. 없는 경로는 404.
/// 같은 경로를 메서드마다 다르게 답하려면 키 앞에 메서드를 붙인다(`"PATCH /api/v1/…"`).
/// 요청 경로가 `log`에 쌓이고, 돌려준 값이 사라질 때(테스트가 패닉해도) 진짜 `fetch`로 되돌린다.
fn mock_fetch(routes: &[(&str, String)]) -> FetchMock {
    let routes: Vec<_> = routes
        .iter()
        .map(|(path, body)| (*path, 200, body.clone()))
        .collect();
    mock_fetch_status(&routes)
}

/// `mock_fetch`와 같되 경로마다 상태 코드를 정한다. 상태 0은 응답하지 않는다(전송 중 상태 확인용).
fn mock_fetch_status(routes: &[(&str, u16, String)]) -> FetchMock {
    let table = js_sys::Map::new();
    for (path, status, body) in routes {
        let entry = js_sys::Array::of2(&(*status).into(), &body.as_str().into());
        table.set(&(*path).into(), &entry);
    }
    let log = js_sys::Array::new();
    js_sys::Function::new_with_args(
        "table, log",
        r#"
        const requests = [];
        globalThis.__fetchRequests = requests;
        globalThis.__realFetch ??= globalThis.fetch;
        globalThis.fetch = (input) => {
            const url = new URL(typeof input === "string" ? input : input.url, location.href);
            const key = url.pathname + url.search;
            const method = typeof input === "string" ? "GET" : input.method;
            log.push(key);
            // 쓰기 요청 모양 단언용: "METHOD 경로 본문"을 비동기로 남긴다.
            // 이전 mock의 지연된 text() 콜백이 새 mock의 배열을 오염시키지 않도록 인스턴스 배열에 담는다.
            if (typeof input !== "string") {
                const method = input.method;
                input.clone().text().then((body) => requests.push(`${method} ${key} ${body}`));
            }
            const [status, body] =
                table.get(`${method} ${key}`) ?? table.get(key) ?? [404, '{"error":"not_found"}'];
            if (status === 0) return new Promise(() => {});
            // 204 등 본문 없는 상태는 null 본문이어야 Response가 만들어진다.
            const reply = () => new Response(status === 204 ? null : body, {
                status,
                headers: { "Content-Type": "application/json" },
            });
            // `hold_fetch`로 붙잡은 요청은 `release_fetch` 때 답한다.
            const held = globalThis.__fetchHeld;
            if (held?.key === `${method} ${key}`) {
                return new Promise((resolve) => held.waiting.push(() => resolve(reply())));
            }
            return Promise.resolve(reply());
        };
        "#,
    )
    .call2(&wasm_bindgen::JsValue::NULL, &table, &log)
    .unwrap();
    FetchMock { log }
}

/// `mock_fetch_status`가 받은 요청의 "METHOD 경로 본문" 목록.
fn fetch_requests() -> Vec<String> {
    js_sys::Array::from(&js_sys::eval("globalThis.__fetchRequests ?? []").unwrap())
        .iter()
        .filter_map(|v| v.as_string())
        .collect()
}

const ARTICLE_POST: &str = r#"POST /api/v1/articles {"article":{"url":"https://example.com/a"}}"#;

struct FetchMock {
    log: js_sys::Array,
}

impl Drop for FetchMock {
    fn drop(&mut self) {
        js_sys::eval(
            "globalThis.fetch = globalThis.__realFetch ?? globalThis.fetch; globalThis.__fetchHeld = undefined;",
        )
        .unwrap();
    }
}

/// `"METHOD 경로"` 요청의 응답을 `release_fetch`까지 붙잡는다(전송 중 상태 확인용).
fn hold_fetch(route: &str) {
    js_sys::Reflect::set(
        &js_sys::global(),
        &"__fetchHeld".into(),
        &js_sys::eval(&format!("({{ key: {route:?}, waiting: [] }})")).unwrap(),
    )
    .unwrap();
}

/// 붙잡은 요청에 답한다.
fn release_fetch() {
    js_sys::eval(
        "const held = globalThis.__fetchHeld; globalThis.__fetchHeld = undefined; held?.waiting.forEach((reply) => reply());",
    )
    .unwrap();
}

fn logged(mock: &FetchMock) -> Vec<String> {
    mock.log.iter().filter_map(|v| v.as_string()).collect()
}

fn current_url(window: &web_sys::Window) -> String {
    let location = window.location();
    format!(
        "{}{}{}",
        location.pathname().unwrap_or_default(),
        location.search().unwrap_or_default(),
        location.hash().unwrap_or_default(),
    )
}

/// 주소가 `path`와 다를 때만 `history.replaceState`를 부른다.
/// 테스트 종료 시 주소를 복원하지 않는다. 주소에 기대는 테스트는 시작할 때 스스로 정한다.
/// 이렇게 호출 수를 줄여 Chrome의 IPC flooding protection(10초 약 200회 한도)을 피한다(#1283).
/// Chrome은 한도 초과 시 예외 없이 호출을 무시하므로, ASCII 경로는 직후 주소 반영을 단언한다.
fn set_url(path: &str) {
    let window = web_sys::window().unwrap();
    if current_url(&window) == path {
        return;
    }
    window
        .history()
        .unwrap()
        .replace_state_with_url(&wasm_bindgen::JsValue::NULL, "", Some(path))
        .unwrap();
    if path.is_ascii() {
        assert_eq!(
            current_url(&window),
            path,
            "history.replaceState가 무시되었습니다 (Chrome IPC flooding protection 가능성): {path}"
        );
    }
}

/// 조건이 맞을 때까지 타이머 틱을 기다린다(가짜 fetch의 Promise와 리소스 갱신이 끝나도록).
async fn wait_until(ready: impl FnMut() -> bool) {
    if !wait_for(ready).await {
        panic!("condition not met in time");
    }
}

/// `wait_until`과 같되 시간이 지나면 패닉 대신 거짓을 돌려준다(실패 메시지에 상태를 담을 때).
async fn wait_for(mut ready: impl FnMut() -> bool) -> bool {
    for _ in 0..200 {
        if ready() {
            return true;
        }
        let promise = js_sys::Promise::new(&mut |resolve, _| {
            web_sys::window()
                .unwrap()
                .set_timeout_with_callback_and_timeout_and_arguments_0(&resolve, 5)
                .unwrap();
        });
        wasm_bindgen_futures::JsFuture::from(promise).await.unwrap();
    }
    ready()
}

fn search_json(articles: bool, count: u32, page: u32, pages: u32, suggestions: &[&str]) -> String {
    let mut value: serde_json::Value =
        serde_json::from_str(include_str!("../contract/articles_search.json")).unwrap();
    if !articles {
        value["articles"] = serde_json::json!([]);
    }
    value["count"] = count.into();
    value["page"] = page.into();
    value["pages"] = pages.into();
    value["suggestions"] = serde_json::json!(suggestions);
    value.to_string()
}

fn render_search(search: &str, source: SearchSource, page: u32) -> web_sys::HtmlElement {
    let search = search.to_string();
    render(move || {
        view! {
            <leptos_router::components::Router>
                <ArticleSearch search source page />
            </leptos_router::components::Router>
        }
    })
}

/// Rails 검색 화면 순서: 제목 → 탭 → 건수+검색어 → 카드.
#[wasm_bindgen_test]
async fn article_search_orders_heading_tabs_count_and_cards_like_rails() {
    let log = mock_fetch(&[
        (
            "/api/v1/sidebar",
            include_str!("../contract/sidebar.json").to_string(),
        ),
        (
            "/api/v1/articles/search?q=rails&page=1",
            search_json(true, 1, 1, 1, &[]),
        ),
    ]);
    let container = render_search("rails", SearchSource::RubyNews, 1);
    wait_until(|| {
        container
            .query_selector("#articlesList article")
            .unwrap()
            .is_some()
            && exists(&container, "aside h2")
    })
    .await;
    assert_heading_order(&container);

    let html = container.inner_html();
    let at = |needle: &str| {
        html.find(needle)
            .unwrap_or_else(|| panic!("{needle} missing"))
    };
    assert!(at("<h1") < at("role=\"tablist\""));
    assert!(at("role=\"tablist\"") < at("1개의 글이 있습니다 rails"));
    assert!(at("1개의 글이 있습니다 rails") < at("<article"));
    assert_eq!(text(&container, "h1"), "지난 글들");

    let tabs = container.query_selector_all("[role=tab]").unwrap();
    assert_eq!(tabs.length(), 2);
    let ruby: web_sys::Element = tabs.item(0).unwrap().unchecked_into();
    let google: web_sys::Element = tabs.item(1).unwrap().unchecked_into();
    assert_eq!(ruby.get_attribute("aria-current").as_deref(), Some("page"));
    assert_eq!(ruby.get_attribute("aria-selected").as_deref(), Some("true"));
    assert_eq!(
        ruby.get_attribute("href").as_deref(),
        Some("/articles?search=rails&source=ruby_news")
    );
    assert!(google.get_attribute("aria-current").is_none());
    assert_eq!(
        google.get_attribute("href").as_deref(),
        Some("/articles?search=rails&source=google")
    );
    // 결과가 한 페이지면 페이지 이동이 없다.
    assert!(
        container
            .query_selector("nav[aria-label=\"페이지 이동\"]")
            .unwrap()
            .is_none()
    );
    assert!(logged(&log).contains(&"/api/v1/articles/search?q=rails&page=1".to_string()));
}

#[wasm_bindgen_test]
async fn article_search_suggests_other_terms_without_results() {
    let _log = mock_fetch(&[(
        "/api/v1/articles/search?q=zzz&page=1",
        search_json(false, 0, 1, 1, &["ruby", "rails"]),
    )]);
    let container = render_search("zzz", SearchSource::RubyNews, 1);
    wait_until(|| container.inner_html().contains("검색 결과가 없습니다.")).await;

    assert!(
        container
            .inner_html()
            .contains("다른 검색어를 시도해보세요:")
    );
    for term in ["ruby", "rails"] {
        let link = container
            .query_selector(&format!("a[href=\"/articles?search={term}\"]"))
            .unwrap()
            .unwrap_or_else(|| panic!("{term} suggestion missing"));
        assert_eq!(link.text_content().unwrap(), term);
    }
    assert!(
        container
            .query_selector("#articlesList article")
            .unwrap()
            .is_none()
    );
}

/// 현재 페이지는 응답이 아니라 URL 값(2)을 따른다.
#[wasm_bindgen_test]
async fn article_search_paginates_with_the_url_page() {
    let _log = mock_fetch(&[(
        "/api/v1/articles/search?q=rails&page=2",
        search_json(true, 40, 1, 3, &[]),
    )]);
    let container = render_search("rails", SearchSource::RubyNews, 2);
    wait_until(|| {
        container
            .query_selector("nav[aria-label=\"페이지 이동\"]")
            .unwrap()
            .is_some()
    })
    .await;

    let hrefs: Vec<(String, String)> = {
        let links = container
            .query_selector_all("nav[aria-label=\"페이지 이동\"] a")
            .unwrap();
        (0..links.length())
            .map(|i| {
                let a: web_sys::Element = links.item(i).unwrap().unchecked_into();
                (
                    a.text_content().unwrap(),
                    a.get_attribute("href").unwrap_or_default(),
                )
            })
            .collect()
    };
    let href = |page: u32| format!("/articles?search=rails&page={page}");
    assert_eq!(
        hrefs,
        vec![
            ("처음".to_string(), href(1)),
            ("이전".to_string(), href(1)),
            ("1".to_string(), href(1)),
            ("2".to_string(), href(2)),
            ("3".to_string(), href(3)),
            ("다음".to_string(), href(3)),
            ("마지막".to_string(), href(3)),
        ]
    );
    let current = container
        .query_selector("[aria-current=page]:not([role=tab])")
        .unwrap()
        .unwrap();
    assert_eq!(current.text_content().unwrap(), "2");
}

#[wasm_bindgen_test]
fn pagination_renders_nothing_for_a_single_page() {
    let container = render(
        || view! { <Pagination href_base="/articles?search=rails&".to_string() page=1 pages=1 /> },
    );
    assert!(container.query_selector("nav, a").unwrap().is_none());
}

/// 좁은 화면에서는 처음·마지막을 숨기고, 프로필처럼 더 좁은 컨테이너에서도 넘치지 않도록 줄바꿈을 허용한다.
/// 기본 클래스의 `inline-flex`가 맨 `hidden`을 이기므로 `max-sm:`으로만 숨길 수 있다.
#[wasm_bindgen_test]
fn pagination_hides_first_and_last_on_narrow_screens() {
    let container = render(
        || view! { <Pagination href_base="/articles?search=rails&".to_string() page=5 pages=10 /> },
    );
    let list = container.query_selector("nav ul").unwrap().unwrap();
    assert!(list.class_list().contains("flex-wrap"));
    assert!(list.class_list().contains("justify-center"));
    let links = container.query_selector_all("a").unwrap();
    let hidden: Vec<String> = (0..links.length())
        .map(|index| {
            links
                .item(index)
                .unwrap()
                .unchecked_into::<web_sys::Element>()
        })
        .filter(|link| link.class_list().contains("max-sm:hidden"))
        .map(|link| link.text_content().unwrap())
        .collect();
    assert_eq!(hidden, ["처음", "마지막"]);
}

#[wasm_bindgen_test]
async fn article_search_google_tab_does_not_call_the_search_api() {
    let _cse = cse_sandbox();
    let log = mock_fetch(&[]);
    let container = render_search("rails", SearchSource::Google, 1);
    assert!(
        container
            .inner_html()
            .contains("Google 프로그래밍 검색에서 관련 결과를 찾습니다.")
    );
    assert!(shown(&container, "[role=status]"));
    assert!(!shown(&container, "[role=alert]"));
    wait_until(|| {
        container
            .query_selector("[role=tablist]")
            .unwrap()
            .is_some()
    })
    .await;
    leptos::task::tick().await;

    let google = container
        .query_selector("[role=tab][aria-current=page]")
        .unwrap()
        .unwrap();
    assert_eq!(google.text_content().unwrap(), "Google");
    assert!(
        logged(&log)
            .iter()
            .all(|path| !path.contains("/articles/search"))
    );
    assert!(container.query_selector("#articlesList").unwrap().is_none());
}

/// 스크립트가 제때 뜨지 않으면(`window.google` 없음) 로딩 문구를 내리고 오류 문구를 보인다.
#[wasm_bindgen_test]
async fn google_search_shows_the_error_when_loading_times_out() {
    let _cse = cse_sandbox();
    let container = render(|| view! { <GoogleSearch query="rails".to_string() timeout_ms=10 /> });
    assert!(shown(&container, "[role=status]"));
    wait_until(|| shown(&container, "[role=alert]")).await;
    assert!(!shown(&container, "[role=status]"));
    assert_eq!(
        text(&container, "[role=alert]"),
        "Google 검색 결과를 불러오지 못했습니다. 잠시 후 다시 시도해 주세요."
    );
}

/// 두 번 렌더해도 CSE 스크립트는 한 번만 붙인다(공유 로드 Promise).
#[wasm_bindgen_test]
async fn google_search_injects_the_script_once() {
    let _cse = cse_sandbox();
    render(|| view! { <GoogleSearch query="a".to_string() /> });
    render(|| view! { <GoogleSearch query="b".to_string() /> });
    wait_until(|| google_scripts().length() > 0).await;
    leptos::task::tick().await;
    assert_eq!(google_script_appends(), 1);
    let scripts = google_scripts();
    assert_eq!(scripts.length(), 1);
    let script: web_sys::Element = scripts.item(0).unwrap().unchecked_into();
    assert_eq!(
        script.get_attribute("data-src").unwrap(),
        "https://cse.google.com/cse.js?cx=119e8b7b7b2f64488"
    );
    assert!(script.has_attribute("async"));
    // 테스트에서는 실제 요청을 보내지 않는다.
    assert!(!script.has_attribute("src"));
}

/// 스크립트 로드가 실패하면 오류를 보이고, 다음 렌더는 스크립트를 다시 붙인다.
#[wasm_bindgen_test]
async fn google_search_retries_after_the_script_fails_to_load() {
    let _cse = cse_sandbox();
    let container = render(|| view! { <GoogleSearch query="a".to_string() /> });
    wait_until(|| google_scripts().length() > 0).await;

    fail_google_script();
    wait_until(|| shown(&container, "[role=alert]")).await;
    assert_eq!(google_scripts().length(), 0);

    render(|| view! { <GoogleSearch query="b".to_string() /> });
    wait_until(|| google_scripts().length() > 0).await;
    assert_eq!(google_script_appends(), 2);
}

/// 스크립트가 로드를 마치면(`__gcse.callback`) 결과 영역을 그리고 검색어를 실행한다.
#[wasm_bindgen_test]
async fn google_search_renders_after_the_script_calls_back() {
    let cse = cse_sandbox();
    let container = render(|| view! { <GoogleSearch query="rails".to_string() /> });
    wait_until(|| google_scripts().length() > 0).await;
    assert!(shown(&container, "[role=status]"));

    let calls = cse.install_fake();
    js_sys::eval("globalThis.__gcse.callback()").unwrap();
    wait_until(|| !shown(&container, "[role=status]")).await;
    assert!(!shown(&container, "[role=alert]"));
    let calls: Vec<String> = calls.iter().filter_map(|v| v.as_string()).collect();
    assert_eq!(
        calls.last().map(String::as_str),
        Some("execute|rails"),
        "{calls:?}"
    );
}

/// 설정한 CSE ID와 `gname` 접두사가 스크립트 주소와 위젯까지 전달된다.
#[wasm_bindgen_test]
async fn google_search_uses_the_configured_engine_and_gname() {
    let cse = cse_sandbox();
    let container = render_with_config(
        r#"{"service_name":"Swift-News","logo_url":null,"login_url":"/login","api_base":"/api/v1",
            "search":{"google_cse_id":"custom-cx","gname_prefix":"swift-custom"}}"#,
        || view! { <GoogleSearch query="swift".to_string() /> },
    );
    wait_until(|| google_scripts().length() > 0).await;
    let script: web_sys::Element = google_scripts().item(0).unwrap().unchecked_into();
    assert_eq!(
        script.get_attribute("data-src").as_deref(),
        Some("https://cse.google.com/cse.js?cx=custom-cx")
    );

    let calls = cse.install_fake();
    js_sys::eval("globalThis.__gcse.callback()").unwrap();
    wait_until(|| !shown(&container, "[role=status]")).await;
    let render_call = calls.get(0).as_string().unwrap();
    assert!(render_call.contains("|swift-custom-"), "{render_call}");
}

/// CSE가 이미 떠 있으면 바로 결과 영역을 그리고 검색어를 실행한다.
#[wasm_bindgen_test]
async fn google_search_renders_results_when_cse_is_loaded() {
    let cse = cse_sandbox();
    let calls = cse.install_fake();
    let container = render(|| view! { <GoogleSearch query="rails".to_string() /> });
    wait_until(|| !shown(&container, "[role=status]")).await;
    assert!(!shown(&container, "[role=alert]"));

    let calls: Vec<String> = calls.iter().filter_map(|v| v.as_string()).collect();
    assert_eq!(calls.len(), 3, "{calls:?}");
    let render_call: Vec<&str> = calls[0].split('|').collect();
    assert_eq!(render_call[0], "render");
    assert_eq!(render_call[1], "DIV");
    assert_eq!(render_call[2], "searchresults-only");
    let gname = render_call[3];
    assert!(
        gname.starts_with("ruby-news-programming-search-"),
        "{gname}"
    );
    assert_eq!(render_call[4], "_blank");
    assert_eq!(calls[1], format!("getElement|{gname}"));
    assert_eq!(calls[2], "execute|rails");
    let div: web_sys::Node = js_sys::Reflect::get(&web_sys::window().unwrap(), &"__cseDiv".into())
        .unwrap()
        .unchecked_into();
    assert!(container.contains(Some(&div)));
}

/// 라우터로 검색어가 바뀌면 이전 결과를 버리고 새 검색어로 다시 요청한다.
#[wasm_bindgen_test]
async fn articles_index_refetches_when_the_search_query_changes() {
    set_url("/");
    let log = mock_fetch(&[
        (
            "/api/v1/articles/search?q=alpha&page=1",
            search_json(true, 1, 1, 1, &[]),
        ),
        (
            "/api/v1/articles/search?q=beta&page=1",
            search_json(false, 0, 1, 1, &["gamma"]),
        ),
    ]);
    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <button id="go-alpha" on:click=|_| leptos_router::hooks::use_navigate()("/articles?search=alpha", Default::default())>"a"</button>
                <button id="go-beta" on:click=|_| leptos_router::hooks::use_navigate()("/articles?search=beta", Default::default())>"b"</button>
                <ArticlesIndex />
            </leptos_router::components::Router>
        }
    });
    let click = |id: &str| {
        let button: web_sys::HtmlElement = container
            .query_selector(id)
            .unwrap()
            .unwrap()
            .unchecked_into();
        button.click();
    };

    click("#go-alpha");
    wait_until(|| container.inner_html().contains("1개의 글이 있습니다 alpha")).await;
    assert!(
        container
            .query_selector("#articlesList article")
            .unwrap()
            .is_some()
    );

    click("#go-beta");
    wait_until(|| container.inner_html().contains("0개의 글이 있습니다 beta")).await;
    assert!(
        container
            .query_selector("#articlesList article")
            .unwrap()
            .is_none()
    );
    assert!(!container.inner_html().contains("1개의 글이 있습니다 alpha"));
    assert!(logged(&log).contains(&"/api/v1/articles/search?q=beta&page=1".to_string()));
}

/// 헤더 검색은 전체 페이지를 다시 읽지 않고 클라이언트 라우팅으로 이동한다.
#[wasm_bindgen_test]
async fn site_header_search_routes_on_the_client() {
    set_url("/");
    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <SiteHeader />
            </leptos_router::components::Router>
        }
    });
    let input = container
        .query_selector("input[name=search]")
        .unwrap()
        .unwrap();
    js_sys::Reflect::set(&input, &"value".into(), &"ruby".into()).unwrap();
    let submit: web_sys::HtmlElement = container
        .query_selector("form[role=search] button[type=submit]")
        .unwrap()
        .unwrap()
        .unchecked_into();
    submit.click();
    let location = web_sys::window().unwrap().location();
    wait_until(|| location.search().unwrap_or_default() == "?search=ruby").await;
    assert_eq!(location.pathname().unwrap(), "/articles");
}

/// 헤더를 로그인 상태로 그린다. `/account`는 계정 fixture로 답하고, 로그아웃 요청은 `logout_status`로 답한다.
async fn render_logged_in_header(
    logout_status: u16,
) -> (web_sys::HtmlElement, RwSignal<Option<String>>, FetchMock) {
    set_url("/articles");
    let navigated = RwSignal::new(None::<String>);
    let mock = mock_fetch_status(&[
        (
            "/api/v1/account",
            200,
            include_str!("../contract/account.json").to_string(),
        ),
        ("DELETE /api/v1/auth/logout", logout_status, String::new()),
    ]);
    let container = render(move || {
        provide_context(ServerNavigate(navigated));
        view! {
            <leptos_router::components::Router>
                <SiteHeader />
            </leptos_router::components::Router>
        }
    });
    wait_until(|| exists(&container, "details button[type=button]")).await;
    (container, navigated, mock)
}

/// 로그아웃은 링크가 아니라 버튼이고, 로그아웃 API를 부른 뒤 홈을 전체 페이지로 다시 연다.
#[wasm_bindgen_test]
async fn site_header_logout_calls_api_then_reloads_home() {
    let (container, navigated, _mock) = render_logged_in_header(204).await;
    assert!(!exists(&container, r#"a[href="/logout"]"#));
    click(&container, "details button[type=button]");
    wait_until(|| navigated.get_untracked().is_some()).await;

    assert_eq!(writes(), ["DELETE /api/v1/auth/logout "]);
    assert_eq!(navigated.get_untracked().as_deref(), Some("/"));
}

/// 로그아웃 500 실패는 이동하지 않고 메뉴에 오류를 알리며 버튼을 되살린다. 401(이미 만료)은 홈으로 이동한다.
#[wasm_bindgen_test]
async fn site_header_logout_shows_error_on_500_and_reloads_on_401() {
    let (container, navigated, _mock) = render_logged_in_header(500).await;
    click(&container, "details button[type=button]");
    wait_until(|| text(&container, "details [role=alert]").contains("로그아웃하지 못했습니다."))
        .await;

    assert_eq!(writes(), ["DELETE /api/v1/auth/logout "]);
    assert_eq!(navigated.get_untracked(), None);
    let button = container
        .query_selector("details button[type=button]")
        .unwrap()
        .unwrap();
    assert!(!button.has_attribute("disabled"));

    let (container_401, navigated_401, _mock_401) = render_logged_in_header(401).await;
    click(&container_401, "details button[type=button]");
    wait_until(|| navigated_401.get_untracked().is_some()).await;
    assert_eq!(navigated_401.get_untracked().as_deref(), Some("/"));
}

#[component]
fn PushFlash() -> impl IntoView {
    let flash = expect_context::<Flash>();
    view! {
        <button id="flash-push" on:click=move |_| flash.push("notice", "등록했습니다".into())>
            "push"
        </button>
    }
}

#[wasm_bindgen_test]
async fn pushed_flash_survives_the_first_navigation_only() {
    set_url("/");
    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <PushFlash />
                <button id="go-one" on:click=|_| leptos_router::hooks::use_navigate()("/spa-flash-one", Default::default())>"1"</button>
                <button id="go-two" on:click=|_| leptos_router::hooks::use_navigate()("/spa-flash-two", Default::default())>"2"</button>
            </leptos_router::components::Router>
        }
    });
    let click = |id: &str| {
        let button: web_sys::HtmlElement = container
            .query_selector(id)
            .unwrap()
            .unwrap()
            .unchecked_into();
        button.click();
    };
    let status = || {
        container
            .query_selector("[role=status]")
            .unwrap()
            .and_then(|e| e.text_content())
    };

    click("#flash-push");
    click("#go-one");
    let location = web_sys::window().unwrap().location();
    wait_until(|| location.pathname().unwrap() == "/spa-flash-one").await;
    leptos::task::tick().await;
    leptos::task::tick().await;
    assert_eq!(status().as_deref(), Some("등록했습니다"));

    click("#go-two");
    wait_until(|| location.pathname().unwrap() == "/spa-flash-two").await;
    leptos::task::tick().await;
    leptos::task::tick().await;
    assert_eq!(status(), None);
}

/// 셸과 같이 FlashMessages 옆에 등록 화면을 두고, 이동 뒤 기사 경로를 비운 화면으로 받는다.
fn render_article_new() -> web_sys::HtmlElement {
    set_url("/articles/new");
    render(|| {
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <leptos_router::components::Routes fallback=|| ()>
                    <leptos_router::components::Route path=leptos_router::path!("/articles/new") view=ArticleNew />
                    <leptos_router::components::Route path=leptos_router::path!("/articles/:slug") view=|| view! { <p id="show-page">"show"</p> } />
                </leptos_router::components::Routes>
            </leptos_router::components::Router>
        }
    })
}

fn submit_url(container: &web_sys::HtmlElement, url: &str) {
    let input = container
        .query_selector("input#article_url")
        .unwrap()
        .unwrap();
    js_sys::Reflect::set(&input, &"value".into(), &url.into()).unwrap();
    input
        .dispatch_event(&web_sys::Event::new("input").unwrap())
        .unwrap();
    let submit: web_sys::HtmlElement = container
        .query_selector("form button[type=submit]")
        .unwrap()
        .unwrap()
        .unchecked_into();
    submit.click();
}

/// Rails `Views::Articles::New` 순서: 배지 → 제목 → 부제 → 폼(라벨·입력·제출) → 목록 링크.
#[wasm_bindgen_test]
async fn article_new_orders_badge_heading_form_and_back_link_like_rails() {
    let container = render_article_new();
    wait_until(|| container.query_selector("form").unwrap().is_some()).await;

    let html = container.inner_html();
    let positions: Vec<usize> = [
        "Article Intake",
        "<h1",
        "URL을 입력하면 수집과 요약 처리를 시작합니다.",
        "<form",
        "for=\"article_url\"",
        "id=\"article_url\"",
        "type=\"submit\"",
        "href=\"/articles\"",
    ]
    .iter()
    .map(|needle| {
        html.find(needle)
            .unwrap_or_else(|| panic!("{needle} missing"))
    })
    .collect();
    assert!(positions.windows(2).all(|w| w[0] < w[1]), "{positions:?}");
    assert_eq!(text(&container, "h1"), "새 글 등록");
    assert_eq!(text(&container, "label[for=article_url]"), "URL");
    assert_eq!(text(&container, "form button[type=submit]"), "등록");
    assert_eq!(text(&container, "a[href='/articles']"), "목록으로 돌아가기");
    assert!(
        container
            .query_selector("#error_explanation")
            .unwrap()
            .is_none()
    );
}

#[wasm_bindgen_test]
async fn article_new_shows_validation_errors() {
    let _fetch = mock_fetch_status(&[(
        "/api/v1/articles",
        422,
        r#"{"error":"validation_failed","messages":["URL 형식이 올바르지 않습니다","이미 폐기된 글입니다"],"fields":{"url":["형식이 올바르지 않습니다"]}}"#.into(),
    )]);
    let container = render_article_new();
    wait_until(|| container.query_selector("form").unwrap().is_some()).await;

    submit_url(&container, "nope");
    wait_until(|| {
        container
            .query_selector("#error_explanation")
            .unwrap()
            .is_some()
    })
    .await;

    assert_eq!(
        text(&container, "#error_explanation h2"),
        "2건의 오류로 인해 글을 저장할 수 없습니다:"
    );
    let items: Vec<String> = (0..2)
        .map(|i| {
            container
                .query_selector_all("#error_explanation li")
                .unwrap()
                .item(i)
                .unwrap()
                .text_content()
                .unwrap()
        })
        .collect();
    assert_eq!(
        items,
        ["URL 형식이 올바르지 않습니다", "이미 폐기된 글입니다"]
    );
    let input = container
        .query_selector("input#article_url")
        .unwrap()
        .unwrap();
    assert!(has_class(&input, "border-danger-text"));
    assert!(!has_class(&input, "border-input"));
    assert_eq!(
        text(&container, "input#article_url + p"),
        "형식이 올바르지 않습니다"
    );
}

#[wasm_bindgen_test]
async fn article_new_shows_rate_limit_message() {
    let _fetch = mock_fetch_status(&[(
        "/api/v1/articles",
        429,
        r#"{"error":"rate_limited","message":"잠시 후 다시 시도하세요"}"#.into(),
    )]);
    let container = render_article_new();
    wait_until(|| container.query_selector("form").unwrap().is_some()).await;

    submit_url(&container, "https://example.com/a");
    wait_until(|| {
        container
            .query_selector("#error_explanation")
            .unwrap()
            .is_some()
    })
    .await;

    assert_eq!(
        text(&container, "#error_explanation li"),
        "잠시 후 다시 시도하세요"
    );
    let input = container
        .query_selector("input#article_url")
        .unwrap()
        .unwrap();
    assert!(has_class(&input, "border-input"));
}

#[wasm_bindgen_test]
async fn article_new_disables_submit_while_sending() {
    let fetch = mock_fetch_status(&[("/api/v1/articles", 0, String::new())]);
    let container = render_article_new();
    wait_until(|| container.query_selector("form").unwrap().is_some()).await;

    submit_url(&container, "https://example.com/a");
    wait_until(|| {
        container
            .query_selector("form button[type=submit]")
            .unwrap()
            .unwrap()
            .has_attribute("disabled")
    })
    .await;

    // 비활성 버튼을 건너뛴 제출(Enter 키 등)도 pending 가드가 두 번째 요청을 막는다.
    let form = container.query_selector("form").unwrap().unwrap();
    js_sys::Function::new_with_args(
        "form",
        r#"form.dispatchEvent(new Event("submit", { bubbles: true, cancelable: true }))"#,
    )
    .call1(&wasm_bindgen::JsValue::NULL, &form)
    .unwrap();
    wait_until(|| !fetch_requests().is_empty()).await;
    leptos::task::tick().await;
    assert_eq!(logged(&fetch), ["/api/v1/articles"]);
    assert_eq!(fetch_requests(), [ARTICLE_POST]);
}

async fn assert_submit_moves_with_flash(status: u16, body: &str, message: &str) {
    let fetch = mock_fetch_status(&[("/api/v1/articles", status, body.into())]);
    let container = render_article_new();
    wait_until(|| container.query_selector("form").unwrap().is_some()).await;

    submit_url(&container, "https://example.com/a");
    let location = web_sys::window().unwrap().location();
    wait_until(|| location.pathname().unwrap() == "/articles/ruby-3-4").await;
    wait_until(|| container.query_selector("#show-page").unwrap().is_some()).await;
    leptos::task::tick().await;
    leptos::task::tick().await;

    assert_eq!(text(&container, "[role=status]"), message);
    assert_eq!(logged(&fetch), ["/api/v1/articles"]);
    wait_until(|| !fetch_requests().is_empty()).await;
    assert_eq!(fetch_requests(), [ARTICLE_POST]);
}

#[wasm_bindgen_test]
async fn article_new_moves_to_the_created_article_with_flash() {
    assert_submit_moves_with_flash(
        201,
        r#"{"slug":"ruby-3-4","status":"created"}"#,
        "글이 성공적으로 등록되었습니다.",
    )
    .await;
}

#[wasm_bindgen_test]
async fn article_new_moves_to_the_existing_article_with_flash() {
    assert_submit_moves_with_flash(
        200,
        r#"{"slug":"ruby-3-4","status":"exists"}"#,
        "이미 등록된 글입니다.",
    )
    .await;
}

#[wasm_bindgen_test]
async fn meta_sync_leaves_page_views_to_ga4_history_tracking() {
    struct GtagGuard;

    impl Drop for GtagGuard {
        fn drop(&mut self) {
            let _ = js_sys::eval("delete window.gtag");
        }
    }

    set_url("/articles");
    let _fetch = mock_fetch(&[(
        "/api/v1/meta?path=%2Farticles%2Fruby",
        r#"{"lang":"ko","title":"Ruby 상세","robots":"index, follow","canonical":"/articles/ruby"}"#.into(),
    )]);
    let _gtag = {
        js_sys::eval(
            "window.gtag = (...args) => window.gtag.calls.push(args); window.gtag.calls = []",
        )
        .unwrap();
        GtagGuard
    };
    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <button id="go-detail" on:click=|_| leptos_router::hooks::use_navigate()("/articles/ruby", Default::default())>"기사"</button>
                <news_spa::meta::MetaSync />
            </leptos_router::components::Router>
        }
    });
    leptos::task::tick().await;
    click(&container, "#go-detail");
    wait_until(|| document().title() == "Ruby 상세").await;
    let calls = js_sys::eval("window.gtag.calls.length").unwrap();
    assert_eq!(calls.as_f64(), Some(0.0));
}

/// 검색어만 바뀌어도(같은 `/articles`) 셸이 낸 이전 검색 결과 ItemList를 지우고, 다른 JSON-LD는 남긴다.
#[wasm_bindgen_test]
async fn meta_sync_drops_the_item_list_when_the_query_changes() {
    set_url("/articles?search=a");
    let head = document().head().unwrap();
    let tags: Vec<web_sys::Element> = [
        ("link", None),
        (
            "script",
            Some(r#"{"@type":"ItemList","itemListElement":[]}"#),
        ),
        ("script", Some(r#"{"@type":"WebSite"}"#)),
    ]
    .into_iter()
    .map(|(name, json)| {
        let tag = document().create_element(name).unwrap();
        match json {
            Some(json) => {
                tag.set_attribute("type", "application/ld+json").unwrap();
                tag.set_text_content(Some(json));
            }
            // 서버가 채운 head처럼 canonical이 있으면 첫 화면에서 /meta를 부르지 않는다.
            None => tag.set_attribute("rel", "canonical").unwrap(),
        }
        head.append_child(&tag).unwrap();
        tag
    })
    .collect();
    let item_list = || {
        head.query_selector_all("script[type='application/ld+json']")
            .unwrap()
            .length()
    };

    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <button id="go-b" on:click=|_| leptos_router::hooks::use_navigate()("/articles?search=b", Default::default())>"b"</button>
                <news_spa::meta::MetaSync />
            </leptos_router::components::Router>
        }
    });
    leptos::task::tick().await;
    assert_eq!(item_list(), 2);

    let button: web_sys::HtmlElement = container
        .query_selector("#go-b")
        .unwrap()
        .unwrap()
        .unchecked_into();
    button.click();
    wait_until(|| item_list() == 1).await;
    assert!(!head.inner_html().contains("ItemList"));
    assert!(head.inner_html().contains("WebSite"));
    for tag in tags {
        tag.remove();
    }
}

/// 글·블로그 상세를 셸과 같이 FlashMessages 옆에 두고, 삭제 뒤 이동처(블로그 목록)는 비운 화면으로 받는다.
fn render_post_show(path: &str) -> web_sys::HtmlElement {
    set_url(path);
    render(|| {
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <leptos_router::components::Routes fallback=|| ()>
                    <leptos_router::components::Route path=leptos_router::path!("/posts/:slug") view=PostShow />
                    <leptos_router::components::Route path=leptos_router::path!("/:handle/blog/:slug") view=BlogPostShow />
                    <leptos_router::components::Route path=leptos_router::path!("/:handle/blog") view=|| view! { <p id="blog-index">"blog"</p> } />
                </leptos_router::components::Routes>
            </leptos_router::components::Router>
        }
    })
}

const SHORT_ROOT_ID: u64 = 1019006646;
const BLOG_ID: u64 = 1019006645;

/// 짧은 글 스레드에 원격(마스토돈) 작성자 답글을 더한다.
fn short_thread_json() -> String {
    let mut thread: serde_json::Value =
        serde_json::from_str(include_str!("../contract/post_thread.json")).unwrap();
    let mut remote = thread["replies"][0].clone();
    remote["id"] = 1019006648u64.into();
    remote["slug"] = "remote-reply".into();
    remote["created_at"] = "2026-12-06T08:43:30.000+09:00".into();
    remote["author_name"] = "원격 작성자".into();
    remote["author_username"] = serde_json::Value::Null;
    remote["author_actor_path"] = "/actors/7".into();
    thread["replies"].as_array_mut().unwrap().push(remote);
    thread.to_string()
}

fn blog_thread_json(owned: bool) -> String {
    let mut thread: serde_json::Value =
        serde_json::from_str(include_str!("../contract/blog_thread.json")).unwrap();
    thread["root"]["owned"] = owned.into();
    thread.to_string()
}

/// GET을 뺀 쓰기 요청("METHOD 경로 본문").
fn writes() -> Vec<String> {
    fetch_requests()
        .into_iter()
        .filter(|request| !request.starts_with("GET "))
        .collect()
}

fn click(container: &web_sys::HtmlElement, selector: &str) {
    let element: web_sys::HtmlElement = container
        .query_selector(selector)
        .unwrap()
        .unwrap_or_else(|| panic!("{selector} not found"))
        .unchecked_into();
    element.click();
}

/// Rails `Views::Posts::Show`: 피드 링크 → root 카드 → 답글 카드(created_at 순). 작성자는 로컬이면 프로필, 원격이면 actor로 잇는다.
#[wasm_bindgen_test]
async fn post_show_renders_the_short_thread_like_rails() {
    let _fetch = mock_fetch(&[("/api/v1/posts/abc", short_thread_json())]);
    let container = render_post_show("/posts/abc");
    wait_until(|| {
        container
            .query_selector("#post_1019006648")
            .unwrap()
            .is_some()
    })
    .await;

    assert!(container.query_selector(".max-w-2xl").unwrap().is_some());
    assert!(container.query_selector(".max-w-4xl").unwrap().is_none());
    assert_eq!(text(&container, r#"a[href="/feed"]"#), "피드로 돌아가기");
    let ids: Vec<String> = (0..3)
        .map(|i| {
            container
                .query_selector_all("[id^=post_]")
                .unwrap()
                .item(i)
                .unwrap()
                .unchecked_into::<web_sys::Element>()
                .id()
        })
        .collect();
    assert_eq!(
        ids,
        [
            format!("post_{SHORT_ROOT_ID}"),
            "post_1019006647".to_string(),
            "post_1019006648".to_string()
        ]
    );
    assert_eq!(text(&container, r#"a[href="/@jane"]"#), "제인 스미스");
    assert_eq!(text(&container, r#"a[href="/actors/7"]"#), "원격 작성자");
    assert_eq!(text(&container, r#"a[href="/@john"]"#), "존 도");
    // 본문은 서버가 정제한 HTML, 시각은 퍼머링크로 잇는다.
    let root = container
        .query_selector(&format!("#post_{SHORT_ROOT_ID}"))
        .unwrap()
        .unwrap();
    assert!(root.inner_html().contains("<p>원글</p>"));
    assert!(
        root.query_selector(r#"a[href="/posts/1bnv-z9deeacjnxd-5sa-q"] time"#)
            .unwrap()
            .is_some()
    );
    assert!(root.text_content().unwrap().contains("#ruby"));
    // 연결된 기사 미리보기는 SPA 기사 상세로 잇는다.
    assert_eq!(
        text(&container, r#"a[href="/articles/ruby-3-4-features"]"#),
        "Ruby 3.4의 놀라운 새 기능들"
    );
    // 블로그 본문 블록(`<article>`)은 블로그 root에만 있다.
    assert!(container.query_selector("article").unwrap().is_none());
}

#[wasm_bindgen_test]
async fn post_show_like_calls_the_post_reaction_api() {
    let _fetch = mock_fetch_status(&[
        ("/api/v1/posts/abc", 200, short_thread_json()),
        (
            "/api/v1/posts/1bnv-z9deeacjnxd-5sa-q/like",
            200,
            r#"{"liked":true,"likes_count":1}"#.into(),
        ),
    ]);
    let container = render_post_show("/posts/abc");
    wait_until(|| {
        container
            .query_selector("#post_1019006646")
            .unwrap()
            .is_some()
    })
    .await;

    click(&container, "#post_1019006646 button[aria-pressed]");
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(
        writes(),
        ["POST /api/v1/posts/1bnv-z9deeacjnxd-5sa-q/like "]
    );
}

#[wasm_bindgen_test]
async fn article_reaction_still_calls_the_article_api() {
    let _fetch = mock_fetch_status(&[(
        "/api/v1/articles/ruby-3-4-features/like",
        200,
        r#"{"liked":true,"likes_count":1}"#.into(),
    )]);
    let container = render(|| {
        view! {
            <Reactions
                target=ReactionTarget::Article("ruby-3-4-features".to_string())
                liked=false
                likes_count=0
                boosted=false
                boosts_count=0
            />
        }
    });

    click(&container, "button[aria-pressed]");
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(writes(), ["POST /api/v1/articles/ruby-3-4-features/like "]);
}

#[wasm_bindgen_test]
async fn post_show_renders_not_found_for_missing_posts() {
    let _fetch = mock_fetch(&[]);
    let container = render_post_show("/posts/missing");
    wait_until(|| container.query_selector("[role=alert]").unwrap().is_some()).await;

    assert_eq!(
        text(&container, "[role=alert]"),
        "찾을 수 없는 페이지입니다."
    );
}

/// 블로그 글은 넓은 폭(896px)의 `<article>` 안에 제목·발행일·본문·반응을 둔다.
#[wasm_bindgen_test]
async fn blog_show_renders_the_article_without_owner_controls() {
    let _fetch = mock_fetch(&[(
        "/api/v1/users/john/blog/lf-published",
        blog_thread_json(false),
    )]);
    let container = render_post_show("/@john/blog/lf-published");
    wait_until(|| container.query_selector("article h1").unwrap().is_some()).await;

    assert!(container.query_selector(".max-w-4xl").unwrap().is_some());
    assert_eq!(text(&container, "article h1"), "발행된 긴 글");
    let article = container.query_selector("article").unwrap().unwrap();
    assert!(article.text_content().unwrap().contains("11월 29일 12:00"));
    assert!(article.inner_html().contains("<p>본문</p>"));
    assert_eq!(
        article
            .query_selector_all("button[aria-pressed]")
            .unwrap()
            .length(),
        2
    );
    assert!(
        container
            .query_selector(r#"a[href$="/edit"]"#)
            .unwrap()
            .is_none()
    );
    assert!(!article.text_content().unwrap().contains("삭제"));
    // ko 로케일에서는 문서 lang과 같으므로 제목·본문에 중복 lang 속성을 붙이지 않는다.
    assert_eq!(
        container
            .query_selector("article h1")
            .unwrap()
            .unwrap()
            .get_attribute("lang"),
        None
    );
}

#[wasm_bindgen_test]
async fn blog_show_marks_korean_only_content_lang_on_ja_locale() {
    let _fetch = mock_fetch(&[(
        "/api/v1/users/john/blog/lf-published",
        blog_thread_json(false),
    )]);
    set_url("/@john/blog/lf-published");
    let container = render(|| {
        provide_context(Arc::new(news_spa::i18n::I18n::new(
            news_spa::i18n::Locale::Ja,
        )));
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <leptos_router::components::Routes fallback=|| ()>
                    <leptos_router::components::Route path=leptos_router::path!("/:handle/blog/:slug") view=BlogPostShow />
                </leptos_router::components::Routes>
            </leptos_router::components::Router>
        }
    });
    wait_until(|| container.query_selector("article h1").unwrap().is_some()).await;

    assert_eq!(
        container
            .query_selector("article")
            .unwrap()
            .unwrap()
            .get_attribute("lang"),
        None
    );
    assert_eq!(
        container
            .query_selector("article h1")
            .unwrap()
            .unwrap()
            .get_attribute("lang")
            .as_deref(),
        Some("ko")
    );
    assert_eq!(
        container
            .query_selector("article .post-content")
            .unwrap()
            .unwrap()
            .get_attribute("lang")
            .as_deref(),
        Some("ko")
    );
}

#[wasm_bindgen_test]
async fn blog_show_shows_edit_and_delete_to_the_owner() {
    let _fetch = mock_fetch(&[(
        "/api/v1/users/john/blog/lf-published",
        blog_thread_json(true),
    )]);
    let container = render_post_show("/@john/blog/lf-published");
    wait_until(|| container.query_selector("article h1").unwrap().is_some()).await;

    assert_eq!(
        text(
            &container,
            r#"article a[href="/blog_posts/lf-published/edit"]"#
        ),
        "수정"
    );
    assert_eq!(text(&container, "article button#blog-delete"), "삭제");
}

fn dialog_open(container: &web_sys::HtmlElement) -> bool {
    container
        .query_selector("[role=alertdialog]")
        .unwrap()
        .is_some()
}

/// 삭제는 확인 대화상자(RubyUI AlertDialog 마크업)를 거친다. 취소·Escape는 요청을 보내지 않는다.
/// 삭제 성공 시 블로그 탭으로 이동하며 SPA flash로 삭제 알림을 한 번 표시한다.
#[wasm_bindgen_test]
async fn blog_delete_confirms_then_moves_to_the_blog() {
    let _fetch = mock_fetch_status(&[
        (
            "/api/v1/users/john/blog/lf-published",
            200,
            blog_thread_json(true),
        ),
        (
            &format!("/api/v1/posts/{BLOG_ID}"),
            200,
            format!(r#"{{"id":{BLOG_ID}}}"#),
        ),
    ]);
    let container = render_post_show("/@john/blog/lf-published");
    wait_until(|| container.query_selector("#blog-delete").unwrap().is_some()).await;

    click(&container, "#blog-delete");
    leptos::task::tick().await;
    assert!(dialog_open(&container));
    let dialog = container
        .query_selector("[role=alertdialog]")
        .unwrap()
        .unwrap();
    let title_id = dialog.get_attribute("aria-labelledby").unwrap();
    assert_eq!(
        text(&container, &format!("#{title_id}")),
        "이 글을 삭제할까요?"
    );
    let description_id = dialog.get_attribute("aria-describedby").unwrap();
    assert!(
        container
            .query_selector(&format!("#{description_id}"))
            .unwrap()
            .is_some()
    );
    leptos::task::tick().await;
    let active = document().active_element().unwrap();
    assert!(
        dialog.contains(Some(&active)),
        "포커스가 대화상자 안으로 옮겨진다"
    );

    click(&container, "[role=alertdialog] button[data-dialog=cancel]");
    leptos::task::tick().await;
    assert!(!dialog_open(&container));

    click(&container, "#blog-delete");
    leptos::task::tick().await;
    let init = web_sys::KeyboardEventInit::new();
    init.set_key("Escape");
    init.set_bubbles(true);
    let escape =
        web_sys::KeyboardEvent::new_with_keyboard_event_init_dict("keydown", &init).unwrap();
    container
        .query_selector("[role=alertdialog]")
        .unwrap()
        .unwrap()
        .dispatch_event(&escape)
        .unwrap();
    leptos::task::tick().await;
    assert!(!dialog_open(&container));
    assert!(writes().is_empty(), "취소하면 요청이 없다");

    click(&container, "#blog-delete");
    leptos::task::tick().await;
    click(&container, "[role=alertdialog] button[data-dialog=confirm]");
    let location = web_sys::window().unwrap().location();
    wait_until(|| location.pathname().unwrap() == "/@john/blog").await;
    wait_until(|| container.query_selector("#blog-index").unwrap().is_some()).await;
    wait_until(|| {
        container
            .text_content()
            .unwrap()
            .contains("글을 삭제했습니다.")
    })
    .await;
    let notices = container.query_selector_all("[role=status]").unwrap();
    let delete_notice_count = (0..notices.length())
        .filter(|&i| {
            notices
                .item(i)
                .and_then(|node| node.text_content())
                .is_some_and(|text| text.contains("글을 삭제했습니다."))
        })
        .count();
    assert_eq!(delete_notice_count, 1);

    assert_eq!(writes(), [format!("DELETE /api/v1/posts/{BLOG_ID} ")]);
}

/// 블로그가 꺼진 배포에서는 삭제 뒤 꺼진 블로그 탭(NotFound) 대신 피드로 이동한다.
#[wasm_bindgen_test]
async fn blog_delete_with_blog_disabled_moves_to_the_feed() {
    let _features = set_features(true, false);
    let _fetch = mock_fetch_status(&[
        (
            "/api/v1/users/john/blog/lf-published",
            200,
            blog_thread_json(true),
        ),
        (
            &format!("/api/v1/posts/{BLOG_ID}"),
            200,
            format!(r#"{{"id":{BLOG_ID}}}"#),
        ),
    ]);
    let container = render_post_show("/@john/blog/lf-published");
    wait_until(|| container.query_selector("#blog-delete").unwrap().is_some()).await;

    click(&container, "#blog-delete");
    leptos::task::tick().await;
    click(&container, "[role=alertdialog] button[data-dialog=confirm]");
    let location = web_sys::window().unwrap().location();
    wait_until(|| location.pathname().unwrap() == "/feed").await;
    assert_eq!(writes(), [format!("DELETE /api/v1/posts/{BLOG_ID} ")]);
}

/// 삭제 API가 실패하면 성공 flash를 표시하지 않고 오류 알림만 보여 준다.
#[wasm_bindgen_test]
async fn blog_delete_failure_shows_error_without_success_flash() {
    let _fetch = mock_fetch_status(&[
        (
            "/api/v1/users/john/blog/lf-published",
            200,
            blog_thread_json(true),
        ),
        (
            &format!("/api/v1/posts/{BLOG_ID}"),
            500,
            r#"{"error":"internal_error"}"#.into(),
        ),
    ]);
    let container = render_post_show("/@john/blog/lf-published");
    wait_until(|| container.query_selector("#blog-delete").unwrap().is_some()).await;

    click(&container, "#blog-delete");
    leptos::task::tick().await;
    click(&container, "[role=alertdialog] button[data-dialog=confirm]");
    wait_until(|| {
        container
            .text_content()
            .unwrap()
            .contains("글을 삭제하지 못했습니다.")
    })
    .await;

    assert!(
        !container
            .text_content()
            .unwrap()
            .contains("글을 삭제했습니다.")
    );
    assert_eq!(
        web_sys::window().unwrap().location().pathname().unwrap(),
        "/@john/blog/lf-published"
    );
}

/// 클라이언트 이동으로 표기가 다른 slug에 들어오면 API가 준 표준 slug로 주소를 바꾼다(기록은 늘리지 않는다).
#[wasm_bindgen_test]
async fn blog_show_replaces_the_url_with_the_canonical_slug() {
    let _fetch = mock_fetch(&[
        (
            "/api/v1/users/john/blog/LF-Published",
            blog_thread_json(false),
        ),
        (
            "/api/v1/users/john/blog/lf-published",
            blog_thread_json(false),
        ),
    ]);
    let history = web_sys::window().unwrap().history().unwrap();
    let container = render_post_show("/@john/blog/LF-Published");
    let before = history.length().unwrap();
    let location = web_sys::window().unwrap().location();
    wait_until(|| location.pathname().unwrap() == "/@john/blog/lf-published").await;
    wait_until(|| container.query_selector("article h1").unwrap().is_some()).await;

    assert_eq!(history.length().unwrap(), before);
}

#[wasm_bindgen_test]
async fn blog_route_requires_an_at_handle() {
    let fetch = mock_fetch(&[]);
    let container = render_post_show("/john/blog/lf-published");
    wait_until(|| container.query_selector("[role=alert]").unwrap().is_some()).await;

    assert_eq!(
        text(&container, "[role=alert]"),
        "찾을 수 없는 페이지입니다."
    );
    assert!(logged(&fetch).is_empty());
}

/// meta API는 퍼센트 인코딩한 비ASCII slug만 알아본다. MetaSync는 브라우저가 인코딩한 경로를 그대로 보낸다.
#[wasm_bindgen_test]
async fn meta_sync_sends_the_encoded_blog_path() {
    let fetch = mock_fetch(&[]);
    set_url("/@john/blog/루비");
    render(|| {
        view! {
            <leptos_router::components::Router>
                <news_spa::meta::MetaSync />
            </leptos_router::components::Router>
        }
    });
    let meta_requests = || {
        logged(&fetch)
            .into_iter()
            .filter(|path| path.starts_with("/api/v1/meta"))
            .collect::<Vec<_>>()
    };
    wait_until(|| !meta_requests().is_empty()).await;

    assert_eq!(
        meta_requests(),
        ["/api/v1/meta?path=%2F%40john%2Fblog%2F%25EB%25A3%25A8%25EB%25B9%2584"]
    );
}

const ACCOUNT_JSON: &str = include_str!("../contract/account.json");
const REPLY_A: u64 = 1019006647;
const REPLY_B: u64 = 1019006648;

fn short_thread_with(can_reply: bool) -> String {
    let mut thread: serde_json::Value = serde_json::from_str(&short_thread_json()).unwrap();
    // 일반 짧은 글 스레드(기사에 연결되지 않아 depth 제한이 없다).
    thread["root"]["article"] = serde_json::Value::Null;
    thread["can_reply"] = can_reply.into();
    thread.to_string()
}

/// 로그인한 사용자로 짧은 글 스레드를 연다. `post_status`는 `POST /api/v1/posts`의 (상태, 본문)이다.
async fn open_reply_thread(post_status: (u16, &str)) -> (web_sys::HtmlElement, FetchMock) {
    let fetch = mock_fetch_status(&[
        ("/api/v1/posts/abc", 200, short_thread_with(true)),
        ("/api/v1/account", 200, ACCOUNT_JSON.into()),
        ("/api/v1/posts", post_status.0, post_status.1.into()),
    ]);
    let container = render_post_show("/posts/abc");
    wait_until(|| container.query_selector("#post_body").unwrap().is_some()).await;
    (container, fetch)
}

fn area_value(container: &web_sys::HtmlElement, selector: &str) -> String {
    container
        .query_selector(selector)
        .unwrap()
        .unwrap_or_else(|| panic!("{selector} not found"))
        .unchecked_into::<web_sys::HtmlTextAreaElement>()
        .value()
}

fn submit(container: &web_sys::HtmlElement, form: &str) {
    click(container, &format!("{form} button[type=submit]"));
}

/// Rails `Views::Posts::Show`: 로그인하고 root가 발행 글이면 root 아래 입력란, 비로그인이면 로그인 링크, 그 밖에는 아무것도 없다.
#[wasm_bindgen_test]
async fn post_reply_composer_follows_login_and_can_reply() {
    {
        let (container, _fetch) = open_reply_thread((201, "{}")).await;
        let form = container.query_selector("#post_form").unwrap().unwrap();
        // root 카드 다음, 답글 목록 앞.
        assert_eq!(
            form.previous_element_sibling().unwrap().id(),
            format!("post_{SHORT_ROOT_ID}")
        );
        assert_eq!(
            form.next_element_sibling().unwrap().id(),
            format!("replies_{SHORT_ROOT_ID}")
        );
        assert_eq!(text(&container, "label[for=post_body]"), "댓글 내용");
        let area = container.query_selector("#post_body").unwrap().unwrap();
        assert_eq!(
            area.get_attribute("placeholder").as_deref(),
            Some("무슨 생각을 하고 계신가요?")
        );
        assert_eq!(area.get_attribute("maxlength").as_deref(), Some("1000"));
        assert_eq!(text(&container, "#post_form [data-counter]"), "0/1000");
        assert_eq!(text(&container, "#post_form button[type=submit]"), "답글");
        assert!(
            container
                .query_selector("#post_form button[type=button]")
                .unwrap()
                .is_none()
        );
        assert_eq!(
            container
                .query_selector_all("button[data-reply]")
                .unwrap()
                .length(),
            3
        );
    }
    {
        let _fetch = mock_fetch_status(&[
            ("/api/v1/posts/abc", 200, short_thread_with(true)),
            ("/api/v1/account", 401, r#"{"error":"unauthorized"}"#.into()),
        ]);
        let container = render_post_show("/posts/abc");
        wait_until(|| {
            container
                .query_selector("#sign_in_to_reply")
                .unwrap()
                .is_some()
        })
        .await;
        let link = container
            .query_selector("#sign_in_to_reply")
            .unwrap()
            .unwrap();
        assert_eq!(link.text_content().as_deref(), Some("로그인하고 댓글 쓰기"));
        assert_eq!(
            link.get_attribute("href").as_deref(),
            Some("/login?return_to=%2Fposts%2Fabc")
        );
        assert!(container.query_selector("textarea").unwrap().is_none());
        assert!(
            container
                .query_selector("button[data-reply]")
                .unwrap()
                .is_none()
        );
    }
    {
        let _fetch = mock_fetch_status(&[
            ("/api/v1/posts/abc", 200, short_thread_with(false)),
            ("/api/v1/account", 200, ACCOUNT_JSON.into()),
        ]);
        let container = render_post_show("/posts/abc");
        wait_until(|| {
            container
                .query_selector(&format!("#post_{REPLY_B}"))
                .unwrap()
                .is_some()
        })
        .await;
        // 계정 응답이 와도 입력란·링크·답글 버튼이 없다.
        wait_until(|| logged(&_fetch).iter().any(|path| path == "/api/v1/account")).await;
        leptos::task::tick().await;
        assert!(container.query_selector("textarea").unwrap().is_none());
        assert!(
            container
                .query_selector("#sign_in_to_reply")
                .unwrap()
                .is_none()
        );
        assert!(
            container
                .query_selector("button[data-reply]")
                .unwrap()
                .is_none()
        );
    }
}

/// 답글 카드의 "답글"은 그 카드 바로 아래에 입력란 하나를 연다. 다른 카드로 옮기면 빈 입력란이 된다.
#[wasm_bindgen_test]
async fn post_reply_inline_form_moves_between_cards() {
    let (container, _fetch) = open_reply_thread((201, "{}")).await;
    click(&container, &format!("#post_{REPLY_A} button[data-reply]"));
    leptos::task::tick().await;
    let form = container
        .query_selector("#inline_reply_form")
        .unwrap()
        .unwrap();
    assert_eq!(
        form.previous_element_sibling().unwrap().id(),
        format!("post_{REPLY_A}")
    );
    assert!(
        form.text_content()
            .unwrap()
            .contains("답글 작성 중 : 제인 스미스")
    );
    let area = container
        .query_selector("#inline_reply_body")
        .unwrap()
        .unwrap();
    assert_eq!(document().active_element().as_ref(), Some(&area));
    input_text(&area, "앞 답글 초안");

    click(&container, &format!("#post_{REPLY_B} button[data-reply]"));
    leptos::task::tick().await;
    assert_eq!(
        container
            .query_selector_all("#inline_reply_form")
            .unwrap()
            .length(),
        1
    );
    let form = container
        .query_selector("#inline_reply_form")
        .unwrap()
        .unwrap();
    assert_eq!(
        form.previous_element_sibling().unwrap().id(),
        format!("post_{REPLY_B}")
    );
    assert!(form.text_content().unwrap().contains("원격 작성자"));
    assert_eq!(area_value(&container, "#inline_reply_body"), "");

    // 취소하면 닫히고 그 카드의 답글 버튼으로 포커스가 돌아간다.
    let cancel = container
        .query_selector("#inline_reply_form button[type=button]")
        .unwrap()
        .unwrap();
    assert_eq!(cancel.text_content().as_deref(), Some("취소"));
    cancel.unchecked_ref::<web_sys::HtmlElement>().click();
    leptos::task::tick().await;
    assert!(
        container
            .query_selector("#inline_reply_form")
            .unwrap()
            .is_none()
    );
    assert_eq!(
        document().active_element(),
        container
            .query_selector(&format!("#post_{REPLY_B} button[data-reply]"))
            .unwrap()
    );

    // root 카드의 "답글"은 root 입력란으로 포커스만 옮긴다.
    click(
        &container,
        &format!("#post_{SHORT_ROOT_ID} button[data-reply]"),
    );
    leptos::task::tick().await;
    assert!(
        container
            .query_selector("#inline_reply_form")
            .unwrap()
            .is_none()
    );
    assert_eq!(
        document().active_element(),
        container.query_selector("#post_body").unwrap()
    );
}

fn thread_gets(mock: &FetchMock) -> usize {
    logged(mock)
        .iter()
        .filter(|path| *path == "/api/v1/posts/abc")
        .count()
}

/// 제출은 parent_id(원글 입력은 root id)를 담아 보내고, 성공하면 입력을 비우고 스레드를 다시 읽는다.
#[wasm_bindgen_test]
async fn post_reply_submits_with_parent_and_refetches() {
    let created = include_str!("../contract/created_post.json");
    let (container, fetch) = open_reply_thread((201, created)).await;
    let area = container.query_selector("#post_body").unwrap().unwrap();
    input_text(&area, "원글에 답글");
    submit(&container, "#post_form");
    wait_until(|| thread_gets(&fetch) == 2 && !writes().is_empty()).await;
    assert_eq!(
        writes(),
        [format!(
            r#"POST /api/v1/posts {{"post":{{"body":"<p>원글에 답글</p>","parent_id":{SHORT_ROOT_ID}}}}}"#
        )]
    );
    wait_until(|| area_value(&container, "#post_body").is_empty()).await;

    click(&container, &format!("#post_{REPLY_A} button[data-reply]"));
    leptos::task::tick().await;
    let inline = container
        .query_selector("#inline_reply_body")
        .unwrap()
        .unwrap();
    input_text(&inline, "답글에 답글");
    submit(&container, "#inline_reply_form");
    wait_until(|| thread_gets(&fetch) == 3 && writes().len() == 2).await;
    assert_eq!(
        writes()[1],
        format!(
            r#"POST /api/v1/posts {{"post":{{"body":"<p>답글에 답글</p>","parent_id":{REPLY_A}}}}}"#
        )
    );
    wait_until(|| {
        container
            .query_selector("#inline_reply_form")
            .unwrap()
            .is_none()
    })
    .await;
}

fn alert_text(container: &web_sys::HtmlElement, form: &str) -> String {
    text(container, &format!("{form} [role=alert]"))
}

/// 실패하면 문구가 그 입력란 아래에 뜨고 입력한 본문이 남는다.
#[wasm_bindgen_test]
async fn post_reply_failures_keep_the_draft_under_the_form() {
    {
        let (container, _fetch) =
            open_reply_thread((429, r#"{"error":"rate_limited","message":"server text"}"#)).await;
        input_text(
            &container.query_selector("#post_body").unwrap().unwrap(),
            "많이 씀",
        );
        submit(&container, "#post_form");
        wait_until(|| !alert_text(&container, "#post_form").is_empty()).await;
        assert_eq!(
            alert_text(&container, "#post_form"),
            "너무 자주 작성했습니다. 잠시 후 다시 시도해 주세요."
        );
        assert_eq!(area_value(&container, "#post_body"), "많이 씀");
    }
    {
        let (container, _fetch) = open_reply_thread((
            422,
            r#"{"error":"validation_failed","messages":["본문을 입력하세요","너무 깁니다"]}"#,
        ))
        .await;
        click(&container, &format!("#post_{REPLY_A} button[data-reply]"));
        leptos::task::tick().await;
        input_text(
            &container
                .query_selector("#inline_reply_body")
                .unwrap()
                .unwrap(),
            "검증 실패",
        );
        submit(&container, "#inline_reply_form");
        wait_until(|| !alert_text(&container, "#inline_reply_form").is_empty()).await;
        assert_eq!(
            alert_text(&container, "#inline_reply_form"),
            "본문을 입력하세요너무 깁니다"
        );
        assert_eq!(alert_text(&container, "#post_form"), "");
        assert_eq!(area_value(&container, "#inline_reply_body"), "검증 실패");
    }
    {
        // 5xx는 저장 여부를 모르므로 불확실 문구를 띄우고 스레드를 다시 읽는다. 재조회 뒤에도 초안이 남는다.
        let (container, fetch) = open_reply_thread((503, "{}")).await;
        input_text(
            &container.query_selector("#post_body").unwrap().unwrap(),
            "불확실",
        );
        submit(&container, "#post_form");
        wait_until(|| thread_gets(&fetch) == 2).await;
        wait_until(|| !alert_text(&container, "#post_form").is_empty()).await;
        leptos::task::tick().await;
        assert!(alert_text(&container, "#post_form").contains("등록 여부를 확인하지 못했습니다"));
        assert_eq!(area_value(&container, "#post_body"), "불확실");
    }
}

/// 제출 중에는 버튼이 비활성이고 입력란은 읽기 전용이다.
#[wasm_bindgen_test]
async fn post_reply_disables_submit_while_pending() {
    let (container, fetch) = open_reply_thread((0, "")).await;
    input_text(
        &container.query_selector("#post_body").unwrap().unwrap(),
        "보내는 중",
    );
    // 이 mock의 동기 로그로 센다. `writes()`는 본문을 비동기로 읽어 남겨, 앞 테스트의 늦은 기록이 섞일 수 있다.
    let posts = || {
        logged(&fetch)
            .iter()
            .filter(|p| *p == "/api/v1/posts")
            .count()
    };
    assert_eq!(posts(), 0);
    submit(&container, "#post_form");
    // 폼이 다시 그려져도 분리된 노드를 보지 않도록 매번 조회한다.
    let disabled = || {
        container
            .query_selector("#post_form button[type=submit]")
            .unwrap()
            .and_then(|b| b.get_attribute("aria-disabled"))
    };
    let read_only = || {
        container
            .query_selector("#post_body")
            .unwrap()
            .is_some_and(|a| {
                a.unchecked_into::<web_sys::HtmlTextAreaElement>()
                    .read_only()
            })
    };
    let ready =
        wait_for(|| posts() == 1 && disabled().as_deref() == Some("true") && read_only()).await;
    assert!(
        ready,
        "posts={} aria-disabled={:?} readonly={}",
        posts(),
        disabled(),
        read_only()
    );
}

/// `.post-content` 규칙이 실제 `web/style/app.css`에 있어 `<mark>`의 기본 노란 배경을 투명하게 초기화한다.
#[wasm_bindgen_test]
async fn post_content_mark_resets_default_yellow_background() {
    struct RemoveOnDrop(web_sys::Element);
    impl Drop for RemoveOnDrop {
        fn drop(&mut self) {
            self.0.remove();
        }
    }

    let css = include_str!("../style/app.css");
    let start = css
        .find(".post-content")
        .expect(".post-content rule missing");
    let end = css[start..]
        .find("@layer base")
        .map_or(css.len(), |offset| start + offset);
    let style = document().create_element("style").unwrap();
    style.set_text_content(Some(&css[start..end]));
    document().head().unwrap().append_child(&style).unwrap();
    let _cleanup = RemoveOnDrop(style);

    let mut thread: serde_json::Value =
        serde_json::from_str(include_str!("../contract/blog_thread.json")).unwrap();
    thread["root"]["body_html"] =
        r#"<p><mark style="color: rgb(180, 120, 255)">강조</mark></p>"#.into();
    let _fetch = mock_fetch(&[("/api/v1/users/john/blog/lf-published", thread.to_string())]);
    let container = render_post_show("/@john/blog/lf-published");
    wait_until(|| {
        container
            .query_selector(".post-content mark")
            .unwrap()
            .is_some()
    })
    .await;

    let mark = container
        .query_selector(".post-content mark")
        .unwrap()
        .unwrap();
    let computed = web_sys::window()
        .unwrap()
        .get_computed_style(&mark)
        .unwrap()
        .unwrap();
    assert_eq!(
        computed.get_property_value("background-color").unwrap(),
        "rgba(0, 0, 0, 0)"
    );
}

/// inline 답글 대상이 그 사이 삭제돼 404가 오면 작성 중이던 본문을 원글 입력란으로 옮겨 보존한다.
/// 원글 입력란에 이미 초안이 있으면 덮어쓰지 않고 뒤에 이어 붙여 두 초안 모두 지킨다.
#[wasm_bindgen_test]
async fn post_reply_preserves_inline_draft_in_root_composer_when_parent_is_deleted() {
    let (container, fetch) = open_reply_thread((404, r#"{"error":"not_found"}"#)).await;
    input_text(
        &container.query_selector("#post_body").unwrap().unwrap(),
        "원글에 쓰던 초안",
    );
    click(&container, &format!("#post_{REPLY_A} button[data-reply]"));
    leptos::task::tick().await;
    input_text(
        &container
            .query_selector("#inline_reply_body")
            .unwrap()
            .unwrap(),
        "삭제된 부모에 쓰던 답글",
    );
    submit(&container, "#inline_reply_form");
    wait_until(|| thread_gets(&fetch) == 2).await;
    wait_until(|| {
        container
            .query_selector("#inline_reply_form")
            .unwrap()
            .is_none()
    })
    .await;

    assert_eq!(
        area_value(&container, "#post_body"),
        "원글에 쓰던 초안\n\n삭제된 부모에 쓰던 답글"
    );
}

/// 답글 POST 404 뒤 스레드 재조회도 404면 삭제된 스레드를 유지하지 않고 NotFound 화면으로 바꾼다.
#[wasm_bindgen_test]
async fn post_reply_switches_to_not_found_when_refetch_returns_404() {
    let (container, _initial_fetch) = open_reply_thread((404, "{}")).await;
    input_text(
        &container.query_selector("#post_body").unwrap().unwrap(),
        "삭제된 스레드에 답글",
    );
    let _refetch_404 = mock_fetch_status(&[
        ("/api/v1/posts/abc", 404, r#"{"error":"not_found"}"#.into()),
        ("/api/v1/account", 200, ACCOUNT_JSON.into()),
        ("/api/v1/posts", 404, r#"{"error":"not_found"}"#.into()),
    ]);
    submit(&container, "#post_form");
    wait_until(|| !writes().is_empty()).await;
    wait_until(|| container.query_selector("#post_form").unwrap().is_none()).await;

    assert_eq!(
        text(&container, "[role=alert]"),
        "찾을 수 없는 페이지입니다."
    );
}

/// 기사에 연결된 스레드에서는 CommentThread::MAX_DEPTH(1)인 답글 카드에 답글 버튼을 숨긴다.
#[wasm_bindgen_test]
async fn post_reply_hides_reply_button_on_depth_one_article_comment_cards() {
    let _fetch = mock_fetch_status(&[
        ("/api/v1/posts/abc", 200, short_thread_json()),
        ("/api/v1/account", 200, ACCOUNT_JSON.into()),
    ]);
    let container = render_post_show("/posts/abc");
    wait_until(|| container.query_selector("#post_body").unwrap().is_some()).await;

    assert!(
        container
            .query_selector(&format!("#post_{SHORT_ROOT_ID} button[data-reply]"))
            .unwrap()
            .is_some()
    );
    assert!(
        container
            .query_selector(&format!("#post_{REPLY_A} button[data-reply]"))
            .unwrap()
            .is_none()
    );
}

/// 답글 POST 503 뒤 스레드 재조회까지 실패해도 기존 스레드와 초안·잠금을 유지하고 재조회 오류 배너를 띄운다.
#[wasm_bindgen_test]
async fn post_reply_keeps_thread_and_draft_when_refetch_also_fails() {
    let (container, _initial_fetch) = open_reply_thread((503, "{}")).await;
    input_text(
        &container.query_selector("#post_body").unwrap().unwrap(),
        "재조회 실패해도 보존",
    );
    let refetch_fail = mock_fetch_status(&[
        ("/api/v1/posts/abc", 503, "{}".into()),
        ("/api/v1/account", 200, ACCOUNT_JSON.into()),
        ("/api/v1/posts", 503, "{}".into()),
    ]);
    submit(&container, "#post_form");
    wait_until(|| thread_gets(&refetch_fail) == 1).await;
    wait_until(|| {
        container
            .query_selector("[data-reload-error]")
            .unwrap()
            .is_some()
    })
    .await;

    assert_eq!(area_value(&container, "#post_body"), "재조회 실패해도 보존");
    assert!(alert_text(&container, "#post_form").contains("등록 여부를 확인하지 못했습니다"));
    assert_eq!(
        container
            .query_selector("#post_form button[type=submit]")
            .unwrap()
            .unwrap()
            .get_attribute("aria-disabled")
            .as_deref(),
        Some("true")
    );
}

// --- 프로필(`/@:username`, `/@:username/:tab`) ---

/// 셸과 같은 경로표(`AppRoutes`)를 `path`에서 그린다. 기사 등록 화면이 쓰는 Flash 문맥도 셸처럼 둔다.
fn render_app(path: &str) -> web_sys::HtmlElement {
    reset_leave_saves_for_tests();
    set_url(path);
    render(|| {
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <AppRoutes />
            </leptos_router::components::Router>
        }
    })
}

fn profile_json(own: bool) -> String {
    let mut value: serde_json::Value =
        serde_json::from_str(include_str!("../contract/profile.json")).unwrap();
    value["user"]["own"] = own.into();
    value["user"]["followers_count"] = 3.into();
    value["user"]["following_count"] = 5.into();
    value.to_string()
}

fn posts_page_json(page: u32, pages: u32) -> String {
    let mut value: serde_json::Value =
        serde_json::from_str(include_str!("../contract/profile_posts.json")).unwrap();
    value["page"] = page.into();
    value["pages"] = pages.into();
    value.to_string()
}

const EMPTY_ACTIVITY: &str = r#"{"items":[],"page":1,"pages":1,"count":0}"#;
const FIRST_POST: &str = "#post_1019006656";

fn exists(container: &web_sys::HtmlElement, selector: &str) -> bool {
    container.query_selector(selector).unwrap().is_some()
}

/// 탭 링크(Rails `ActivityTabs`의 `data-state`)의 (글자, href, rel) 목록.
fn profile_tabs(container: &web_sys::HtmlElement) -> Vec<(String, String, Option<String>)> {
    let links = container.query_selector_all("a[data-state]").unwrap();
    (0..links.length())
        .map(|i| {
            let a: web_sys::Element = links.item(i).unwrap().unchecked_into();
            (
                a.text_content().unwrap_or_default(),
                a.get_attribute("href").unwrap_or_default(),
                a.get_attribute("rel"),
            )
        })
        .collect()
}

fn precedes(container: &web_sys::HtmlElement, first: &str, second: &str) -> bool {
    let a = container.query_selector(first).unwrap().unwrap();
    let b = container.query_selector(second).unwrap().unwrap();
    a.compare_document_position(&b) & web_sys::Node::DOCUMENT_POSITION_FOLLOWING != 0
}

async fn rendered_profile(own: bool) -> web_sys::HtmlElement {
    let _fetch = mock_fetch(&[
        ("/api/v1/users/john", profile_json(own)),
        ("/api/v1/users/john/posts?page=1", posts_page_json(1, 2)),
    ]);
    let container = render_app("/@john");
    wait_until(|| exists(&container, "h1") && exists(&container, FIRST_POST)).await;
    container
}

/// Rails `Views::Profiles::Show`: 카드(이름·@username·팔로워/팔로잉) → fediverse 배지 → 탭 → 글 목록 → 페이지 이동.
#[wasm_bindgen_test]
async fn profile_renders_card_then_tabs_then_list() {
    let container = rendered_profile(false).await;

    assert_eq!(text(&container, "h1"), "존 도");
    assert!(container.text_content().unwrap().contains("@john"));
    for (href, label) in [
        ("/@john/followers", "3 팔로워"),
        ("/@john/following", "5 팔로잉"),
    ] {
        let link = container
            .query_selector(&format!("a[href=\"{href}\"]"))
            .unwrap()
            .unwrap_or_else(|| panic!("{href}"));
        assert_eq!(link.text_content().as_deref(), Some(label));
        assert_eq!(link.get_attribute("rel").as_deref(), Some("external"));
    }
    assert!(text(&container, "[data-fediverse]").contains("@john@localhost"));
    let tabs: Vec<(String, String)> = profile_tabs(&container)
        .into_iter()
        .map(|(label, href, _)| (label, href))
        .collect();
    assert_eq!(
        tabs,
        [
            ("글", "/@john/posts"),
            ("댓글", "/@john/comments"),
            ("블로그", "/@john/blog"),
            ("부스트", "/@john/boosts"),
        ]
        .map(|(label, href)| (label.to_string(), href.to_string()))
    );
    assert_eq!(text(&container, "a[data-state][aria-current=page]"), "글");
    assert_eq!(
        container
            .query_selector_all("nav[aria-label=\"활동 탭\"] a[data-state]")
            .unwrap()
            .length(),
        4
    );
    let next = "nav a[href=\"/@john/posts?page=2\"]";
    assert!(exists(&container, next));
    assert!(precedes(&container, "h1", "[data-fediverse]"));
    assert!(precedes(&container, "[data-fediverse]", "a[data-state]"));
    assert!(precedes(&container, "a[data-state]", FIRST_POST));
    assert!(precedes(&container, FIRST_POST, next));
}

#[track_caller]
fn assert_classes(element: &web_sys::Element, classes: &[&str]) {
    for class in classes {
        assert!(
            has_class(element, class),
            "{class}: {:?}",
            element.get_attribute("class")
        );
    }
}

/// Stitch 시안(#1329): 1024px 이상은 왼쪽 탭·목록, 오른쪽 20rem 프로필 카드(상단 고정, 세로 가운데 정렬).
/// DOM은 카드가 먼저라 읽기 순서는 프로필 → 목록 그대로다. 1024px 미만은 기존 한 단.
#[wasm_bindgen_test]
async fn profile_uses_two_columns_on_large_screens() {
    let container = rendered_profile(false).await;

    let card = container
        .query_selector("h1")
        .unwrap()
        .unwrap()
        .closest(".rounded-2xl")
        .unwrap()
        .unwrap();
    let layout = card.parent_element().unwrap();
    assert_classes(
        &layout,
        &[
            "max-w-2xl",
            "mx-auto",
            "py-12",
            "lg:grid",
            "lg:max-w-none",
            "lg:grid-cols-[minmax(0,1fr)_20rem]",
            "lg:items-start",
            "lg:gap-8",
            "lg:px-0",
            "lg:py-2",
        ],
    );
    assert!(
        layout
            .first_element_child()
            .unwrap()
            .is_same_node(Some(&card))
    );
    assert_classes(
        &card,
        &[
            "lg:col-start-2",
            "lg:row-start-1",
            // 창이 카드(본인 약 415px)+상단 88px보다 낮으면 고정하지 않아 카드 아래가 잘린 채 붙어 있지 않는다.
            "lg:[@media(min-height:36rem)]:sticky",
            "lg:top-22",
            "lg:shadow-sm",
            "lg:border-border-strong",
        ],
    );
    let header = card.query_selector(".-mt-12").unwrap().unwrap();
    assert_classes(&header, &["sm:flex-row", "lg:flex-col", "lg:items-center"]);
    let names = container
        .query_selector("h1")
        .unwrap()
        .unwrap()
        .parent_element()
        .unwrap();
    assert_classes(&names, &["sm:text-left", "lg:text-center", "max-w-full"]);
    // 20rem 칸에서 공백 없는 긴 이름·핸들(이름 50자, username 30자)이 잘리지 않고 줄바꿈된다.
    let h1 = container.query_selector("h1").unwrap().unwrap();
    assert_classes(&h1, &["wrap-anywhere"]);
    assert_classes(
        &names.query_selector("p.font-mono").unwrap().unwrap(),
        &["wrap-anywhere"],
    );
    assert_classes(
        &container
            .query_selector("[data-fediverse] span.font-mono")
            .unwrap()
            .unwrap(),
        &["wrap-anywhere"],
    );
    // text-center는 flex 행을 옮기지 않으므로 카운트 행도 가운데로.
    let counts = container
        .query_selector("[data-profile-counts]")
        .unwrap()
        .unwrap();
    assert_classes(&counts, &["lg:justify-center", "flex-wrap"]);
    let fediverse = container
        .query_selector("[data-fediverse]")
        .unwrap()
        .unwrap();
    assert_classes(&fediverse, &["lg:flex-col", "lg:items-center"]);

    let main = layout.last_element_child().unwrap();
    assert_classes(
        &main,
        &[
            "mt-6",
            "lg:mt-0",
            "lg:col-start-1",
            "lg:row-start-1",
            "min-w-0",
        ],
    );
    let tabs = container
        .query_selector("nav[aria-label=\"활동 탭\"]")
        .unwrap()
        .unwrap();
    assert_classes(&tabs, &["justify-center", "lg:justify-start"]);
    let tab_list = tabs.first_element_child().unwrap();
    assert_classes(&tab_list, &["justify-center", "lg:justify-start"]);
}

#[wasm_bindgen_test]
async fn profile_own_links_only_for_owner() {
    let other = rendered_profile(false).await;
    assert!(!exists(&other, "a[href=\"/account/edit\"]"));
    assert!(!exists(&other, "a[href=\"/actors/lookup\"]"));
    assert_eq!(profile_tabs(&other).len(), 4);

    let own = rendered_profile(true).await;
    for href in ["/account/edit", "/actors/lookup"] {
        let link = own
            .query_selector(&format!("a[href=\"{href}\"]"))
            .unwrap()
            .unwrap_or_else(|| panic!("{href}"));
        assert_eq!(link.get_attribute("rel").as_deref(), Some("external"));
    }
    assert_eq!(text(&own, "a[href=\"/account/edit\"]"), "설정");
    assert_eq!(text(&own, "a[href=\"/actors/lookup\"]"), "팔로우 검색");
    let tabs = profile_tabs(&own);
    let labels: Vec<&str> = tabs.iter().map(|(label, ..)| label.as_str()).collect();
    assert_eq!(
        labels,
        [
            "글",
            "댓글",
            "블로그",
            "부스트",
            "팔로워",
            "팔로잉",
            "좋아요"
        ]
    );
    assert!(tabs.iter().all(|tab| tab.2.is_none()));
}

/// 탭 이동에서 카드 요청은 1회뿐이다. 링크 클릭 대신 같은 Router의 navigate로 탭 href에 간다
/// (앞선 테스트가 남긴 Router들이 링크 클릭을 먼저 가로채기 때문이다. href는 따로 단언한다).
#[wasm_bindgen_test]
async fn profile_tab_switch_via_router_navigate_keeps_card() {
    let fetch = mock_fetch(&[
        ("/api/v1/users/john", profile_json(false)),
        ("/api/v1/users/john/posts?page=1", posts_page_json(1, 2)),
        (
            "/api/v1/users/john/comments?page=1",
            EMPTY_ACTIVITY.to_string(),
        ),
    ]);
    set_url("/@john");
    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <button id="go-comments" on:click=|_| leptos_router::hooks::use_navigate()("/@john/comments", Default::default())>"comments"</button>
                <AppRoutes />
            </leptos_router::components::Router>
        }
    });
    wait_until(|| exists(&container, FIRST_POST)).await;
    let heading = container.query_selector("h1").unwrap().unwrap();
    assert!(exists(
        &container,
        "a[data-state][href=\"/@john/comments\"]"
    ));

    click(&container, "#go-comments");
    wait_until(|| {
        container
            .text_content()
            .unwrap()
            .contains("아직 작성한 댓글이 없습니다.")
    })
    .await;

    let requests = logged(&fetch);
    assert_eq!(
        requests
            .iter()
            .filter(|r| *r == "/api/v1/users/john")
            .count(),
        1,
        "{requests:?}"
    );
    assert!(requests.contains(&"/api/v1/users/john/comments?page=1".to_string()));
    assert!(container.contains(Some(&heading)));
    assert_eq!(text(&container, "a[data-state][aria-current=page]"), "댓글");
    assert!(!exists(&container, FIRST_POST));
}

#[wasm_bindgen_test]
async fn profile_boosts_mixes_articles_and_posts() {
    let mut boosts: serde_json::Value =
        serde_json::from_str(include_str!("../contract/profile_boosts.json")).unwrap();
    boosts["items"][0]["post"]["boosted"] = true.into();
    boosts["items"][1]["article"]["boosted"] = false.into();
    let _fetch = mock_fetch(&[
        ("/api/v1/users/john", profile_json(false)),
        ("/api/v1/users/john/boosts?page=1", boosts.to_string()),
    ]);
    let container = render_app("/@john/boosts");
    wait_until(|| exists(&container, "article")).await;

    let cards = container
        .query_selector_all("[id^=post_], article")
        .unwrap();
    let kinds: Vec<String> = (0..cards.length())
        .map(|i| {
            let card: web_sys::Element = cards.item(i).unwrap().unchecked_into();
            card.tag_name().to_lowercase()
        })
        .collect();
    assert_eq!(kinds, ["div", "article"]);
    let buttons = container
        .query_selector_all("button[aria-pressed]")
        .unwrap();
    let boosted: Vec<String> = (0..buttons.length())
        .map(|i| {
            buttons
                .item(i)
                .unwrap()
                .unchecked_into::<web_sys::Element>()
        })
        .filter(|button| {
            button
                .text_content()
                .unwrap_or_default()
                .starts_with("부스트")
        })
        .map(|button| button.get_attribute("aria-pressed").unwrap())
        .collect();
    assert_eq!(boosted, ["true", "false"]);
    assert_eq!(
        text(&container, "a[data-state][aria-current=page]"),
        "부스트"
    );
}

#[wasm_bindgen_test]
async fn profile_empty_tab_shows_locale_copy() {
    for (tab, copy) in [
        ("posts", "아직 작성한 글이 없습니다."),
        ("comments", "아직 작성한 댓글이 없습니다."),
        ("blog", "아직 발행한 블로그 글이 없습니다."),
        ("boosts", "아직 부스트한 글이 없습니다."),
    ] {
        let list = format!("/api/v1/users/john/{tab}?page=1");
        let _fetch = mock_fetch(&[
            ("/api/v1/users/john", profile_json(false)),
            (list.as_str(), EMPTY_ACTIVITY.to_string()),
        ]);
        let container = render_app(&format!("/@john/{tab}"));
        wait_until(|| container.text_content().unwrap().contains(copy)).await;
        assert!(
            !exists(&container, "nav[aria-label=\"페이지 이동\"]"),
            "{tab}"
        );
    }
}

#[wasm_bindgen_test]
async fn profile_unknown_user_shows_not_found() {
    let _fetch = mock_fetch(&[]);
    let container = render_app("/@ghost");
    wait_until(|| {
        exists(&container, "[role=alert]")
            && text(&container, "[role=alert]") == "찾을 수 없는 페이지입니다."
    })
    .await;

    assert_eq!(
        container
            .query_selector_all("[role=alert]")
            .unwrap()
            .length(),
        1
    );
    assert!(!exists(&container, "a[data-state]"));
    // 카드가 없으면 2단으로 나누지 않아 안내 문구가 오른쪽 칸에 몰리지 않는다.
    assert!(!exists(&container, ".lg\\:grid"));
}

/// 404가 아닌 카드 실패도 안내·다시 시도만 남으므로 2단으로 나누지 않는다.
#[wasm_bindgen_test]
async fn profile_card_error_keeps_one_column() {
    let _fetch = mock_fetch_status(&[
        ("/api/v1/users/john", 500, "{}".to_string()),
        (
            "/api/v1/users/john/posts?page=1",
            200,
            posts_page_json(1, 2),
        ),
    ]);
    let container = render_app("/@john");
    wait_until(|| exists(&container, "p[role=alert]")).await;
    assert!(!exists(&container, ".lg\\:grid"));
    assert!(!exists(&container, "a[data-state]"));
}

#[wasm_bindgen_test]
async fn profile_non_at_handle_is_not_found_without_request() {
    for path in ["/ruby", "/ruby/posts", "/@john/unknown"] {
        let fetch = mock_fetch(&[]);
        let container = render_app(path);
        wait_until(|| exists(&container, "[role=alert]")).await;
        assert_eq!(
            text(&container, "[role=alert]"),
            "찾을 수 없는 페이지입니다."
        );
        assert!(logged(&fetch).is_empty(), "{path}");
    }
}

/// 프로필 경로를 맨 끝에 두어 기존 화면이 `/:handle`·`/:handle/:tab`에 먹히지 않는다.
#[wasm_bindgen_test]
async fn app_routes_keep_existing_pages_ahead_of_profiles() {
    for (path, request) in [
        ("/articles", "/api/v1/articles"),
        ("/others", "/api/v1/articles/others"),
        ("/tag/x", "/api/v1/articles/tag/x"),
        ("/posts/x", "/api/v1/posts/x"),
    ] {
        let fetch = mock_fetch(&[]);
        let _container = render_app(path);
        let requested = || {
            logged(&fetch)
                .iter()
                .any(|r| r.split('?').next() == Some(request))
        };
        assert!(wait_for(requested).await, "{path}: {:?}", logged(&fetch));
        assert!(
            logged(&fetch)
                .iter()
                .all(|r| !r.starts_with("/api/v1/users/")),
            "{path}"
        );
    }
    let fetch = mock_fetch(&[]);
    let container = render_app("/articles/new");
    wait_until(|| exists(&container, "form")).await;
    assert!(
        logged(&fetch)
            .iter()
            .all(|r| !r.starts_with("/api/v1/users/"))
    );
}

#[wasm_bindgen_test]
async fn fediverse_creator_meta_follows_route() {
    let creator = || {
        document()
            .query_selector("head meta[name='fediverse:creator']")
            .unwrap()
            .and_then(|tag| tag.get_attribute("content"))
    };
    // 서버가 채운 head가 없어야 MetaSync가 첫 경로의 /meta를 부른다.
    let clear_head = || {
        let tags = document()
            .query_selector_all("head link[rel=canonical], head meta[name='fediverse:creator']")
            .unwrap();
        for i in 0..tags.length() {
            tags.item(i)
                .unwrap()
                .unchecked_into::<web_sys::Element>()
                .remove();
        }
    };
    clear_head();
    let _fetch = mock_fetch(&[
        (
            "/api/v1/meta?path=%2F%40john",
            include_str!("../contract/meta_profile.json").to_string(),
        ),
        (
            "/api/v1/meta?path=%2Farticles",
            include_str!("../contract/meta_home.json").to_string(),
        ),
    ]);
    set_url("/@john");
    let container = render(|| {
        view! {
            <leptos_router::components::Router>
                <button id="go-articles" on:click=|_| leptos_router::hooks::use_navigate()("/articles", Default::default())>"articles"</button>
                <news_spa::meta::MetaSync />
            </leptos_router::components::Router>
        }
    });
    wait_until(|| creator().is_some()).await;
    assert_eq!(creator().as_deref(), Some("@john@localhost"));

    click(&container, "#go-articles");
    wait_until(|| {
        creator().is_none()
            && document()
                .query_selector("head link[rel=canonical]")
                .unwrap()
                .is_some()
    })
    .await;
    clear_head();
}

/// 목록은 카드 응답을 기다리지 않고 함께 요청한다.
#[wasm_bindgen_test]
async fn profile_list_loads_in_parallel_with_card() {
    let fetch = mock_fetch_status(&[
        ("/api/v1/users/john", 0, String::new()),
        (
            "/api/v1/users/john/posts?page=1",
            200,
            posts_page_json(1, 2),
        ),
    ]);
    let container = render_app("/@john");
    wait_until(|| exists(&container, FIRST_POST)).await;
    assert!(logged(&fetch).contains(&"/api/v1/users/john".to_string()));
    // 카드가 아직 오지 않아 탭(본인 여부가 필요)은 없다.
    assert!(!exists(&container, "a[data-state]"));
}

/// `/:handle/:tab?`가 1~2단 주소를 모두 받으므로, SPA 화면이 아닌 프로필 하위 주소는
/// NotFound가 아니라 서버 화면으로 넘긴다.
#[wasm_bindgen_test]
async fn profile_route_hands_server_paths_to_the_server() {
    let _fetch = mock_fetch(&[
        ("/api/v1/users/john", profile_json(true)),
        ("/api/v1/users/john/posts?page=1", posts_page_json(1, 1)),
    ]);
    set_url("/@john");
    let replaced = RwSignal::new(None::<String>);
    let container = render(move || {
        provide_context(ServerNavigate(replaced));
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <button id="go-likes" on:click=|_| leptos_router::hooks::use_navigate()("/@john/unknown", Default::default())>"unknown"</button>
                <AppRoutes />
            </leptos_router::components::Router>
        }
    });
    wait_until(|| exists(&container, FIRST_POST)).await;

    click(&container, "#go-likes");
    wait_until(|| replaced.get_untracked().is_some()).await;
    let origin = web_sys::window().unwrap().location().origin().unwrap();
    assert_eq!(
        replaced.get_untracked(),
        Some(format!("{origin}/@john/unknown"))
    );
    assert_eq!(text(&container, "[role=status]"), "로딩 중...");
    assert!(!exists(&container, "[role=alert]"));
}

/// 한 페이지의 항목이 모두 걸러져 `items`가 비어도 다른 페이지가 있으면 페이지 이동을 남긴다.
#[wasm_bindgen_test]
async fn profile_empty_page_keeps_pagination_when_other_pages_exist() {
    let _fetch = mock_fetch(&[
        ("/api/v1/users/john", profile_json(false)),
        (
            "/api/v1/users/john/boosts?page=1",
            r#"{"items":[],"page":1,"pages":2,"count":20}"#.into(),
        ),
    ]);
    let container = render_app("/@john/boosts");
    wait_until(|| exists(&container, r#"a[href="/@john/boosts?page=2"]"#)).await;

    assert!(
        container
            .text_content()
            .unwrap()
            .contains("부스트한 글이 없습니다")
    );
}

/// 1페이지만 있는 목록의 범위 밖 페이지(?page=2)로 진입해도 1페이지로 돌아가는 링크를 보여 준다.
#[wasm_bindgen_test]
async fn profile_out_of_range_page_keeps_link_back_to_first_page() {
    let _fetch = mock_fetch(&[
        ("/api/v1/users/john", profile_json(false)),
        (
            "/api/v1/users/john/posts?page=2",
            r#"{"items":[],"page":2,"pages":1,"count":3}"#.into(),
        ),
    ]);
    let container = render_app("/@john/posts?page=2");
    wait_until(|| exists(&container, r#"a[href="/@john/posts?page=1"]"#)).await;

    assert!(
        container
            .text_content()
            .unwrap()
            .contains("작성한 글이 없습니다")
    );
}

/// 프로필 목록에서 부모가 있는 답글 카드는 `~님에게 답글` 배지를 표시한다.
#[wasm_bindgen_test]
async fn profile_reply_card_shows_parent_author_badge() {
    let mut page: serde_json::Value =
        serde_json::from_str(include_str!("../contract/profile_posts.json")).unwrap();
    page["items"][0]["post"]["parent_author_name"] = "제인 스미스".into();
    let _fetch = mock_fetch(&[
        ("/api/v1/users/john", profile_json(false)),
        ("/api/v1/users/john/comments?page=1", page.to_string()),
    ]);
    let container = render_app("/@john/comments");
    wait_until(|| exists(&container, FIRST_POST)).await;

    assert!(
        container
            .text_content()
            .unwrap()
            .contains("제인 스미스님에게 답글")
    );
}

// --- 프로필 본인 전용 탭(좋아요·팔로워·팔로잉) ---

const PENDING_ID: &str = "7f0c7db8-46eb-4723-8fd6-200f7b721777";
const ACCEPTED_ID: &str = "b45a44f4-9aa4-4bb5-b7ba-ff97ccd208ea";
const PENDING_ROW: &str = "#following_row_7f0c7db8-46eb-4723-8fd6-200f7b721777";
const ACCEPTED_ROW: &str = "#following_row_b45a44f4-9aa4-4bb5-b7ba-ff97ccd208ea";

fn followers_json() -> String {
    include_str!("../contract/profile_followers.json").to_string()
}

fn accepted_json() -> String {
    let page: serde_json::Value = serde_json::from_str(&followers_json()).unwrap();
    let mut item = page["items"][0].clone();
    item["status"] = "accepted".into();
    serde_json::json!({ "following": item }).to_string()
}

/// 프로필 카드(본인)와 본인 전용 탭 목록을 `routes` 위에 더해 `path`에서 그린다.
async fn render_own_tab(
    path: &str,
    list: (&str, u16, String),
    writes: &[(&str, u16, String)],
) -> (web_sys::HtmlElement, FetchMock) {
    let mut routes = vec![("/api/v1/users/john", 200, profile_json(true)), list];
    routes.extend(writes.iter().cloned());
    let fetch = mock_fetch_status(&routes);
    let container = render_app(path);
    (container, fetch)
}

fn button_in(
    container: &web_sys::HtmlElement,
    row: &str,
    label: &str,
) -> Option<web_sys::HtmlElement> {
    let buttons = container
        .query_selector_all(&format!("{row} button"))
        .unwrap();
    (0..buttons.length())
        .map(|i| {
            buttons
                .item(i)
                .unwrap()
                .unchecked_into::<web_sys::HtmlElement>()
        })
        .find(|button| button.text_content().as_deref() == Some(label))
}

fn row_buttons(container: &web_sys::HtmlElement, row: &str) -> Vec<String> {
    let buttons = container
        .query_selector_all(&format!("{row} button"))
        .unwrap();
    (0..buttons.length())
        .map(|i| buttons.item(i).unwrap().text_content().unwrap_or_default())
        .collect()
}

#[wasm_bindgen_test]
async fn own_tabs_are_client_links_for_owner() {
    let container = rendered_profile(true).await;
    let tabs = profile_tabs(&container);
    let own: Vec<_> = tabs[4..]
        .iter()
        .map(|(label, href, rel)| (label.as_str(), href.as_str(), rel.clone()))
        .collect();
    assert_eq!(
        own,
        [
            ("팔로워", "/@john/followers", None),
            ("팔로잉", "/@john/following", None),
            ("좋아요", "/@john/likes", None),
        ]
    );
    // 카드의 팔로워·팔로잉 수도 본인에게는 클라이언트 이동이다(남에게는 서버가 리다이렉트하도록 rel=external).
    for href in ["/@john/followers", "/@john/following"] {
        let count = container
            .query_selector(&format!("[data-profile-counts] a[href=\"{href}\"]"))
            .unwrap()
            .unwrap_or_else(|| panic!("{href}"));
        assert_eq!(count.get_attribute("rel"), None);
    }
}

#[wasm_bindgen_test]
async fn likes_tab_renders_mixed_items() {
    let likes: serde_json::Value =
        serde_json::from_str(include_str!("../contract/profile_likes.json")).unwrap();
    let expected: Vec<&str> = likes["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|item| {
            if item["kind"] == "article" {
                "article"
            } else {
                "div"
            }
        })
        .collect();
    let (container, _fetch) = render_own_tab(
        "/@john/likes",
        ("/api/v1/users/john/likes?page=1", 200, likes.to_string()),
        &[],
    )
    .await;
    wait_until(|| exists(&container, "article")).await;
    let cards = container
        .query_selector_all("[id^=post_], article")
        .unwrap();
    let kinds: Vec<String> = (0..cards.length())
        .map(|i| {
            cards
                .item(i)
                .unwrap()
                .unchecked_into::<web_sys::Element>()
                .tag_name()
                .to_lowercase()
        })
        .collect();
    assert_eq!(kinds, expected);
    assert_eq!(
        text(&container, "a[data-state][aria-current=page]"),
        "좋아요"
    );

    let (empty, _fetch) = render_own_tab(
        "/@john/likes",
        (
            "/api/v1/users/john/likes?page=1",
            200,
            EMPTY_ACTIVITY.to_string(),
        ),
        &[],
    )
    .await;
    wait_until(|| {
        empty
            .text_content()
            .unwrap()
            .contains("아직 좋아요한 글이 없습니다.")
    })
    .await;
}

#[wasm_bindgen_test]
async fn follow_tabs_show_empty_copy() {
    for (tab, copy) in [
        ("followers", "아직 팔로워가 없습니다."),
        ("following", "아직 팔로잉하는 계정이 없습니다."),
    ] {
        let list = format!("/api/v1/users/john/{tab}");
        let (container, _fetch) = render_own_tab(
            &format!("/@john/{tab}"),
            (list.as_str(), 200, r#"{"items":[]}"#.to_string()),
            &[],
        )
        .await;
        wait_until(|| container.text_content().unwrap().contains(copy)).await;
    }
}

#[wasm_bindgen_test]
async fn followers_tab_accept_updates_row() {
    let accept = format!("/api/v1/followings/{PENDING_ID}/accept");
    let (container, _fetch) = render_own_tab(
        "/@john/followers",
        ("/api/v1/users/john/followers", 200, followers_json()),
        &[(accept.as_str(), 200, accepted_json())],
    )
    .await;
    wait_until(|| exists(&container, PENDING_ROW)).await;
    // 대기 행에만 수락·거절이 있다.
    assert_eq!(row_buttons(&container, PENDING_ROW), ["수락", "거절"]);
    assert!(row_buttons(&container, ACCEPTED_ROW).is_empty());

    button_in(&container, PENDING_ROW, "수락").unwrap().click();
    wait_until(|| {
        exists(&container, PENDING_ROW) && row_buttons(&container, PENDING_ROW).is_empty()
    })
    .await;
    leptos::task::tick().await;
    assert_eq!(writes(), [format!("PUT {accept} ")]);
}

#[wasm_bindgen_test]
async fn followers_tab_reject_removes_row() {
    let delete = format!("/api/v1/followings/{PENDING_ID}");
    let (container, _fetch) = render_own_tab(
        "/@john/followers",
        ("/api/v1/users/john/followers", 200, followers_json()),
        &[(delete.as_str(), 204, String::new())],
    )
    .await;
    wait_until(|| exists(&container, PENDING_ROW)).await;
    button_in(&container, PENDING_ROW, "거절").unwrap().click();
    wait_until(|| !exists(&container, PENDING_ROW)).await;
    leptos::task::tick().await;
    assert_eq!(writes(), [format!("DELETE {delete} ")]);
    assert!(exists(&container, ACCEPTED_ROW));
}

#[wasm_bindgen_test]
async fn following_tab_unfollow_removes_row() {
    let delete = format!("/api/v1/followings/{ACCEPTED_ID}");
    let (container, _fetch) = render_own_tab(
        "/@john/following",
        ("/api/v1/users/john/following", 200, followers_json()),
        &[(delete.as_str(), 204, String::new())],
    )
    .await;
    wait_until(|| exists(&container, ACCEPTED_ROW)).await;
    // 대기면 "요청 중", 수락이면 "팔로잉" 배지와 언팔로우 버튼.
    assert!(text(&container, PENDING_ROW).contains("요청 중"));
    assert!(text(&container, ACCEPTED_ROW).contains("팔로잉"));
    assert_eq!(row_buttons(&container, PENDING_ROW), ["언팔로우"]);
    assert_eq!(row_buttons(&container, ACCEPTED_ROW), ["언팔로우"]);

    button_in(&container, ACCEPTED_ROW, "언팔로우")
        .unwrap()
        .click();
    wait_until(|| !exists(&container, ACCEPTED_ROW)).await;
    leptos::task::tick().await;
    assert_eq!(writes(), [format!("DELETE {delete} ")]);
    assert!(exists(&container, PENDING_ROW));
}

#[wasm_bindgen_test]
async fn follow_action_pending_blocks_second_click() {
    let accept = format!("/api/v1/followings/{PENDING_ID}/accept");
    let (container, _fetch) = render_own_tab(
        "/@john/followers",
        ("/api/v1/users/john/followers", 200, followers_json()),
        &[(accept.as_str(), 0, String::new())],
    )
    .await;
    wait_until(|| exists(&container, PENDING_ROW)).await;
    let accept_button = button_in(&container, PENDING_ROW, "수락").unwrap();
    accept_button.click();
    wait_until(|| accept_button.get_attribute("aria-disabled").as_deref() == Some("true")).await;
    let reject_button = button_in(&container, PENDING_ROW, "거절").unwrap();
    assert_eq!(
        reject_button.get_attribute("aria-disabled").as_deref(),
        Some("true")
    );
    accept_button.click();
    reject_button.click();
    leptos::task::tick().await;
    leptos::task::tick().await;
    assert_eq!(writes(), [format!("PUT {accept} ")]);
}

#[wasm_bindgen_test]
async fn follow_action_404_removes_row_with_notice() {
    let accept = format!("/api/v1/followings/{PENDING_ID}/accept");
    let (container, _fetch) = render_own_tab(
        "/@john/followers",
        ("/api/v1/users/john/followers", 200, followers_json()),
        &[(accept.as_str(), 404, r#"{"error":"not_found"}"#.into())],
    )
    .await;
    wait_until(|| exists(&container, PENDING_ROW)).await;
    button_in(&container, PENDING_ROW, "수락").unwrap().click();
    wait_until(|| !exists(&container, PENDING_ROW)).await;
    wait_until(|| {
        container
            .text_content()
            .unwrap()
            .contains("이미 처리된 요청입니다.")
    })
    .await;
    assert!(exists(&container, ACCEPTED_ROW));
    assert!(!exists(&container, "[role=alert]"));
}

#[wasm_bindgen_test]
async fn follow_action_failure_keeps_row_with_alert() {
    for (status, body, message) in [
        (
            422,
            r#"{"error":"accept_failed"}"#,
            "팔로우 요청 수락에 실패했습니다.",
        ),
        (
            500,
            "<html>",
            "요청을 처리하지 못했습니다. 다시 시도해 주세요.",
        ),
    ] {
        let accept = format!("/api/v1/followings/{PENDING_ID}/accept");
        let (container, _fetch) = render_own_tab(
            "/@john/followers",
            ("/api/v1/users/john/followers", 200, followers_json()),
            &[(accept.as_str(), status, body.to_string())],
        )
        .await;
        wait_until(|| exists(&container, PENDING_ROW)).await;
        button_in(&container, PENDING_ROW, "수락").unwrap().click();
        wait_until(|| exists(&container, "[role=alert]")).await;
        assert_eq!(text(&container, "[role=alert]"), message, "{status}");
        assert!(exists(&container, PENDING_ROW));
        assert!(precedes(&container, PENDING_ROW, "[role=alert]"));
        assert!(precedes(&container, "[role=alert]", ACCEPTED_ROW));
        assert_eq!(row_buttons(&container, PENDING_ROW), ["수락", "거절"]);
    }
    // 거절 실패는 일반 문구다.
    let delete = format!("/api/v1/followings/{PENDING_ID}");
    let (container, _fetch) = render_own_tab(
        "/@john/followers",
        ("/api/v1/users/john/followers", 200, followers_json()),
        &[(delete.as_str(), 422, r#"{"error":"x"}"#.into())],
    )
    .await;
    wait_until(|| exists(&container, PENDING_ROW)).await;
    button_in(&container, PENDING_ROW, "거절").unwrap().click();
    wait_until(|| exists(&container, "[role=alert]")).await;
    assert_eq!(
        text(&container, "[role=alert]"),
        "요청을 처리하지 못했습니다. 다시 시도해 주세요."
    );
}

#[wasm_bindgen_test]
async fn own_tab_403_moves_to_profile_with_notice() {
    for tab in ["likes", "followers", "following"] {
        let list = if tab == "likes" {
            "/api/v1/users/john/likes?page=1".to_string()
        } else {
            format!("/api/v1/users/john/{tab}")
        };
        let mut routes = vec![
            ("/api/v1/users/john", 200, profile_json(false)),
            (list.as_str(), 403, r#"{"error":"forbidden"}"#.to_string()),
        ];
        routes.push((
            "/api/v1/users/john/posts?page=1",
            200,
            posts_page_json(1, 1),
        ));
        let _fetch = mock_fetch_status(&routes);
        let container = render_app(&format!("/@john/{tab}"));
        let location = web_sys::window().unwrap().location();
        wait_until(|| location.pathname().unwrap() == "/@john").await;
        wait_until(|| {
            container
                .text_content()
                .unwrap()
                .contains("본인만 볼 수 있습니다")
        })
        .await;
        wait_until(|| exists(&container, FIRST_POST)).await;
        assert!(!exists(&container, "[id^=following_row_]"), "{tab}");
        assert!(
            !container.text_content().unwrap().contains("다시 시도"),
            "{tab}: 오류 화면이 아니다"
        );
    }
}

#[wasm_bindgen_test]
async fn own_tab_401_redirects_to_login() {
    let _fetch = mock_fetch_status(&[
        ("/api/v1/users/john", 200, profile_json(false)),
        (
            "/api/v1/users/john/followers",
            401,
            r#"{"error":"unauthorized"}"#.into(),
        ),
    ]);
    set_url("/@john/followers");
    let replaced = RwSignal::new(None::<String>);
    let container = render(move || {
        provide_context(ServerNavigate(replaced));
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <AppRoutes />
            </leptos_router::components::Router>
        }
    });
    wait_until(|| replaced.get_untracked().is_some()).await;
    assert_eq!(
        replaced.get_untracked().as_deref(),
        Some("/login?return_to=%2F%40john%2Ffollowers")
    );
    assert!(!exists(&container, "[id^=following_row_]"));
    assert!(!exists(&container, "[role=alert]"));
}

#[wasm_bindgen_test]
async fn remote_actor_row_has_no_link() {
    let (container, _fetch) = render_own_tab(
        "/@john/followers",
        ("/api/v1/users/john/followers", 200, followers_json()),
        &[],
    )
    .await;
    wait_until(|| exists(&container, PENDING_ROW)).await;
    assert!(!exists(&container, &format!("{PENDING_ROW} a")));
    assert!(text(&container, PENDING_ROW).contains("Alice"));
    assert!(text(&container, PENDING_ROW).contains("@alice@remote.example"));
}

#[wasm_bindgen_test]
async fn local_actor_row_links_profile() {
    let (container, _fetch) = render_own_tab(
        "/@john/followers",
        ("/api/v1/users/john/followers", 200, followers_json()),
        &[],
    )
    .await;
    wait_until(|| exists(&container, ACCEPTED_ROW)).await;
    let link = container
        .query_selector(&format!("{ACCEPTED_ROW} a"))
        .unwrap()
        .unwrap();
    assert_eq!(link.get_attribute("href").as_deref(), Some("/@jane"));
    assert_eq!(link.text_content().as_deref(), Some("제인 스미스"));
    assert!(text(&container, ACCEPTED_ROW).contains("@jane"));
}

/// 한 행을 처리해도 다른 행의 상태(요청 중·실패 문구)는 유지된다(행이 다시 마운트되지 않는다).
#[wasm_bindgen_test]
async fn follow_action_on_one_row_keeps_other_rows_state() {
    let mut page: serde_json::Value = serde_json::from_str(&followers_json()).unwrap();
    page["items"][1]["status"] = "pending".into();
    let accept_a = format!("/api/v1/followings/{PENDING_ID}/accept");
    let delete_a = format!("/api/v1/followings/{PENDING_ID}");
    let delete_b = format!("/api/v1/followings/{ACCEPTED_ID}");

    // B 실패 문구가 떠 있는 상태에서 A를 수락한다.
    let (container, _fetch) = render_own_tab(
        "/@john/followers",
        ("/api/v1/users/john/followers", 200, page.to_string()),
        &[
            (accept_a.as_str(), 200, accepted_json()),
            (delete_b.as_str(), 500, "<html>".into()),
        ],
    )
    .await;
    wait_until(|| exists(&container, ACCEPTED_ROW)).await;
    button_in(&container, ACCEPTED_ROW, "거절").unwrap().click();
    wait_until(|| exists(&container, "[role=alert]")).await;
    button_in(&container, PENDING_ROW, "수락").unwrap().click();
    wait_until(|| row_buttons(&container, PENDING_ROW).is_empty()).await;
    leptos::task::tick().await;
    assert!(
        exists(&container, "[role=alert]"),
        "B 행 실패 문구가 남는다"
    );

    // B 요청이 보류된 상태에서 A를 거절한다.
    let (container, _fetch) = render_own_tab(
        "/@john/followers",
        ("/api/v1/users/john/followers", 200, page.to_string()),
        &[
            (delete_a.as_str(), 204, String::new()),
            (delete_b.as_str(), 0, String::new()),
        ],
    )
    .await;
    wait_until(|| exists(&container, ACCEPTED_ROW)).await;
    let reject_b = button_in(&container, ACCEPTED_ROW, "거절").unwrap();
    reject_b.click();
    wait_until(|| reject_b.get_attribute("aria-disabled").as_deref() == Some("true")).await;
    button_in(&container, PENDING_ROW, "거절").unwrap().click();
    wait_until(|| !exists(&container, PENDING_ROW)).await;
    leptos::task::tick().await;
    let reject_b = button_in(&container, ACCEPTED_ROW, "거절").unwrap();
    assert_eq!(
        reject_b.get_attribute("aria-disabled").as_deref(),
        Some("true"),
        "B 행은 여전히 요청 중이다"
    );
    reject_b.click();
    leptos::task::tick().await;
    leptos::task::tick().await;
    assert_eq!(
        writes()
            .iter()
            .filter(|w| w.starts_with(&format!("DELETE {delete_b}")))
            .count(),
        1
    );
}

/// 공개 탭이 403을 받아도 로딩에 갇히지 않고 오류·재시도를 보여 준다.
#[wasm_bindgen_test]
async fn public_tab_403_shows_error_instead_of_loading() {
    let _fetch = mock_fetch_status(&[
        ("/api/v1/users/john", 200, profile_json(false)),
        (
            "/api/v1/users/john/posts?page=1",
            403,
            r#"{"error":"forbidden"}"#.into(),
        ),
    ]);
    let container = render_app("/@john/posts");
    wait_until(|| exists(&container, "[role=alert]")).await;

    assert!(container.text_content().unwrap().contains("다시 시도"));
}

/// 좋아요 탭의 한 페이지가 필터링으로 전부 비어도 다음 페이지 이동 링크를 보여 준다.
#[wasm_bindgen_test]
async fn likes_tab_empty_page_with_more_pages_keeps_pagination() {
    let (container, _fetch) = render_own_tab(
        "/@john/likes",
        (
            "/api/v1/users/john/likes?page=1",
            200,
            r#"{"items":[],"page":1,"pages":2,"count":20}"#.into(),
        ),
        &[],
    )
    .await;
    wait_until(|| exists(&container, r#"a[href="/@john/likes?page=2"]"#)).await;

    assert!(
        container
            .text_content()
            .unwrap()
            .contains("아직 좋아요한 글이 없습니다.")
    );
}

/// 피드 계약 fixture의 부스트 아닌 글을 본떠 `ids` 순서로 한 페이지를 만든다.
fn feed_json(ids: &[u64], next_page: Option<u32>) -> String {
    let mut value: serde_json::Value =
        serde_json::from_str(include_str!("../contract/feed.json")).unwrap();
    let template = value["posts"][1].clone();
    value["posts"] = ids
        .iter()
        .map(|id| {
            let mut post = template.clone();
            post["id"] = (*id).into();
            post["slug"] = format!("feed-{id}").into();
            post
        })
        .collect();
    value["pagination"]["next_page"] = next_page.into();
    value.to_string()
}

fn feed_page(ids: &[u64], next_page: Option<u32>) -> news_spa::types::FeedPage {
    serde_json::from_str(&feed_json(ids, next_page)).unwrap()
}

/// 감시 콜백이 저절로 불리지 않도록 `IntersectionObserver`를 빈 클래스로 바꾼다. 사라질 때 되돌린다.
struct StubObserver;

impl StubObserver {
    fn install() -> Self {
        js_sys::eval(
            "globalThis.__realObserver ??= globalThis.IntersectionObserver; \
             globalThis.IntersectionObserver = class { observe() {} unobserve() {} disconnect() {} };",
        )
        .unwrap();
        StubObserver
    }
}

impl Drop for StubObserver {
    fn drop(&mut self) {
        js_sys::eval("globalThis.IntersectionObserver = globalThis.__realObserver").unwrap();
    }
}

/// 피드 화면을 그린다. `back`이 참이면 history 이동(뒤로 가기)으로 들어온 것처럼 한다.
fn render_feed(state: FeedState, back: bool) -> (web_sys::HtmlElement, StubObserver) {
    let (container, observer, _) = render_feed_navigating(state, back);
    (container, observer)
}

/// `render_feed`와 같되 서버 화면으로의 전체 이동을 `ServerNavigate` 신호로 받는다.
fn render_feed_navigating(
    state: FeedState,
    back: bool,
) -> (web_sys::HtmlElement, StubObserver, RwSignal<Option<String>>) {
    let observer = StubObserver::install();
    let navigated = RwSignal::new(None::<String>);
    let container = render(move || {
        provide_context(state);
        provide_context(HistoryNavigation(RwSignal::new(back)));
        provide_context(ServerNavigate(navigated));
        view! {
            <leptos_router::components::Router>
                <FeedPage />
            </leptos_router::components::Router>
        }
    });
    (container, observer, navigated)
}

/// 목록 카드의 id를 화면 순서대로.
fn feed_ids(container: &web_sys::HtmlElement) -> Vec<String> {
    let cards = container
        .query_selector_all("#posts_list > [id^='post_']")
        .unwrap();
    (0..cards.length())
        .map(|i| {
            cards
                .item(i)
                .unwrap()
                .unchecked_into::<web_sys::Element>()
                .id()
        })
        .collect()
}

fn feed_requests(mock: &FetchMock, page: u32) -> usize {
    let path = format!("/api/v1/feed?page={page}");
    logged(mock).iter().filter(|p| **p == path).count()
}

/// Rails `Views::Activities::Feed`: `max-w-2xl` 안에 `space-y-4` 목록, 응답 순서 그대로.
#[wasm_bindgen_test]
async fn feed_renders_cards_in_order() {
    let _fetch = mock_fetch(&[("/api/v1/feed?page=1", feed_json(&[3, 2, 1], None))]);
    let (container, _observer) = render_feed(FeedState::new(), false);
    wait_until(|| exists(&container, "#post_1")).await;

    assert_eq!(feed_ids(&container), ["post_3", "post_2", "post_1"]);
    let list = container
        .query_selector(".max-w-2xl #posts_list")
        .unwrap()
        .expect("목록은 max-w-2xl 안에 있다");
    assert!(has_class(&list, "space-y-4"));
}

fn feed_sidebar_json(tags: &[&str]) -> String {
    let mut value: serde_json::Value =
        serde_json::from_str(include_str!("../contract/sidebar.json")).unwrap();
    value["tags"] = tags.iter().map(|t| serde_json::Value::from(*t)).collect();
    value.to_string()
}

/// Stitch 시안(#1330): 1024px 이상 본문 + 20rem 사이드바(상단 고정), 미만은 `max-w-2xl` 한 단.
#[wasm_bindgen_test]
async fn feed_sidebar_shows_my_card_and_popular_tags() {
    let _fetch = mock_fetch(&[
        ("/api/v1/feed?page=1", feed_json(&[1], None)),
        (
            "/api/v1/account",
            include_str!("../contract/account.json").to_string(),
        ),
        (
            "/api/v1/sidebar",
            feed_sidebar_json(&["ruby", "rails", "루비 온 레일즈", "a", "b", "c"]),
        ),
    ]);
    let (container, _observer) = render_feed(FeedState::new(), false);
    wait_until(|| exists(&container, "aside a[href^='/tag/']")).await;
    wait_until(|| exists(&container, "aside a[href='/@john']")).await;

    let layout = container.query_selector(".max-w-2xl").unwrap().unwrap();
    for class in [
        "lg:grid",
        "lg:max-w-none",
        "lg:grid-cols-[minmax(0,1fr)_20rem]",
        "lg:items-start",
        "lg:gap-8",
    ] {
        assert!(has_class(&layout, class), "{class}");
    }
    let aside = container
        .query_selector("aside[aria-label='피드 사이드바']")
        .unwrap()
        .expect("사이드바");
    for class in ["hidden", "lg:block", "lg:sticky", "lg:top-22"] {
        assert!(has_class(&aside, class), "{class}");
    }
    let text = aside.text_content().unwrap();
    assert!(text.contains("존 도") && text.contains("@john"));
    let profile = aside.query_selector("a[href='/@john']").unwrap().unwrap();
    assert_eq!(profile.text_content().as_deref(), Some("내 프로필"));
    let new_article = aside
        .query_selector("a[href='/articles/new']")
        .unwrap()
        .unwrap();
    assert_eq!(new_article.text_content().as_deref(), Some("글 등록"));
    assert!(aside.text_content().unwrap().contains("인기 해시태그"));

    // 피드는 태그 필터가 없어 기사 태그 목록으로 보낸다. 시안처럼 5개까지.
    let tags = aside.query_selector_all("a[href^='/tag/']").unwrap();
    let hrefs: Vec<String> = (0..tags.length())
        .map(|i| {
            tags.item(i)
                .unwrap()
                .unchecked_into::<web_sys::Element>()
                .get_attribute("href")
                .unwrap()
        })
        .collect();
    assert_eq!(
        hrefs,
        [
            "/tag/ruby",
            "/tag/rails",
            "/tag/%EB%A3%A8%EB%B9%84%20%EC%98%A8%20%EB%A0%88%EC%9D%BC%EC%A6%88",
            "/tag/a",
            "/tag/b"
        ]
    );
    let first = tags.item(0).unwrap().unchecked_into::<web_sys::Element>();
    assert_eq!(first.text_content().as_deref(), Some("#ruby"));
    for class in [
        "min-h-11",
        "min-w-11",
        "justify-center",
        "hover:text-content",
    ] {
        assert!(has_class(&first, class), "{class}");
    }
    // 라이트 테마 surface-muted 위 accent-text는 4.08:1로 AA 미달이다.
    assert!(!has_class(&first, "hover:text-accent-text"));
}

/// 한쪽 조회만 실패하면 그 카드만 빠지고 다른 카드는 남는다.
#[wasm_bindgen_test]
async fn feed_sidebar_hides_only_the_failed_card() {
    {
        let _fetch = mock_fetch_status(&[
            ("/api/v1/feed?page=1", 200, feed_json(&[1], None)),
            ("/api/v1/account", 401, "{}".to_string()),
            ("/api/v1/sidebar", 200, feed_sidebar_json(&["ruby"])),
        ]);
        let (container, _observer) = render_feed(FeedState::new(), false);
        wait_until(|| exists(&container, "aside a[href='/tag/ruby']")).await;
        assert!(!exists(&container, "aside a[href='/articles/new']"));
    }
    {
        let _fetch = mock_fetch_status(&[
            ("/api/v1/feed?page=1", 200, feed_json(&[1], None)),
            (
                "/api/v1/account",
                200,
                include_str!("../contract/account.json").to_string(),
            ),
            ("/api/v1/sidebar", 500, "{}".to_string()),
        ]);
        let (container, _observer) = render_feed(FeedState::new(), false);
        wait_until(|| exists(&container, "aside a[href='/@john']")).await;
        assert!(!exists(&container, "aside a[href^='/tag/']"));
    }
}

#[wasm_bindgen_test]
async fn feed_sidebar_failure_keeps_the_feed() {
    let _fetch = mock_fetch_status(&[
        ("/api/v1/feed?page=1", 200, feed_json(&[2, 1], None)),
        ("/api/v1/account", 500, "{}".to_string()),
        ("/api/v1/sidebar", 500, "{}".to_string()),
    ]);
    let (container, _observer) = render_feed(FeedState::new(), false);
    wait_until(|| exists(&container, "#post_1")).await;
    // 실패한 사이드바 카드는 그리지 않는다(시간 안에 링크가 생기지 않아야 한다).
    assert!(!wait_for(|| exists(&container, "aside a")).await);
    assert_eq!(feed_ids(&container), ["post_2", "post_1"]);
    assert!(!exists(&container, "#feed-retry"));
}

#[wasm_bindgen_test]
async fn feed_empty_state() {
    let _fetch = mock_fetch(&[("/api/v1/feed?page=1", feed_json(&[], None))]);
    let (container, _observer) = render_feed(FeedState::new(), false);
    wait_until(|| exists(&container, "#posts_list")).await;

    let list = container.query_selector("#posts_list").unwrap().unwrap();
    assert_eq!(list.child_element_count(), 1);
    assert_eq!(
        list.text_content().unwrap().trim(),
        "표시할 포스트가 없습니다. 다른 사용자를 팔로우하거나 첫 포스트를 작성해보세요!"
    );
}

/// Rails `boost_attribution`: 부스트한 사람 이름, 이름이 비면 "알 수 없음". 부스트가 아니면(null) 그리지 않는다.
#[wasm_bindgen_test]
async fn post_card_shows_booster() {
    let card = |boosted_by: serde_json::Value| {
        let mut post: serde_json::Value =
            serde_json::from_str(include_str!("../contract/feed.json")).unwrap();
        post["posts"][1]["boosted_by"] = boosted_by;
        let post: news_spa::types::Post = serde_json::from_value(post["posts"][1].clone()).unwrap();
        render(move || view! { <PostCard post /> })
            .text_content()
            .unwrap()
    };

    assert!(card("철수".into()).contains("철수님이 부스트함"));
    assert!(card("".into()).contains("알 수 없음님이 부스트함"));
    assert!(!card(serde_json::Value::Null).contains("부스트함"));
}

#[wasm_bindgen_test]
async fn feed_skips_duplicate_ids_on_append() {
    let _fetch = mock_fetch(&[
        ("/api/v1/feed?page=1", feed_json(&[3, 2, 1], Some(2))),
        ("/api/v1/feed?page=2", feed_json(&[1, 0], None)),
    ]);
    let (container, _observer) = render_feed(FeedState::new(), false);
    wait_until(|| exists(&container, "#load-more")).await;

    click(&container, "#load-more");
    wait_until(|| exists(&container, "#post_0")).await;

    assert_eq!(
        feed_ids(&container),
        ["post_3", "post_2", "post_1", "post_0"]
    );
}

#[wasm_bindgen_test]
async fn feed_stops_when_no_next_page() {
    let _fetch = mock_fetch(&[("/api/v1/feed?page=1", feed_json(&[3, 2, 1], None))]);
    let (container, _observer) = render_feed(FeedState::new(), false);
    wait_until(|| exists(&container, "#post_1")).await;

    assert!(!exists(&container, "#feed-sentinel"));
    assert!(!exists(&container, "#load-more"));
}

#[wasm_bindgen_test]
async fn feed_load_more_button_loads_next_page() {
    let fetch = mock_fetch(&[
        ("/api/v1/feed?page=1", feed_json(&[3, 2, 1], Some(2))),
        ("/api/v1/feed?page=2", feed_json(&[0], None)),
    ]);
    let (container, _observer) = render_feed(FeedState::new(), false);
    wait_until(|| exists(&container, "#load-more") && exists(&container, "#feed-sentinel")).await;

    click(&container, "#load-more");
    click(&container, "#load-more");
    wait_until(|| exists(&container, "#post_0")).await;

    assert_eq!(feed_requests(&fetch, 2), 1);
    assert_eq!(
        feed_ids(&container),
        ["post_3", "post_2", "post_1", "post_0"]
    );
}

#[wasm_bindgen_test]
async fn feed_load_failure_shows_retry() {
    let fetch = mock_fetch_status(&[
        ("/api/v1/feed?page=1", 200, feed_json(&[3, 2, 1], Some(2))),
        ("/api/v1/feed?page=2", 500, "{}".into()),
    ]);
    let (container, _observer) = render_feed(FeedState::new(), false);
    wait_until(|| exists(&container, "#load-more")).await;

    click(&container, "#load-more");
    wait_until(|| exists(&container, "#feed-retry")).await;
    // 작성창에도 role=alert 영역이 항상 있어 피드 오류 문구(`p`)로 좁힌다.
    assert!(!text(&container, "p[role=alert]").trim().is_empty());
    assert!(!exists(&container, "#load-more"));

    click(&container, "#feed-retry");
    wait_until(|| feed_requests(&fetch, 2) == 2).await;
    assert_eq!(feed_requests(&fetch, 1), 1);
}

/// 뒤로 가기로 돌아오면 불러온 목록을 그대로 쓰고 다시 받지 않는다.
#[wasm_bindgen_test]
async fn feed_restores_state_on_back() {
    let state = FeedState::new();
    state.append_page(feed_page(&[5, 4, 3], Some(2)));
    state.append_page(feed_page(&[2, 1], Some(3)));
    state.loaded.set(true);
    let fetch = mock_fetch(&[]);
    let (container, _observer) = render_feed(state, true);
    leptos::task::tick().await;
    leptos::task::tick().await;

    // 사이드바(`/account`·`/sidebar`)는 화면마다 받는다. 목록만 다시 받지 않는다.
    assert!(!logged(&fetch).iter().any(|p| p.starts_with("/api/v1/feed")));
    assert_eq!(
        feed_ids(&container),
        ["post_5", "post_4", "post_3", "post_2", "post_1"]
    );
    assert!(exists(&container, "#load-more"));
}

/// 헤더 링크 등 뒤로 가기가 아닌 진입은 보관한 목록을 버리고 1페이지부터 받는다.
#[wasm_bindgen_test]
async fn feed_refetches_when_not_back() {
    let state = FeedState::new();
    state.append_page(feed_page(&[5, 4], Some(2)));
    state.loaded.set(true);
    let fetch = mock_fetch(&[("/api/v1/feed?page=1", feed_json(&[9], None))]);
    let (container, _observer) = render_feed(state, false);
    wait_until(|| exists(&container, "#post_9")).await;

    assert_eq!(feed_requests(&fetch, 1), 1);
    assert_eq!(feed_ids(&container), ["post_9"]);
}

/// 다시 시도를 요청 중에 또 눌러도 `load_next`가 요청을 하나만 보낸다(LoadMore의 pending 가드와 별개).
#[wasm_bindgen_test]
async fn feed_retry_ignores_clicks_while_pending() {
    let failing = mock_fetch_status(&[
        ("/api/v1/feed?page=1", 200, feed_json(&[3, 2, 1], Some(2))),
        ("/api/v1/feed?page=2", 500, "{}".into()),
    ]);
    let (container, _observer) = render_feed(FeedState::new(), false);
    wait_until(|| exists(&container, "#load-more")).await;
    click(&container, "#load-more");
    wait_until(|| exists(&container, "#feed-retry")).await;
    drop(failing);

    // 응답하지 않는 2페이지로 바꿔 요청을 붙잡아 둔다.
    let pending = mock_fetch_status(&[("/api/v1/feed?page=2", 0, String::new())]);
    let retry: web_sys::HtmlElement = container
        .query_selector("#feed-retry")
        .unwrap()
        .unwrap()
        .unchecked_into();
    retry.click();
    // 화면 갱신은 비동기라 두 번째 클릭도 붙어 있는 버튼(위임 이벤트)에 닿는다.
    assert!(retry.is_connected());
    retry.click();
    leptos::task::tick().await;
    leptos::task::tick().await;

    assert_eq!(feed_requests(&pending, 2), 1);
}

/// 작성창 테스트용 피드: 카드마다 작성자·본문이 달라 답글 배너를 구별할 수 있다.
fn composer_feed_json(ids: &[u64]) -> String {
    let mut value: serde_json::Value = serde_json::from_str(&feed_json(ids, None)).unwrap();
    for post in value["posts"].as_array_mut().unwrap() {
        let id = post["id"].as_u64().unwrap();
        post["author_name"] = format!("작성자{id}").into();
        post["body_html"] = format!("<p>본문</p><p>{id}</p>").into();
    }
    value.to_string()
}

/// `POST /posts` 201 응답(`{ post }`).
fn created_feed_post_json(id: u64) -> String {
    let value: serde_json::Value = serde_json::from_str(&composer_feed_json(&[id])).unwrap();
    serde_json::json!({ "post": value["posts"][0] }).to_string()
}

/// 작성창이 있는 피드를 띄우고 첫 페이지(3, 2, 1)가 그려질 때까지 기다린다.
async fn open_composer(
    posts: (u16, String),
    drafts: (u16, String),
) -> (
    web_sys::HtmlElement,
    StubObserver,
    RwSignal<Option<String>>,
    FetchMock,
) {
    let fetch = mock_fetch_status(&[
        ("/api/v1/feed?page=1", 200, composer_feed_json(&[3, 2, 1])),
        ("/api/v1/posts", posts.0, posts.1),
        ("/api/v1/blog_drafts", drafts.0, drafts.1),
    ]);
    // 블로그로 넘기기는 SPA 이동이라 주소로 확인한다. 앞 테스트가 남긴 주소와 섞이지 않게 정한다.
    set_url("/feed");
    let (container, observer, navigated) = render_feed_navigating(FeedState::new(), false);
    wait_until(|| exists(&container, "#post_1")).await;
    (container, observer, navigated, fetch)
}

fn type_body(container: &web_sys::HtmlElement, value: &str) {
    input_text(
        &container.query_selector("#post_body").unwrap().unwrap(),
        value,
    );
}

fn submit_label(container: &web_sys::HtmlElement) -> String {
    text(container, "#post_form button[type=submit]")
        .trim()
        .to_string()
}

fn blog_draft_requests(mock: &FetchMock) -> usize {
    logged(mock)
        .iter()
        .filter(|p| *p == "/api/v1/blog_drafts")
        .count()
}

#[wasm_bindgen_test]
async fn composer_posts_new_post_and_prepends() {
    let (container, _observer, _nav, _fetch) =
        open_composer((201, created_feed_post_json(9)), (404, "{}".into())).await;
    assert_eq!(submit_label(&container), "게시");

    type_body(&container, "새 글");
    submit(&container, "#post_form");
    wait_until(|| exists(&container, "#post_9") && !writes().is_empty()).await;

    assert_eq!(
        writes(),
        [r#"POST /api/v1/posts {"post":{"body":"<p>새 글</p>"}}"#]
    );
    assert_eq!(
        feed_ids(&container),
        ["post_9", "post_3", "post_2", "post_1"]
    );
    assert!(area_value(&container, "#post_body").is_empty());
}

#[wasm_bindgen_test]
async fn composer_reply_mode_from_card() {
    let (container, _observer, _nav, _fetch) =
        open_composer((201, created_feed_post_json(9)), (404, "{}".into())).await;
    assert!(!exists(&container, "#post_reply_banner"));

    click(&container, "#post_2 button[data-reply]");
    wait_until(|| exists(&container, "#post_reply_banner")).await;
    assert_eq!(text(&container, "[data-reply-label]"), "작성자2");
    assert_eq!(text(&container, "[data-reply-preview]"), "본문 2");
    assert!(text(&container, "#post_reply_banner").contains("답글 작성 중 : 작성자2"));
    assert_eq!(submit_label(&container), "답글");
    let focused = document().active_element().map(|el| el.id());
    assert_eq!(focused.as_deref(), Some("post_body"));

    type_body(&container, "답글이에요");
    submit(&container, "#post_form");
    wait_until(|| exists(&container, "#post_9") && !writes().is_empty()).await;

    assert_eq!(
        writes(),
        [r#"POST /api/v1/posts {"post":{"body":"<p>답글이에요</p>","parent_id":2}}"#]
    );
    wait_until(|| !exists(&container, "#post_reply_banner")).await;
    assert_eq!(submit_label(&container), "게시");
}

/// 카드의 답글 버튼에 직접 달린 답글 수를 보인다(0이면 숫자 없음). Rails `post_actions`와 같다.
#[wasm_bindgen_test]
async fn feed_card_shows_children_count_on_reply_button() {
    let mut value: serde_json::Value =
        serde_json::from_str(&composer_feed_json(&[3, 2, 1])).unwrap();
    value["posts"][1]["children_count"] = 4.into();
    let _fetch = mock_fetch(&[("/api/v1/feed?page=1", value.to_string())]);
    let (container, _observer) = render_feed(FeedState::new(), false);
    wait_until(|| exists(&container, "#post_1")).await;

    assert_eq!(
        text(&container, "#post_2 button[data-reply]").trim(),
        "답글4"
    );
    assert_eq!(
        text(&container, "#post_3 button[data-reply]").trim(),
        "답글"
    );
}

/// 피드에서 답글을 달면 부모 카드의 답글 수가 하나 늘어난다(Rails는 부모 카드를 다시 그렸다).
#[wasm_bindgen_test]
async fn composer_reply_bumps_parent_children_count() {
    let mut created: serde_json::Value = serde_json::from_str(&created_feed_post_json(9)).unwrap();
    created["post"]["parent_id"] = 2.into();
    let (container, _observer, _nav, _fetch) =
        open_composer((201, created.to_string()), (404, "{}".into())).await;
    assert_eq!(
        text(&container, "#post_2 button[data-reply]").trim(),
        "답글"
    );

    click(&container, "#post_2 button[data-reply]");
    wait_until(|| exists(&container, "#post_reply_banner")).await;
    type_body(&container, "답글이에요");
    submit(&container, "#post_form");
    wait_until(|| exists(&container, "#post_9") && !writes().is_empty()).await;

    assert_eq!(
        text(&container, "#post_2 button[data-reply]").trim(),
        "답글1"
    );
    assert_eq!(
        text(&container, "#post_3 button[data-reply]").trim(),
        "답글"
    );
}

/// 카드에서 바꾼 좋아요는 보관한 목록에 남아, 뒤로 가기로 카드를 다시 만들어도 같은 상태이고 다음 클릭은 취소(DELETE)다.
#[wasm_bindgen_test]
async fn feed_back_keeps_reaction_changes() {
    let _fetch = mock_fetch(&[
        ("/api/v1/feed?page=1", composer_feed_json(&[3, 2, 1])),
        (
            "/api/v1/posts/feed-2/like",
            r#"{"liked":true,"likes_count":5}"#.into(),
        ),
    ]);
    let state = FeedState::new();
    let (first, _observer) = render_feed(state, false);
    wait_until(|| exists(&first, "#post_2")).await;
    click(&first, "#post_2 button[aria-pressed]");
    wait_until(|| !writes().is_empty()).await;
    wait_until(|| {
        text(&first, "#post_2 button[aria-pressed]")
            .trim()
            .ends_with('5')
    })
    .await;

    let (restored, _observer) = render_feed(state, true);
    leptos::task::tick().await;
    leptos::task::tick().await;
    let like = restored
        .query_selector("#post_2 button[aria-pressed]")
        .unwrap()
        .unwrap();
    assert_eq!(like.get_attribute("aria-pressed").as_deref(), Some("true"));
    assert!(like.text_content().unwrap().trim().ends_with('5'));

    like.unchecked_into::<web_sys::HtmlElement>().click();
    wait_until(|| writes().len() == 2).await;
    assert_eq!(
        writes().last().map(String::as_str),
        Some("DELETE /api/v1/posts/feed-2/like ")
    );
}

/// 답글 모드에서 취소 없이 다른 카드의 "답글"을 누르면 대상만 바뀌고 입력은 남는다.
#[wasm_bindgen_test]
async fn composer_reply_target_switches() {
    let (container, _observer, _nav, _fetch) =
        open_composer((201, created_feed_post_json(9)), (404, "{}".into())).await;
    click(&container, "#post_2 button[data-reply]");
    wait_until(|| exists(&container, "#post_reply_banner")).await;
    type_body(&container, "쓰던 글");

    click(&container, "#post_3 button[data-reply]");
    wait_until(|| text(&container, "[data-reply-label]") == "작성자3").await;

    assert_eq!(text(&container, "[data-reply-preview]"), "본문 3");
    assert_eq!(area_value(&container, "#post_body"), "쓰던 글");
}

#[wasm_bindgen_test]
async fn composer_cancel_reply() {
    let (container, _observer, _nav, _fetch) =
        open_composer((201, created_feed_post_json(9)), (404, "{}".into())).await;
    click(&container, "#post_2 button[data-reply]");
    wait_until(|| exists(&container, "#post_reply_banner")).await;

    click(&container, "#post_reply_cancel");
    wait_until(|| !exists(&container, "#post_reply_banner")).await;

    assert_eq!(submit_label(&container), "게시");
}

#[wasm_bindgen_test]
async fn composer_failure_keeps_body() {
    let (container, _observer, _nav, fetch) = open_composer(
        (
            422,
            r#"{"error":"validation_failed","messages":["본문이 너무 깁니다"]}"#.into(),
        ),
        (404, "{}".into()),
    )
    .await;
    type_body(&container, "실패할 글");
    submit(&container, "#post_form");
    wait_until(|| text(&container, "#post_form [role=alert]").contains("본문이 너무 깁니다")).await;
    assert_eq!(area_value(&container, "#post_body"), "실패할 글");
    drop(fetch);

    let _limited = mock_fetch_status(&[(
        "/api/v1/posts",
        429,
        r#"{"error":"rate_limited","message":"너무 자주 작성했습니다. 잠시 후 다시 시도해 주세요."}"#
            .into(),
    )]);
    submit(&container, "#post_form");
    wait_until(|| {
        text(&container, "#post_form [role=alert]")
            .contains("너무 자주 작성했습니다. 잠시 후 다시 시도해 주세요.")
    })
    .await;
    assert!(!text(&container, "#post_form [role=alert]").contains("본문이 너무 깁니다"));
    assert_eq!(area_value(&container, "#post_body"), "실패할 글");
    assert_eq!(feed_ids(&container), ["post_3", "post_2", "post_1"]);
}

#[wasm_bindgen_test]
async fn composer_blog_handoff_navigates_with_key() {
    let (container, _observer, navigated, _fetch) =
        open_composer((404, "{}".into()), (201, r#"{"draft_key":"abcd"}"#.into())).await;
    type_body(&container, "블로그로");

    click(&container, "#post_blog");
    wait_until(|| current_url(&window()) == "/blog_posts/new?draft_key=abcd").await;

    // 전체 페이지 이동이 아니라 SPA 이동이다.
    assert_eq!(navigated.get_untracked(), None);
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(
        writes(),
        [r#"POST /api/v1/blog_drafts {"body":"<p>블로그로</p>"}"#]
    );
}

/// 보관이 끝나 이동을 시작한 뒤에는 "게시"가 같은 본문을 짧은 글로 올리지 않는다.
#[wasm_bindgen_test]
async fn composer_blocks_actions_after_blog_handoff_starts() {
    let (container, _observer, _navigated, fetch) = open_composer(
        (201, created_feed_post_json(9)),
        (201, r#"{"draft_key":"abcd"}"#.into()),
    )
    .await;
    type_body(&container, "블로그로");
    click(&container, "#post_blog");
    wait_until(|| current_url(&window()) == "/blog_posts/new?draft_key=abcd").await;
    leptos::task::tick().await;

    assert_eq!(
        container
            .query_selector("#post_form button[type=submit]")
            .unwrap()
            .unwrap()
            .get_attribute("aria-disabled")
            .as_deref(),
        Some("true")
    );
    assert!(
        container
            .query_selector("#post_body[readonly]")
            .unwrap()
            .is_some()
    );
    submit(&container, "#post_form");
    click(&container, "#post_blog");
    leptos::task::tick().await;
    leptos::task::tick().await;

    // 전역 쓰기 로그는 앞 테스트의 늦은 기록이 섞이므로, 이 테스트가 건 가짜 fetch의 동기 로그로 센다.
    assert_eq!(blog_draft_requests(&fetch), 1);
    assert!(!logged(&fetch).iter().any(|p| p == "/api/v1/posts"));
}

#[wasm_bindgen_test]
async fn composer_blog_handoff_empty_body_skips_stash() {
    let (container, _observer, navigated, fetch) =
        open_composer((404, "{}".into()), (201, r#"{"draft_key":"abcd"}"#.into())).await;

    click(&container, "#post_blog");
    wait_until(|| current_url(&window()) == "/blog_posts/new").await;

    assert_eq!(navigated.get_untracked(), None);
    assert_eq!(blog_draft_requests(&fetch), 0);
}

#[wasm_bindgen_test]
async fn composer_blog_handoff_failure_stays() {
    let (container, _observer, _navigated, failing) = open_composer(
        (404, "{}".into()),
        (
            503,
            r#"{"error":"draft_stash_failed","message":"편집기로 초안을 넘기지 못했습니다. 다시 시도해 주세요."}"#
                .into(),
        ),
    )
    .await;
    type_body(&container, "남을 글");

    click(&container, "#post_blog");
    wait_until(|| {
        text(&container, "#post_form [role=alert]")
            .contains("편집기로 초안을 넘기지 못했습니다. 다시 시도해 주세요.")
    })
    .await;
    assert_eq!(current_url(&window()), "/feed");
    assert_eq!(area_value(&container, "#post_body"), "남을 글");
    drop(failing);

    // 응답하지 않는 보관 요청으로 붙잡아 두고 연타한다.
    let pending = mock_fetch_status(&[("/api/v1/blog_drafts", 0, String::new())]);
    let blog: web_sys::HtmlElement = container
        .query_selector("#post_blog")
        .unwrap()
        .unwrap()
        .unchecked_into();
    blog.click();
    leptos::task::tick().await;
    assert_eq!(blog.get_attribute("aria-disabled").as_deref(), Some("true"));
    // 보관하는 동안 입력한 글이 조용히 사라지지 않도록 입력도 잠근다.
    assert!(
        container
            .query_selector("#post_body[readonly]")
            .unwrap()
            .is_some()
    );
    blog.click();
    leptos::task::tick().await;
    leptos::task::tick().await;

    assert_eq!(blog_draft_requests(&pending), 1);
    assert_eq!(current_url(&window()), "/feed");
}

#[wasm_bindgen_test]
async fn composer_counter() {
    let (container, _observer, _nav, _fetch) =
        open_composer((404, "{}".into()), (404, "{}".into())).await;
    assert_eq!(
        text(&container, "#post_form [data-counter]").trim(),
        "0/1000"
    );

    type_body(&container, "가나다");
    leptos::task::tick().await;

    assert_eq!(
        text(&container, "#post_form [data-counter]").trim(),
        "3/1000"
    );
}

#[wasm_bindgen_test]
async fn composer_invalid_parent_clears_reply_and_reloads_feed() {
    let (container, _observer, _nav, fetch) = open_composer(
        (422, r#"{"error":"invalid_parent"}"#.into()),
        (404, "{}".into()),
    )
    .await;
    assert_eq!(feed_requests(&fetch, 1), 1);

    click(&container, "#post_2 button[data-reply]");
    wait_until(|| exists(&container, "#post_reply_banner")).await;
    type_body(&container, "지워진 글에 답글");
    submit(&container, "#post_form");

    wait_until(|| {
        text(&container, "#post_form [role=alert]")
            .contains("답글을 달 수 없는 글입니다. 목록을 새로고침했습니다.")
    })
    .await;
    assert!(!exists(&container, "#post_reply_banner"));
    assert_eq!(area_value(&container, "#post_body"), "지워진 글에 답글");
    wait_until(|| feed_requests(&fetch, 1) >= 2).await;
}

#[wasm_bindgen_test]
async fn composer_uncertain_failure_reloads_feed_and_locks_same_body() {
    let (container, _observer, _nav, fetch) =
        open_composer((500, r#"{"error":"internal"}"#.into()), (404, "{}".into())).await;
    assert_eq!(feed_requests(&fetch, 1), 1);

    type_body(&container, "불확실한 글");
    submit(&container, "#post_form");

    wait_until(|| {
        text(&container, "#post_form [role=alert]").contains(
            "등록 여부를 확인하지 못했습니다. 목록을 새로고침했으니 확인한 뒤 다시 시도해 주세요.",
        )
    })
    .await;
    wait_until(|| feed_requests(&fetch, 1) >= 2).await;

    let submit_disabled = || {
        container
            .query_selector("#post_form button[type=submit]")
            .unwrap()
            .unwrap()
            .get_attribute("aria-disabled")
    };
    assert_eq!(submit_disabled().as_deref(), Some("true"));

    // 공백만 붙여 같은 본문으로 입력하면 잠금이 유지된다.
    type_body(&container, "불확실한 글  ");
    leptos::task::tick().await;
    assert_eq!(submit_disabled().as_deref(), Some("true"));

    // 본문을 바꾸면 잠금이 풀린다.
    type_body(&container, "불확실한 글 수정");
    leptos::task::tick().await;
    assert_eq!(submit_disabled().as_deref(), Some("false"));
}

/// 다음 페이지를 받는 중에 재조회가 일어나도 1페이지를 다시 받고, 늦게 온 옛 페이지는 버린다.
#[wasm_bindgen_test]
async fn composer_reload_while_next_page_pending_refetches_first_page() {
    let mut first: serde_json::Value =
        serde_json::from_str(&composer_feed_json(&[3, 2, 1])).unwrap();
    first["pagination"]["next_page"] = 2.into();
    let fetch = mock_fetch_status(&[
        ("/api/v1/feed?page=1", 200, first.to_string()),
        ("/api/v1/feed?page=2", 0, String::new()),
        ("/api/v1/posts", 500, r#"{"error":"internal"}"#.into()),
    ]);
    let (container, _observer, _nav) = render_feed_navigating(FeedState::new(), false);
    wait_until(|| exists(&container, "#post_1")).await;

    click(&container, "#load-more");
    wait_until(|| feed_requests(&fetch, 2) == 1).await;
    type_body(&container, "불확실한 글");
    submit(&container, "#post_form");

    wait_until(|| feed_requests(&fetch, 1) == 2).await;
    wait_until(|| feed_ids(&container) == ["post_3", "post_2", "post_1"]).await;
}

// --- 정적 문서(`/about`, `/privacy-policy`, `/terms`) ---

fn texts(container: &web_sys::HtmlElement, selector: &str) -> Vec<String> {
    let nodes = container.query_selector_all(selector).unwrap();
    (0..nodes.length())
        .map(|i| nodes.item(i).unwrap().text_content().unwrap_or_default())
        .collect()
}

/// 프로필 경로(`/:handle/:tab?`)보다 정적 경로가 먼저 잡히고, 문구·링크 속성은 Rails 화면과 같다.
#[wasm_bindgen_test]
async fn about_page_renders_from_app_routes() {
    let container = render_app("/about");
    leptos::task::tick().await;
    assert_eq!(texts(&container, "h1"), vec!["Ruby-News 소개"]);
    let headings = texts(&container, "section h2");
    assert_eq!(
        headings,
        vec!["서비스 소개", "콘텐츠 제작 방식", "큐레이션 기준", "연락처"]
    );
    assert_eq!(texts(&container, "strong"), vec!["AI 보조 번역"]);
    let mastodon = container.query_selector("a[rel~=me]").unwrap().unwrap();
    assert_eq!(
        mastodon.get_attribute("href").as_deref(),
        Some("https://ruby.social/@news_kr")
    );
    assert_eq!(mastodon.get_attribute("target").as_deref(), Some("_blank"));
    assert!(mastodon.class_list().contains("min-h-11"));
    let x = container
        .query_selector("a[href=\"https://x.com/rubynewskr\"]")
        .unwrap()
        .unwrap();
    assert_eq!(
        x.get_attribute("rel").as_deref(),
        Some("noopener noreferrer")
    );
    assert!(x.class_list().contains("min-h-11"));
    assert!(
        container
            .query_selector(r#"div[lang="ko"]"#)
            .unwrap()
            .is_some()
    );
    assert!(!container.text_content().unwrap().contains("docs."));
}

#[wasm_bindgen_test]
async fn privacy_policy_page_renders_from_app_routes() {
    let container = render_app("/privacy-policy");
    leptos::task::tick().await;
    assert_eq!(texts(&container, "h1"), vec!["개인정보처리방침"]);
    assert_eq!(
        texts(&container, "header p"),
        vec!["최종 수정일: 2025년 1월 1일"]
    );
    let headings = texts(&container, "section h2");
    assert_eq!(headings.len(), 9);
    assert_eq!(headings.first().unwrap(), "1. 총칙");
    assert_eq!(headings.last().unwrap(), "9. 방침 변경");
    assert_eq!(
        texts(&container, "strong"),
        vec![
            "회원가입 시",
            "소셜 로그인(Google·Apple) 시",
            "서비스 이용 과정"
        ]
    );
    assert!(container.query_selector("a[rel~=me]").unwrap().is_some());
    assert!(!container.text_content().unwrap().contains("docs."));
}

#[wasm_bindgen_test]
async fn terms_page_renders_from_app_routes() {
    let container = render_app("/terms");
    leptos::task::tick().await;
    assert_eq!(texts(&container, "h1"), vec!["서비스 이용약관"]);
    let headings = texts(&container, "section h2");
    assert_eq!(headings.len(), 10);
    assert_eq!(headings.first().unwrap(), "제1조 (목적)");
    assert_eq!(headings.last().unwrap(), "제10조 (문의)");
    assert!(container.query_selector("a[rel~=me]").unwrap().is_some());
    assert!(!container.text_content().unwrap().contains("docs."));
}

/// `docs`만 바꾼 Swift-News 설정.
fn swift_docs_config(docs: &str) -> String {
    format!(
        r#"{{"service_name":"Swift-News","logo_url":null,"login_url":"/login","api_base":"/api/v1","docs":{docs}}}"#
    )
}

#[wasm_bindgen_test]
fn docs_about_body_uses_the_configured_service_name() {
    let container = render_with_config(&swift_docs_config("{}"), || view! { <AboutPage /> });
    let body = container.text_content().unwrap();
    assert!(body.contains("Swift-News는 전 세계"), "{body}");
    assert!(!body.contains("Ruby-News"), "{body}");
}

/// `contacts`를 생략해 기본 연락처를 쓸 때도 머리말은 다른 `docs.*` 키처럼 덮어쓴다.
#[wasm_bindgen_test]
fn docs_default_contact_prefixes_accept_overrides() {
    let config = swift_docs_config(
        r#"{"overrides":{"docs.contact.mastodon":"%{service_name} 마스토돈: ","docs.contact.x":"X 계정: "}}"#,
    );
    let container = render_with_config(&config, || view! { <AboutPage /> });
    assert_eq!(
        texts(&container, "li:has(> a)"),
        [
            "Swift-News 마스토돈: @news_kr@ruby.social",
            "X 계정: @rubynewskr"
        ]
    );
}

/// 연락처 절을 숨기면 남은 절 번호를 이어 매기고, 사라진 연락처를 가리키는 안내도 숨긴다.
#[wasm_bindgen_test]
fn docs_privacy_without_contacts_renumbers_and_drops_the_contact_note() {
    let container = render_with_config(&swift_docs_config(r#"{"contacts":[]}"#), || {
        view! { <PrivacyPolicyPage /> }
    });
    let headings = texts(&container, "section h2");
    assert_eq!(headings.len(), 8);
    assert_eq!(headings[6], "7. 이용자의 권리");
    assert_eq!(headings[7], "8. 방침 변경");
    let body = container.text_content().unwrap();
    assert!(!body.contains("아래 연락처"), "{body}");
}

/// 운영자가 문의 방법을 직접 적었으면 연락처 절이 없어도 보인다.
#[wasm_bindgen_test]
fn docs_privacy_without_contacts_keeps_an_overridden_contact_note() {
    let config = swift_docs_config(
        r#"{"contacts":[],"overrides":{"docs.privacy.s7.p2":"앱의 문의하기로 연락해 주세요."}}"#,
    );
    let container = render_with_config(&config, || view! { <PrivacyPolicyPage /> });
    let body = container.text_content().unwrap();
    assert!(body.contains("앱의 문의하기로 연락해 주세요."), "{body}");
}

/// 연락처는 http(s)·mailto만 링크로 잇고, `rel_me`여도 푸터 링크와 같은 새 탭 보호를 붙인다.
#[wasm_bindgen_test]
fn docs_contacts_link_only_allowed_schemes() {
    let config = swift_docs_config(
        r#"{"contacts":[
            {"prefix":"Mastodon: ","label":"@swift","href":"https://example.social/@swift","rel_me":true},
            {"prefix":"메일: ","label":"help@example.com","href":"mailto:help@example.com"},
            {"prefix":"오설정: ","label":"눌러 보세요","href":"javascript:alert(1)"}
        ]}"#,
    );
    let container = render_with_config(&config, || view! { <AboutPage /> });
    let attr = |selector: &str, name: &str| {
        let link = container.query_selector(selector).unwrap();
        link.unwrap_or_else(|| panic!("{selector} not found"))
            .get_attribute(name)
    };
    let mastodon = r#"a[href="https://example.social/@swift"]"#;
    assert_eq!(
        attr(mastodon, "rel").as_deref(),
        Some("me noopener noreferrer")
    );
    assert_eq!(attr(mastodon, "target").as_deref(), Some("_blank"));
    // 메일 앱을 여는 링크라 빈 새 탭을 만들지 않는다.
    assert_eq!(attr(r#"a[href^="mailto:"]"#, "target"), None);
    // 막힌 주소는 링크 없이 문구만 남긴다.
    assert!(!exists(&container, r#"a[href^="javascript:"]"#));
    assert!(texts(&container, "li").contains(&"오설정: 눌러 보세요".to_string()));
}

/// 설정으로 받는 라벨은 길이를 알 수 없어 좁은 화면에서 접히고, 터치 높이는 지킨다.
#[wasm_bindgen_test]
fn docs_contact_labels_can_wrap() {
    let container = render(|| view! { <AboutPage /> });
    let link = container.query_selector("li > a").unwrap().unwrap();
    assert!(!has_class(&link, "whitespace-nowrap"));
    assert_classes(&link, &["wrap-anywhere", "min-h-11"]);
}

/// 렌더링된 제목의 단계(h1=1 … h6=6)를 문서 순서대로.
fn heading_levels(container: &web_sys::HtmlElement) -> Vec<u32> {
    let headings = container
        .query_selector_all("h1, h2, h3, h4, h5, h6")
        .unwrap();
    (0..headings.length())
        .map(|i| {
            let element: web_sys::Element = headings.item(i).unwrap().unchecked_into();
            element.tag_name()[1..].parse().unwrap()
        })
        .collect()
}

/// h1로 시작하고, 내려갈 때 단계를 건너뛰지 않는다(W3C 제목 구조, #1200).
fn assert_heading_order(container: &web_sys::HtmlElement) {
    let levels = heading_levels(container);
    assert_eq!(
        levels.first(),
        Some(&1),
        "첫 제목이 h1이 아니다: {levels:?}"
    );
    for pair in levels.windows(2) {
        assert!(pair[1] <= pair[0] + 1, "제목 단계를 건너뛰었다: {levels:?}");
    }
}

#[wasm_bindgen_test]
async fn article_list_headings_do_not_skip_levels() {
    let _fetch = mock_fetch(&[
        (
            "/api/v1/articles",
            include_str!("../contract/articles_index.json").to_string(),
        ),
        (
            "/api/v1/sidebar",
            include_str!("../contract/sidebar.json").to_string(),
        ),
    ]);
    let container = render_app("/articles");
    wait_until(|| {
        exists(&container, "h1") && exists(&container, "aside h2") && exists(&container, "li h2")
    })
    .await;

    assert_heading_order(&container);
}

/// 1024px 미만의 태그 블록은 목록 뒤에 둔다. CSS `order`가 아니라 DOM 순서라 읽는 순서도 같다(#1328).
#[wasm_bindgen_test]
async fn article_list_puts_mobile_tags_after_the_list() {
    let _fetch = mock_fetch(&[
        (
            "/api/v1/articles",
            include_str!("../contract/articles_index.json").to_string(),
        ),
        (
            "/api/v1/sidebar",
            include_str!("../contract/sidebar.json").to_string(),
        ),
    ]);
    let container = render_app("/articles");
    wait_until(|| exists(&container, "li article") && exists(&container, "div.lg\\:hidden aside"))
        .await;

    let html = container.inner_html();
    let mobile = html.find("mt-8 lg:hidden").expect("mobile tags block");
    let last_card = html.rfind("<article").unwrap();
    assert!(last_card < mobile, "태그 블록이 목록보다 앞에 있다");
}

#[wasm_bindgen_test]
async fn article_show_links_back_to_the_list_before_the_article() {
    let (container, _fetch) =
        rendered_article_show(include_str!("../contract/article_posts.json")).await;

    let back = container
        .query_selector(r#"a[href="/articles"]"#)
        .unwrap()
        .expect("back link");
    assert_eq!(back.text_content().unwrap().trim(), "지난 글 목록으로");
    assert!(has_class(&back, "min-h-11"));
    let html = container.inner_html();
    assert!(html.find(r#"href="/articles""#).unwrap() < html.find("<article").unwrap());
}

/// 768px 미만은 좋아요·부스트·복사를 메타 정보 아래 한 줄로 묶고, 768px 이상은 묶음을 풀어 기존 배치를 유지한다.
#[wasm_bindgen_test]
async fn article_show_groups_actions_on_their_own_row_below_md() {
    let (container, _fetch) =
        rendered_article_show(include_str!("../contract/article_posts.json")).await;

    let group = container
        .query_selector("header div.basis-full.md\\:contents")
        .unwrap()
        .expect("actions row");
    assert!(has_class(&group, "flex"));
    let buttons = group.query_selector_all("button").unwrap().length();
    assert!(
        buttons >= 3,
        "좋아요·부스트·복사 버튼이 묶음 안에 없다: {buttons}"
    );
    assert!(group.query_selector("time").unwrap().is_none());
}

/// 반환한 FetchMock을 호출부가 쥐고 있어야 이후 요청도 mock으로 간다.
async fn rendered_article_show(posts: &str) -> (web_sys::HtmlElement, FetchMock) {
    let fetch = mock_fetch(&[
        (
            "/api/v1/articles/ruby-3-4-features",
            include_str!("../contract/article_show.json").to_string(),
        ),
        (
            "/api/v1/articles/ruby-3-4-features/similar",
            include_str!("../contract/article_similar.json").to_string(),
        ),
        (
            "/api/v1/articles/ruby-3-4-features/posts",
            posts.to_string(),
        ),
    ]);
    let container = render_app("/articles/ruby-3-4-features");
    wait_until(|| exists(&container, "#similar-heading") && exists(&container, "#comments h3"))
        .await;
    (container, fetch)
}

#[wasm_bindgen_test]
async fn article_show_with_comments_headings_do_not_skip_levels() {
    let (container, _fetch) =
        rendered_article_show(include_str!("../contract/article_posts.json")).await;
    wait_until(|| exists(&container, "li[data-depth] article")).await;

    assert_heading_order(&container);
}

#[wasm_bindgen_test]
async fn article_show_without_comments_headings_do_not_skip_levels() {
    let (container, _fetch) = rendered_article_show(r#"{"can_comment":false,"posts":[]}"#).await;

    assert_heading_order(&container);
}

// --- 블로그 관리(`/account/blog`) ---

const BLOG_POSTS_API: &str = "/api/v1/blog_posts";

fn blog_posts_json() -> String {
    include_str!("../contract/blog_posts.json").to_string()
}

fn blog_get_count(mock: &FetchMock) -> usize {
    logged(mock)
        .iter()
        .filter(|path| *path == BLOG_POSTS_API)
        .count()
}

/// 글자가 `label`인 첫 버튼을 찾는다.
fn button_with_text(container: &web_sys::HtmlElement, label: &str) -> web_sys::HtmlElement {
    let buttons = container.query_selector_all("button").unwrap();
    (0..buttons.length())
        .filter_map(|i| buttons.item(i))
        .map(|node| node.unchecked_into::<web_sys::HtmlElement>())
        .find(|button| button.text_content().as_deref() == Some(label))
        .unwrap_or_else(|| panic!("button {label} not found"))
}

fn page_text(container: &web_sys::HtmlElement) -> String {
    container.text_content().unwrap_or_default()
}

#[wasm_bindgen_test]
async fn blog_manage_renders_sections_from_api() {
    let _fetch = mock_fetch(&[(BLOG_POSTS_API, blog_posts_json())]);
    let container = render_app("/account/blog");
    wait_until(|| exists(&container, "h2")).await;

    assert_eq!(text(&container, "h1"), "블로그 글 관리");
    assert_eq!(
        text(&container, r#"a[href="/blog_posts/new"]"#),
        "새 블로그 글 작성"
    );
    let headings = container.query_selector_all("h2").unwrap();
    let headings: Vec<_> = (0..headings.length())
        .map(|i| headings.item(i).unwrap().text_content().unwrap_or_default())
        .collect();
    assert_eq!(headings, ["작성 중 초안", "발행됨", "휴지통"]);
    assert_eq!(
        text(&container, r#"a[href="/blog_posts/lf-draft/edit"]"#),
        "제목 없는 초안"
    );
    assert_eq!(
        text(&container, r#"a[href="/@john/blog/lf-published"]"#),
        "발행된 긴 글"
    );
    assert_eq!(
        text(&container, r#"a[href="/blog_posts/lf-published/edit"]"#),
        "수정"
    );
    assert!(page_text(&container).contains("지운 글"));
    button_with_text(&container, "복구");
    button_with_text(&container, "완전 삭제");
}

#[wasm_bindgen_test]
async fn blog_manage_shows_empty_states() {
    let _fetch = mock_fetch(&[(
        BLOG_POSTS_API,
        r#"{"drafts":[],"published":[],"trash":[]}"#.into(),
    )]);
    let container = render_app("/account/blog");
    wait_until(|| exists(&container, "h2")).await;

    let body = page_text(&container);
    for message in [
        "작성 중인 초안이 없습니다.",
        "발행한 블로그가 없습니다.",
        "휴지통이 비어 있습니다.",
    ] {
        assert!(body.contains(message), "{message}");
    }
}

#[wasm_bindgen_test]
async fn blog_manage_permanent_delete_confirms_then_refetches() {
    let fetch = mock_fetch_status(&[
        (BLOG_POSTS_API, 200, blog_posts_json()),
        (
            "/api/v1/blog_posts/lf-trashed/permanent",
            200,
            r#"{"id":"lf-trashed"}"#.into(),
        ),
    ]);
    let container = render_app("/account/blog");
    wait_until(|| exists(&container, "h2")).await;

    button_with_text(&container, "완전 삭제").click();
    leptos::task::tick().await;
    assert!(dialog_open(&container));
    let dialog = container
        .query_selector("[role=alertdialog]")
        .unwrap()
        .unwrap();
    let title_id = dialog.get_attribute("aria-labelledby").unwrap();
    assert_eq!(
        text(&container, &format!("#{title_id}")),
        "이 글을 완전히 삭제할까요? 되돌릴 수 없습니다."
    );

    click(&container, "[role=alertdialog] button[data-dialog=confirm]");
    click(&container, "[role=alertdialog] button[data-dialog=confirm]");
    wait_until(|| blog_get_count(&fetch) == 2).await;
    wait_until(|| page_text(&container).contains("글을 완전히 삭제했습니다.")).await;
    let permanent = logged(&fetch)
        .iter()
        .filter(|path| *path == "/api/v1/blog_posts/lf-trashed/permanent")
        .count();
    assert_eq!(permanent, 1);
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(
        writes(),
        ["DELETE /api/v1/blog_posts/lf-trashed/permanent "]
    );
}

#[wasm_bindgen_test]
async fn blog_manage_restore_sends_patch_and_flashes() {
    let fetch = mock_fetch_status(&[
        (BLOG_POSTS_API, 200, blog_posts_json()),
        (
            "/api/v1/blog_posts/lf-trashed/undiscard",
            200,
            r#"{"id":"lf-trashed"}"#.into(),
        ),
    ]);
    let container = render_app("/account/blog");
    wait_until(|| exists(&container, "h2")).await;

    button_with_text(&container, "복구").click();
    leptos::task::tick().await;
    assert!(!dialog_open(&container), "복구는 확인을 묻지 않는다");
    wait_until(|| blog_get_count(&fetch) == 2).await;
    wait_until(|| page_text(&container).contains("글을 복구했습니다.")).await;
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(writes(), ["PATCH /api/v1/blog_posts/lf-trashed/undiscard "]);
}

#[wasm_bindgen_test]
async fn blog_manage_waits_with_loading_status_instead_of_text() {
    let _fetch = mock_fetch_status(&[(BLOG_POSTS_API, 0, String::new())]);
    let container = render_app("/account/blog");

    wait_until(|| exists(&container, "[role=status].appear-delayed .sr-only")).await;
    assert!(
        container
            .query_selector("p[role=status]")
            .unwrap()
            .is_none(),
        "보이는 로딩 문구 대신 공용 LoadingStatus 스켈레톤을 쓴다"
    );
}

#[wasm_bindgen_test]
async fn blog_manage_failed_action_keeps_list() {
    let fetch = mock_fetch_status(&[
        (BLOG_POSTS_API, 200, blog_posts_json()),
        (
            "/api/v1/blog_posts/lf-draft",
            500,
            r#"{"error":"internal_error"}"#.into(),
        ),
    ]);
    let container = render_app("/account/blog");
    wait_until(|| exists(&container, "h2")).await;
    // 앞선 테스트의 앱은 해제되지 않는다. render_app이 떠날 때 저장 목록을 비우면 그 앱들의 목록 대기
    // (50ms 폴링)가 풀려 이 mock으로 GET을 보낼 수 있으므로, 약 1초(wait_for 한도) 기다린 뒤의 수를 기준으로 삼는다.
    wait_for(|| false).await;
    let loaded = blog_get_count(&fetch);

    // 첫 "삭제"는 초안 행이다.
    button_with_text(&container, "삭제").click();
    leptos::task::tick().await;
    assert_eq!(
        text(&container, "[role=alertdialog] h2"),
        "이 글을 삭제할까요?"
    );
    click(&container, "[role=alertdialog] button[data-dialog=confirm]");
    wait_until(|| page_text(&container).contains("글을 삭제하지 못했습니다.")).await;

    assert!(!dialog_open(&container));
    assert!(exists(&container, r#"a[href="/blog_posts/lf-draft/edit"]"#));
    assert_eq!(
        blog_get_count(&fetch),
        loaded,
        "실패한 동작은 목록을 다시 받지 않는다"
    );
    assert!(!page_text(&container).contains("글을 삭제했습니다."));
}

#[wasm_bindgen_test]
async fn blog_manage_restore_404_shows_restore_error_and_refetches() {
    let fetch = mock_fetch_status(&[
        (BLOG_POSTS_API, 200, blog_posts_json()),
        (
            "/api/v1/blog_posts/lf-trashed/undiscard",
            404,
            r#"{"error":"not_found"}"#.into(),
        ),
    ]);
    let container = render_app("/account/blog");
    wait_until(|| exists(&container, "h2")).await;

    button_with_text(&container, "복구").click();
    wait_until(|| page_text(&container).contains("글을 복구하지 못했습니다.")).await;
    wait_until(|| blog_get_count(&fetch) == 2).await;
}

#[wasm_bindgen_test]
async fn blog_manage_unauthorized_redirects_to_login() {
    let _fetch = mock_fetch_status(&[(BLOG_POSTS_API, 401, r#"{"error":"unauthorized"}"#.into())]);
    set_url("/account/blog");
    let replaced = RwSignal::new(None::<String>);
    let container = render(move || {
        provide_context(ServerNavigate(replaced));
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <AppRoutes />
            </leptos_router::components::Router>
        }
    });
    wait_until(|| replaced.get_untracked().is_some()).await;
    assert_eq!(
        replaced.get_untracked().as_deref(),
        Some("/login?return_to=%2Faccount%2Fblog")
    );
    assert!(!exists(&container, "h2"));
}

/// 셸 head에 `meta[name=spa-config]`를 넣고, 테스트가 끝나면(패닉해도) 지운다.
struct InlineConfig(web_sys::Element);

impl InlineConfig {
    fn install(json: &str) -> Self {
        let meta = document().create_element("meta").unwrap();
        meta.set_attribute("name", "spa-config").unwrap();
        meta.set_attribute("content", json).unwrap();
        document().head().unwrap().append_child(&meta).unwrap();
        Self(meta)
    }
}

impl Drop for InlineConfig {
    fn drop(&mut self) {
        self.0.remove();
    }
}

#[wasm_bindgen_test]
fn inline_config_reads_spa_config_meta() {
    assert_eq!(Config::inline(), None);
    let _meta = InlineConfig::install(
        r#"{"service_name":"Ruby-News","logo_url":null,"login_url":"/login","api_base":"/api/v1"}"#,
    );

    let config = Config::inline()
        .expect("meta가 있으면 설정을 읽는다")
        .unwrap();
    assert_eq!(config.service_name, "Ruby-News");
}

#[wasm_bindgen_test]
fn inline_config_reports_broken_meta() {
    let _meta = InlineConfig::install(r#"{"service_name":"x"}"#);

    assert!(Config::inline().unwrap().is_err());
}

const INLINE_CONFIG: &str =
    r#"{"service_name":"Ruby-News","logo_url":null,"login_url":"/login","api_base":"/api/v1"}"#;

/// `App`을 통째로 마운트한다. config.json은 mock이 응답한다.
fn mount_app() -> (web_sys::HtmlElement, FetchMock) {
    set_url("/");
    let fetch = mock_fetch(&[("/spa-assets/config.json", INLINE_CONFIG.to_string())]);
    let container: web_sys::HtmlElement = document()
        .create_element("section")
        .unwrap()
        .unchecked_into();
    document().body().unwrap().append_child(&container).unwrap();
    leptos::mount::mount_to(container.clone(), App).forget();
    (container, fetch)
}

fn requested_config_json(fetch: &FetchMock) -> bool {
    logged(fetch)
        .iter()
        .any(|path| path == "/spa-assets/config.json")
}

// 첫 진입에서 config.json을 기다리며 "로딩 중"을 그리지 않는다(#1279).
#[wasm_bindgen_test]
async fn app_renders_shell_at_once_from_inline_config() {
    let _meta = InlineConfig::install(INLINE_CONFIG);
    let (container, fetch) = mount_app();

    assert!(
        exists(&container, "main#main"),
        "설정을 기다리지 않고 셸을 바로 그린다"
    );
    leptos::task::tick().await;
    assert!(!requested_config_json(&fetch), "{:?}", logged(&fetch));
}

// meta가 없거나(trunk serve, 옛 셸) 깨졌으면 기존처럼 config.json을 받아 셸을 그린다.
#[wasm_bindgen_test]
async fn app_falls_back_to_config_json_without_inline_config() {
    let (container, fetch) = mount_app();

    assert!(
        !exists(&container, "main#main"),
        "설정을 받기 전에는 셸이 없다"
    );
    wait_until(|| exists(&container, "main#main")).await;
    assert!(requested_config_json(&fetch), "{:?}", logged(&fetch));
}

#[wasm_bindgen_test]
async fn app_falls_back_to_config_json_when_inline_config_is_broken() {
    let _meta = InlineConfig::install(r#"{"service_name":"x"}"#);
    let (container, fetch) = mount_app();

    assert!(
        !exists(&container, "main#main"),
        "설정을 받기 전에는 셸이 없다"
    );
    wait_until(|| exists(&container, "main#main")).await;
    assert!(requested_config_json(&fetch), "{:?}", logged(&fetch));
}

// 페이지 데이터를 기다리는 자리: 200ms 안에 오면 보이지 않고, 늦으면 스켈레톤을 보인다. 문구는 낭독기에만 준다(#1279).
#[wasm_bindgen_test]
fn loading_status_is_delayed_skeleton_with_screen_reader_label() {
    let container = render(|| view! { <LoadingStatus /> });

    let status = container.query_selector("[role=status]").unwrap().unwrap();
    // busy가 해제되지 않고 사라지는 영역이라 aria-busy를 두지 않는다(낭독이 미뤄질 수 있다).
    assert_eq!(status.get_attribute("aria-busy"), None);
    assert!(
        has_class(&status, "appear-delayed"),
        "{:?}",
        status.class_name()
    );
    assert_eq!(text(&container, "[role=status] .sr-only"), "로딩 중...");
    let bars = container
        .query_selector_all("[role=status] [aria-hidden=true]")
        .unwrap();
    assert!(bars.length() >= 3);
    let bar: web_sys::Element = bars.item(0).unwrap().unchecked_into();
    assert!(
        has_class(&bar, "motion-safe:animate-pulse"),
        "{:?}",
        bar.class_name()
    );
    assert!(
        !has_class(&bar, "animate-pulse"),
        "움직임 줄이기 설정에서는 깜빡이지 않는다"
    );
}

#[wasm_bindgen_test]
fn loading_status_takes_screen_specific_label() {
    let container = render(|| view! { <LoadingStatus label="불러오는 중...".to_string() /> });

    assert_eq!(text(&container, "[role=status] .sr-only"), "불러오는 중...");
}

#[wasm_bindgen_test]
async fn home_waits_with_loading_status_instead_of_text() {
    let _fetch = mock_fetch_status(&[
        ("/api/v1/home", 0, String::new()),
        ("/api/v1/sidebar", 0, String::new()),
    ]);
    let container = render_app("/");

    wait_until(|| exists(&container, "[role=status]")).await;
    assert!(exists(&container, "[role=status].appear-delayed .sr-only"));
}

#[wasm_bindgen_test]
async fn article_show_waits_with_loading_status_instead_of_text() {
    let _fetch = mock_fetch_status(&[("/api/v1/articles/ruby-3-4-features", 0, String::new())]);
    let container = render_app("/articles/ruby-3-4-features");

    wait_until(|| exists(&container, "[role=status]")).await;
    assert!(exists(&container, "[role=status].appear-delayed .sr-only"));
}

#[wasm_bindgen_test]
async fn feed_waits_with_screen_specific_loading_label() {
    let _fetch = mock_fetch_status(&[("/api/v1/feed?page=1", 0, String::new())]);
    let (container, _observer) = render_feed(FeedState::new(), false);

    wait_until(|| exists(&container, "[role=status].appear-delayed")).await;
    assert_eq!(
        text(&container, "[role=status].appear-delayed .sr-only"),
        "불러오는 중..."
    );
}

#[wasm_bindgen_test]
async fn profile_waits_with_loading_status_instead_of_text() {
    let _fetch = mock_fetch_status(&[
        ("/api/v1/users/john", 0, String::new()),
        ("/api/v1/users/john/posts?page=1", 0, String::new()),
    ]);
    let container = render_app("/@john");

    wait_until(|| exists(&container, "[role=status].appear-delayed .sr-only")).await;
    assert!(
        container
            .query_selector("p[role=status]")
            .unwrap()
            .is_none(),
        "보이는 로딩 문구 대신 스켈레톤을 쓴다"
    );
}

// 글 카드의 연결 기사 이름은 섹션 제목이 아니라 링크 카드 이름이다. 프로필 h1 바로 아래에서 h3로 건너뛰지 않는다.
#[wasm_bindgen_test]
async fn profile_post_with_linked_article_does_not_skip_heading_levels() {
    let _fetch = mock_fetch(&[
        ("/api/v1/users/john", profile_json(false)),
        (
            "/api/v1/users/john/boosts?page=1",
            include_str!("../contract/profile_boosts.json").to_string(),
        ),
    ]);
    let container = render_app("/@john/boosts");
    wait_until(|| {
        exists(&container, "h1")
            && exists(&container, "article")
            && exists(&container, "[id^=post_] a[href^='/articles/']")
    })
    .await;

    assert_heading_order(&container);
}

#[wasm_bindgen_test]
async fn post_show_linked_article_title_is_not_a_heading() {
    let _fetch = mock_fetch(&[("/api/v1/posts/abc", short_thread_json())]);
    let container = render_app("/posts/abc");
    let link = r#"a[href="/articles/ruby-3-4-features"]"#;
    wait_until(|| exists(&container, link)).await;

    let parent = container
        .query_selector(link)
        .unwrap()
        .unwrap()
        .parent_element()
        .unwrap();
    assert_eq!(parent.tag_name(), "P");
    assert!(has_class(&parent, "font-semibold"));
}

// --- 블로그 편집기(`/blog_posts/new`, `/blog_posts/:id/edit`) ---

/// 자동저장이 테스트 중에 돌지 않을 만큼 긴 주기.
const NO_AUTOSAVE: u32 = 600_000;
const EDITOR_D1: &str = "/blog_posts/d1/edit";
const SAVED_D1: &str = r#"{"id":"d1","saved_at":"12월 7일 10:00","permalink":"/@john/blog/d1"}"#;
const CREATED_N1: &str = r#"{"id":"n1","saved_at":"10:00"}"#;

/// 진짜 lexxy(CDN) 대신 `value` 프로퍼티와 분리 동작만 흉내 낸 가짜 `<lexxy-editor>`를 한 번 정의한다.
/// lexxy 1.0.4처럼 분리되면 편집기를 비우고 직전 값을 `valueBeforeDisconnect`에 남긴다.
fn define_fake_lexxy() {
    js_sys::eval(
        r#"customElements.get("lexxy-editor") ?? customElements.define("lexxy-editor", class extends HTMLElement {
            get value() { return this._reset ? "" : (this._value ?? this.getAttribute("value") ?? ""); }
            set value(v) { this._value = v; }
            connectedCallback() { this._reset = false; }
            disconnectedCallback() { this.valueBeforeDisconnect = this.value; this._reset = true; }
        })"#,
    )
    .unwrap();
}

/// 셸과 같은 경로표를 `path`에서 그린다. 돌려준 핸들이 사라지면 화면을 내려 자동저장 타이머를 멈춘다.
fn mount_routes(
    path: &str,
    interval: u32,
    setup: impl FnOnce() + 'static,
) -> (web_sys::HtmlElement, Box<dyn std::any::Any>) {
    define_fake_lexxy();
    reset_leave_saves_for_tests();
    set_url(path);
    let container: web_sys::HtmlElement = document()
        .create_element("section")
        .unwrap()
        .unchecked_into();
    document().body().unwrap().append_child(&container).unwrap();
    let config = with_test_features(Config::parse(INLINE_CONFIG).unwrap());
    let handle = leptos::mount::mount_to(container.clone(), move || {
        provide_context(Arc::new(I18n::new(Locale::Ko)));
        provide_context(Arc::new(config));
        provide_context(AutosaveInterval(interval));
        setup();
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <AppRoutes />
            </leptos_router::components::Router>
        }
    });
    (container, Box::new(handle))
}

fn render_editor(path: &str, interval: u32) -> (web_sys::HtmlElement, Box<dyn std::any::Any>) {
    mount_routes(path, interval, || {})
}

fn editor_json() -> String {
    let mut value: serde_json::Value =
        serde_json::from_str(include_str!("../contract/blog_post_editor.json")).unwrap();
    value["id"] = "d1".into();
    value["title"] = "제목".into();
    value["body"] = "<p>본문</p>".into();
    value.to_string()
}

fn lexxy(container: &web_sys::HtmlElement) -> web_sys::HtmlElement {
    container
        .query_selector("lexxy-editor")
        .unwrap()
        .expect("lexxy-editor")
        .unchecked_into()
}

fn lexxy_prop(container: &web_sys::HtmlElement) -> String {
    js_sys::Reflect::get(&lexxy(container), &"value".into())
        .unwrap()
        .as_string()
        .unwrap_or_default()
}

/// lexxy처럼 본문을 바꾸고 `lexxy:change`를 보낸다.
fn edit_body(container: &web_sys::HtmlElement, html: &str) {
    let editor = lexxy(container);
    js_sys::Reflect::set(&editor, &"value".into(), &html.into()).unwrap();
    editor
        .dispatch_event(&web_sys::Event::new("lexxy:change").unwrap())
        .unwrap();
}

fn title_input(container: &web_sys::HtmlElement) -> web_sys::Element {
    container
        .query_selector("input[type=text]")
        .unwrap()
        .expect("title input")
}

fn editor_status(container: &web_sys::HtmlElement) -> String {
    text(container, "p[aria-live]")
}

fn requests_with_prefix(prefix: &str) -> usize {
    writes().iter().filter(|w| w.starts_with(prefix)).count()
}

/// 타이머 몇 주기만큼 기다린다.
async fn pause() {
    let mut n = 0;
    wait_for(|| {
        n += 1;
        n > 20
    })
    .await;
}

/// Rails `Views::BlogPosts::Edit` + `Components::Posts::BlogEditor`와 같은 구조. 새 글은 요청을 보내지 않는다.
#[wasm_bindgen_test]
async fn blog_editor_new_renders_rails_structure() {
    let fetch = mock_fetch(&[]);
    let (container, _mounted) = render_editor("/blog_posts/new", NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;

    assert!(exists(
        &container,
        "div.max-w-4xl.mx-auto.py-8.px-4.space-y-6"
    ));
    assert_eq!(text(&container, "h1.sr-only"), "블로그 쓰기");
    assert_eq!(editor_status(&container), "자동 저장 준비됨");
    button_with_text(&container, "미리보기");
    button_with_text(&container, "발행");
    let editor = lexxy(&container);
    assert_eq!(
        editor.class_name(),
        "post-composer-editor lexxy-content w-full min-h-[520px] text-content"
    );
    assert_eq!(editor.get_attribute("toolbar").as_deref(), Some("true"));
    assert_eq!(
        editor.get_attribute("placeholder").as_deref(),
        Some("블로그 글을 작성하세요")
    );
    assert_eq!(editor.get_attribute("autocomplete").as_deref(), Some("off"));
    assert!(!editor.has_attribute("data-direct-upload-url"));
    assert!(!editor.has_attribute("data-blob-url-template"));
    assert_eq!(
        title_input(&container)
            .get_attribute("placeholder")
            .as_deref(),
        Some("제목을 입력하세요")
    );
    assert_eq!(texts(&container, ".border-t > span"), ["태그 없음", "초안"]);
    assert!(exists(&container, "a[href='/feed']"));
    assert!(!exists(&container, "form, [name], input[type=hidden]"));
    pause().await;
    assert!(logged(&fetch).is_empty(), "{:?}", logged(&fetch));
}

#[wasm_bindgen_test]
async fn blog_editor_edit_loads_post() {
    let _fetch = mock_fetch(&[("/api/v1/blog_posts/d1", editor_json())]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;

    assert_eq!(area_value(&container, "input[type=text]"), "제목");
    assert_eq!(
        lexxy(&container).get_attribute("value").as_deref(),
        Some("<p>본문</p>")
    );
}

#[wasm_bindgen_test]
async fn blog_editor_autosaves_only_when_dirty() {
    let _fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        ("PATCH /api/v1/blog_posts/d1", 200, SAVED_D1.into()),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, 20);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    pause().await;
    assert_eq!(writes(), Vec::<String>::new());

    edit_body(&container, "<p>바뀐 본문</p>");
    leptos::task::tick().await;
    assert_eq!(editor_status(&container), "저장 대기 중");
    wait_until(|| editor_status(&container) == "저장됨 12월 7일 10:00").await;
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(
        writes(),
        [r#"PATCH /api/v1/blog_posts/d1 {"post":{"title":"제목","body":"<p>바뀐 본문</p>"}}"#]
    );

    pause().await;
    assert_eq!(requests_with_prefix("PATCH "), 1);
}

#[wasm_bindgen_test]
async fn blog_editor_new_post_creates_then_updates() {
    let _fetch = mock_fetch_status(&[
        ("POST /api/v1/blog_posts", 201, CREATED_N1.into()),
        ("PATCH /api/v1/blog_posts/n1", 200, SAVED_D1.into()),
    ]);
    let (container, _mounted) = render_editor("/blog_posts/new", 20);
    wait_until(|| exists(&container, "lexxy-editor")).await;

    input_text(&title_input(&container), "새 글");
    wait_until(|| editor_status(&container) == "저장됨 10:00").await;
    wait_until(|| requests_with_prefix("POST ") == 1).await;
    assert_eq!(
        writes(),
        [r#"POST /api/v1/blog_posts {"post":{"title":"새 글","body":""}}"#]
    );

    edit_body(&container, "<p>더</p>");
    wait_until(|| requests_with_prefix("PATCH /api/v1/blog_posts/n1 ") == 1).await;
    assert_eq!(requests_with_prefix("POST "), 1);
}

/// 생성 POST가 진행 중일 때 발행하면 POST는 한 번만 나가고, 응답의 id로 발행한다.
#[wasm_bindgen_test]
async fn blog_editor_publish_waits_for_inflight_create() {
    let fetch = mock_fetch_status(&[
        ("POST /api/v1/blog_posts", 201, CREATED_N1.into()),
        (
            "PATCH /api/v1/blog_posts/n1/publish",
            200,
            r#"{"id":"n1","permalink":"/@john/blog/n1"}"#.into(),
        ),
    ]);
    hold_fetch("POST /api/v1/blog_posts");
    let (container, _mounted) = render_editor("/blog_posts/new", 20);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    input_text(&title_input(&container), "발행할 글");
    wait_until(|| logged(&fetch).iter().any(|p| p == "/api/v1/blog_posts")).await;
    // 생성 응답을 기다리는 동안 유효한 본문을 입력해 발행 PATCH가 최신 본문을 보내는지 함께 확인한다.
    edit_body(&container, "<p>발행할 본문</p>");

    let publish = button_with_text(&container, "발행");
    publish.click();
    leptos::task::tick().await;
    assert!(publish.has_attribute("disabled"));
    publish.click();
    pause().await;
    let count = |path: &str| logged(&fetch).iter().filter(|p| *p == path).count();
    assert_eq!(count("/api/v1/blog_posts"), 1);
    assert_eq!(count("/api/v1/blog_posts/n1/publish"), 0);

    release_fetch();
    wait_until(|| current_url(&window()) == "/@john/blog/n1").await;
    assert_eq!(count("/api/v1/blog_posts"), 1);
    assert_eq!(count("/api/v1/blog_posts/n1/publish"), 1);
    wait_until(|| page_text(&container).contains("글을 발행했습니다.")).await;
    // 쓰기 로그는 요청 본문을 비동기로 읽어 남기므로, 이동·flash보다 늦게 들어올 수 있다.
    let published =
        r#"PATCH /api/v1/blog_posts/n1/publish {"post":{"title":"발행할 글","body":"<p>발행할 본문</p>"}}"#
            .to_string();
    assert!(
        wait_for(|| writes().contains(&published)).await,
        "{:?}",
        writes()
    );
}

/// 편집기의 생성·발행 요청은 기본 15초 대신 프록시 상한보다 긴 안전망(180초)으로 기다린다(#1292).
/// 15초로 끊긴 요청이 서버에서 늦게 커밋되면, 그 뒤 보낸 발행 내용을 덮거나 초안을 하나 더 만든다.
#[wasm_bindgen_test]
async fn blog_editor_writes_wait_past_proxy_limit() {
    let fetch = mock_fetch_status(&[
        ("POST /api/v1/blog_posts", 201, CREATED_N1.into()),
        (
            "PATCH /api/v1/blog_posts/n1/publish",
            200,
            r#"{"id":"n1","permalink":"/@john/blog/n1"}"#.into(),
        ),
    ]);
    let (container, _mounted) = render_editor("/blog_posts/new", NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    let _spy = SpyAbortTimeout::install();
    // 발행 응답을 붙잡아 이동 뒤 상세 화면 GET(15초)이 기록에 섞이지 않게 한다.
    hold_fetch("PATCH /api/v1/blog_posts/n1/publish");
    input_text(&title_input(&container), "발행할 글");

    button_with_text(&container, "발행").click();
    wait_until(|| logged(&fetch).len() == 2).await;

    assert_eq!(
        logged(&fetch),
        ["/api/v1/blog_posts", "/api/v1/blog_posts/n1/publish"]
    );
    assert_eq!(SpyAbortTimeout::calls(), [180_000.0, 180_000.0]);
    release_fetch();
    wait_until(|| current_url(&window()) == "/@john/blog/n1").await;
}

/// 자동저장 PATCH도 같은 안전망을 쓴다(#1312 리뷰).
#[wasm_bindgen_test]
async fn blog_editor_autosave_waits_past_proxy_limit() {
    let _fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        ("PATCH /api/v1/blog_posts/d1", 200, SAVED_D1.into()),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, 20);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    let _spy = SpyAbortTimeout::install();

    edit_body(&container, "<p>바뀐 본문</p>");
    wait_until(|| requests_with_prefix("PATCH ") == 1).await;

    assert_eq!(SpyAbortTimeout::calls(), [180_000.0]);
}

/// 생성 POST가 프록시 타임아웃(502·504·524)으로 끝나면 서버가 커밋했을 수 있어 다시 보내지 않는다(#1312 리뷰).
#[wasm_bindgen_test]
async fn blog_editor_create_gateway_timeout_does_not_retry() {
    for status in [502, 504, 524] {
        let _fetch = mock_fetch_status(&[("POST /api/v1/blog_posts", status, String::new())]);
        let (container, _mounted) = render_editor("/blog_posts/new", 20);
        wait_until(|| exists(&container, "lexxy-editor")).await;

        input_text(&title_input(&container), "새 글");
        wait_until(|| editor_status(&container) == "저장 여부 확인 불가").await;
        pause().await;

        assert_eq!(requests_with_prefix("POST "), 1, "status {status}");
    }
}

const CREATE_UNCERTAIN: &str = "새 글이 저장됐는지 확인하지 못해 이 화면에서는 다시 저장할 수 없습니다. 입력한 내용을 복사해 둔 뒤 '블로그 글 관리'에서 확인해 주세요.";

/// 자동저장의 생성이 504로 불확실하게 끝난 편집기. 편집해도 "저장 대기 중"으로 바꾸지 않는다.
async fn render_uncertain_editor() -> (web_sys::HtmlElement, Box<dyn std::any::Any>, FetchMock) {
    let fetch = mock_fetch_status(&[("POST /api/v1/blog_posts", 504, String::new())]);
    let (container, mounted) = render_editor("/blog_posts/new", 20);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    input_text(&title_input(&container), "새 글");
    wait_until(|| editor_status(&container) == "저장 여부 확인 불가").await;

    input_text(&title_input(&container), "새 글 수정");
    leptos::task::tick().await;
    assert_eq!(editor_status(&container), "저장 여부 확인 불가");
    (container, mounted, fetch)
}

/// 불확실한 생성 뒤 `label` 버튼은 다시 생성하지 않고 확인 방법을 안내한다(#1312·#1315 리뷰).
async fn assert_uncertain_submit_explains(label: &str) {
    let (container, _mounted, _fetch) = render_uncertain_editor().await;
    assert!(!exists(&container, "[role=alert]"));

    button_with_text(&container, label).click();
    wait_until(|| exists(&container, "[role=alert] li")).await;
    assert_eq!(text(&container, "[role=alert] li"), CREATE_UNCERTAIN);
    wait_until(|| !button_with_text(&container, label).has_attribute("disabled")).await;
    assert!(
        wait_for(|| requests_with_prefix("POST ") == 1).await,
        "{:?}",
        writes()
    );
    assert_eq!(current_url(&window()), "/blog_posts/new");
}

#[wasm_bindgen_test]
async fn blog_editor_uncertain_create_publish_explains() {
    assert_uncertain_submit_explains("발행").await;
}

#[wasm_bindgen_test]
async fn blog_editor_uncertain_create_preview_explains() {
    assert_uncertain_submit_explains("미리보기").await;
}

/// 자동저장 전에 누른 발행·미리보기가 직접 생성하다 불확실하게 끝나도 같은 안내를 보인다.
#[wasm_bindgen_test]
async fn blog_editor_direct_create_gateway_timeout_explains() {
    for label in ["발행", "미리보기"] {
        let _fetch = mock_fetch_status(&[("POST /api/v1/blog_posts", 504, String::new())]);
        let (container, _mounted) = render_editor("/blog_posts/new", NO_AUTOSAVE);
        wait_until(|| exists(&container, "lexxy-editor")).await;
        input_text(&title_input(&container), "바로 발행");

        button_with_text(&container, label).click();
        wait_until(|| exists(&container, "[role=alert] li")).await;
        assert_eq!(
            text(&container, "[role=alert] li"),
            CREATE_UNCERTAIN,
            "{label}"
        );
        assert_eq!(editor_status(&container), "저장 여부 확인 불가", "{label}");
        // 쓰기 기록은 요청 본문을 비동기로 읽어 남기므로 안내보다 늦게 들어올 수 있다.
        assert!(
            wait_for(|| requests_with_prefix("POST ") == 1).await,
            "{label} {:?}",
            writes()
        );
    }
}

/// `AbortSignal.timeout` 호출(ms)을 기록한다. 사라질 때 원래 함수로 되돌린다.
struct SpyAbortTimeout;

impl SpyAbortTimeout {
    fn install() -> Self {
        js_sys::eval(
            "globalThis.__abortTimeouts = []; AbortSignal.__realTimeout ??= AbortSignal.timeout; \
             AbortSignal.timeout = (ms) => { globalThis.__abortTimeouts.push(ms); return AbortSignal.__realTimeout.call(AbortSignal, ms); };",
        )
        .unwrap();
        Self
    }

    fn calls() -> Vec<f64> {
        js_sys::Array::from(&js_sys::eval("globalThis.__abortTimeouts").unwrap())
            .iter()
            .filter_map(|v| v.as_f64())
            .collect()
    }
}

impl Drop for SpyAbortTimeout {
    fn drop(&mut self) {
        js_sys::eval("AbortSignal.timeout = AbortSignal.__realTimeout ?? AbortSignal.timeout;")
            .unwrap();
    }
}

#[wasm_bindgen_test]
async fn blog_editor_preview_new_post_stays_and_replaces_url() {
    let fetch = mock_fetch_status(&[("POST /api/v1/blog_posts", 201, CREATED_N1.into())]);
    let (container, _mounted) = render_editor("/blog_posts/new", NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    input_text(&title_input(&container), "미리 볼 글");

    button_with_text(&container, "미리보기").click();
    wait_until(|| current_url(&window()) == "/blog_posts/n1/edit").await;

    assert_eq!(
        logged(&fetch)
            .iter()
            .filter(|p| *p == "/api/v1/blog_posts")
            .count(),
        1
    );
    assert!(exists(&container, "lexxy-editor"));
    assert_eq!(area_value(&container, "input[type=text]"), "미리 볼 글");
    wait_until(|| editor_status(&container) == "저장됨 10:00").await;
    assert!(!button_with_text(&container, "미리보기").has_attribute("disabled"));
}

#[wasm_bindgen_test]
async fn blog_editor_preview_saved_post_navigates_with_updated() {
    let _fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        ("PATCH /api/v1/blog_posts/d1", 200, SAVED_D1.into()),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;

    button_with_text(&container, "미리보기").click();
    wait_until(|| current_url(&window()) == "/@john/blog/d1").await;

    wait_until(|| page_text(&container).contains("글을 수정했습니다.")).await;
    wait_until(|| requests_with_prefix("PATCH ") == 1).await;
    assert_eq!(
        writes(),
        [r#"PATCH /api/v1/blog_posts/d1 {"post":{"title":"제목","body":"<p>본문</p>"}}"#]
    );
}

#[wasm_bindgen_test]
async fn blog_editor_publish_validation_errors_stay() {
    let _fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        (
            "PATCH /api/v1/blog_posts/d1/publish",
            422,
            r#"{"error":"validation_failed","messages":["제목을 입력하세요"],"fields":{}}"#.into(),
        ),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    input_text(&title_input(&container), "");
    edit_body(&container, "<p>유지</p>");

    button_with_text(&container, "발행").click();
    wait_until(|| exists(&container, "[role=alert] li")).await;

    let alert = container.query_selector("[role=alert]").unwrap().unwrap();
    assert_eq!(
        alert.class_name(),
        "rounded-lg border border-danger-solid/20 bg-danger-solid/10 p-4 text-sm text-danger-text"
    );
    assert_eq!(text(&container, "[role=alert] li"), "제목을 입력하세요");
    assert_eq!(current_url(&window()), EDITOR_D1);
    assert_eq!(area_value(&container, "input[type=text]"), "");
    assert_eq!(lexxy_prop(&container), "<p>유지</p>");
    assert!(!button_with_text(&container, "발행").has_attribute("disabled"));
}

#[wasm_bindgen_test]
async fn blog_editor_draft_key_loads_body_dirty() {
    let _fetch = mock_fetch_status(&[
        (
            "GET /api/v1/blog_drafts/k",
            200,
            r#"{"body":"<p>넘긴 글</p>"}"#.into(),
        ),
        ("POST /api/v1/blog_posts", 0, String::new()),
    ]);
    let (container, _mounted) = render_editor("/blog_posts/new?draft_key=k", NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;

    assert_eq!(
        lexxy(&container).get_attribute("value").as_deref(),
        Some("<p>넘긴 글</p>")
    );
    // 저장 대기를 거치지 않고 곧바로 첫 저장에 들어간다.
    wait_until(|| editor_status(&container) == "저장 중").await;
}

/// 피드에서 넘긴 본문은 자동저장 주기(10분)를 기다리지 않고 곧바로 초안으로 저장한다.
#[wasm_bindgen_test]
async fn blog_editor_draft_key_saves_immediately() {
    let _fetch = mock_fetch_status(&[
        (
            "GET /api/v1/blog_drafts/k",
            200,
            r#"{"body":"<p>넘긴 글</p>"}"#.into(),
        ),
        ("POST /api/v1/blog_posts", 201, CREATED_N1.into()),
    ]);
    let (container, _mounted) = render_editor("/blog_posts/new?draft_key=k", NO_AUTOSAVE);
    // 상태 줄은 보관본을 불러온 뒤에야 그려진다(`editor_status`는 없으면 패닉한다).
    wait_until(|| exists(&container, "lexxy-editor")).await;

    wait_until(|| editor_status(&container) == "저장됨 10:00").await;
    assert_eq!(current_url(&window()), "/blog_posts/n1/edit");
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(
        writes(),
        [r#"POST /api/v1/blog_posts {"post":{"title":"","body":"<p>넘긴 글</p>"}}"#]
    );
}

/// 새 글 미리보기가 네트워크·서버 오류로 실패하면 발행과 같은 실패 문구를 오류 상자에 보인다.
#[wasm_bindgen_test]
async fn blog_editor_preview_failure_shows_error() {
    let _fetch = mock_fetch_status(&[("POST /api/v1/blog_posts", 503, r#"{"error":"x"}"#.into())]);
    let (container, _mounted) = render_editor("/blog_posts/new", NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    input_text(&title_input(&container), "미리 볼 글");

    button_with_text(&container, "미리보기").click();
    wait_until(|| exists(&container, "[role=alert] li")).await;

    assert_eq!(
        text(&container, "[role=alert] li"),
        "글을 등록하지 못했습니다. 잠시 후 다시 시도해 주세요."
    );
    assert_eq!(current_url(&window()), "/blog_posts/new");
    assert_eq!(area_value(&container, "input[type=text]"), "미리 볼 글");
    assert!(!button_with_text(&container, "미리보기").has_attribute("disabled"));
}

#[wasm_bindgen_test]
async fn blog_editor_expired_draft_key_shows_notice() {
    let _fetch = mock_fetch(&[]);
    let (container, _mounted) = render_editor("/blog_posts/new?draft_key=gone", NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    leptos::task::tick().await;

    assert!(
        page_text(&container).contains("이어받을 초안이 남아 있지 않아 빈 편집기로 열었습니다.")
    );
    assert_eq!(editor_status(&container), "자동 저장 준비됨");
    assert_eq!(
        lexxy(&container).get_attribute("value").as_deref(),
        Some("")
    );
}

static LEXXY_LOADS: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);

fn counting_lexxy_load() -> js_sys::Promise {
    LEXXY_LOADS.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
    js_sys::Promise::resolve(&wasm_bindgen::JsValue::UNDEFINED)
}

fn render_lexxy(loader: LexxyLoader) -> web_sys::HtmlElement {
    render(move || {
        provide_context(loader);
        view! {
            <LexxyEditor
                initial_value=String::new()
                placeholder=String::new()
                node_ref=NodeRef::new()
                on_change=Callback::new(|_| ())
            />
        }
    })
}

/// lexxy는 앱 수명 동안 한 번만 불러오고, 이미 정의돼 있으면 불러오지 않는다.
#[wasm_bindgen_test]
fn blog_editor_loads_lexxy_once() {
    define_fake_lexxy();
    reset_lexxy_loader_for_tests();
    LEXXY_LOADS.store(0, std::sync::atomic::Ordering::SeqCst);
    let undefined = LexxyLoader {
        defined: || false,
        load: counting_lexxy_load,
    };
    render_lexxy(undefined);
    render_lexxy(undefined);
    assert_eq!(LEXXY_LOADS.load(std::sync::atomic::Ordering::SeqCst), 1);

    reset_lexxy_loader_for_tests();
    LEXXY_LOADS.store(0, std::sync::atomic::Ordering::SeqCst);
    render_lexxy(LexxyLoader {
        load: counting_lexxy_load,
        ..LexxyLoader::default()
    });
    assert_eq!(LEXXY_LOADS.load(std::sync::atomic::Ordering::SeqCst), 0);
    reset_lexxy_loader_for_tests();
}

/// 피드의 "블로그 쓰기"는 전체 페이지 이동 없이 편집기로 간다.
#[wasm_bindgen_test]
async fn blog_editor_reached_by_spa_navigation() {
    let _observer = StubObserver::install();
    let _fetch = mock_fetch_status(&[
        ("/api/v1/feed?page=1", 200, composer_feed_json(&[1])),
        ("/api/v1/blog_drafts", 201, r#"{"draft_key":"abcd"}"#.into()),
        (
            "/api/v1/blog_drafts/abcd",
            200,
            r#"{"body":"<p>블로그로</p>"}"#.into(),
        ),
    ]);
    let navigated = RwSignal::new(None::<String>);
    let (container, _mounted) = mount_routes("/feed", NO_AUTOSAVE, move || {
        provide_context(ServerNavigate(navigated));
    });
    wait_until(|| exists(&container, "#post_1")).await;
    type_body(&container, "블로그로");

    click(&container, "#post_blog");
    wait_until(|| current_url(&window()) == "/blog_posts/new?draft_key=abcd").await;
    wait_until(|| exists(&container, "lexxy-editor")).await;

    assert_eq!(navigated.get_untracked(), None);
    assert_eq!(
        lexxy(&container).get_attribute("value").as_deref(),
        Some("<p>블로그로</p>")
    );
}

#[wasm_bindgen_test]
async fn blog_editor_rejects_file_uploads() {
    let _fetch = mock_fetch(&[]);
    let (container, _mounted) = render_editor("/blog_posts/new", NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;

    let prevented = js_sys::Function::new_with_args(
        "el",
        r#"const event = new CustomEvent("lexxy:file-accept", { cancelable: true, detail: { file: null } });
        el.dispatchEvent(event);
        return event.defaultPrevented;"#,
    )
    .call1(&wasm_bindgen::JsValue::NULL, &lexxy(&container))
    .unwrap();
    assert_eq!(prevented.as_bool(), Some(true));
}

/// 일시 실패(503)는 "저장 실패"를 보이고 다음 주기에 재시도한다.
/// 영구 실패(401)는 로그인으로 보내지 않고 "저장 실패"를 보이며 다음 편집 전까지 자동 재시도를 멈춘다.
#[wasm_bindgen_test]
async fn blog_editor_autosave_failure_shows_failed_and_retries() {
    for (status, retries) in [(503, true), (401, false)] {
        let _fetch = mock_fetch_status(&[
            ("GET /api/v1/blog_posts/d1", 200, editor_json()),
            (
                "PATCH /api/v1/blog_posts/d1",
                status,
                r#"{"error":"x"}"#.into(),
            ),
        ]);
        let navigated = RwSignal::new(None::<String>);
        let (container, mounted) = mount_routes(EDITOR_D1, 20, move || {
            provide_context(ServerNavigate(navigated));
        });
        wait_until(|| exists(&container, "lexxy-editor")).await;

        edit_body(&container, "<p>실패할 본문</p>");
        wait_until(|| editor_status(&container) == "저장 실패").await;
        if retries {
            wait_until(|| requests_with_prefix("PATCH /api/v1/blog_posts/d1 ") >= 2).await;
        } else {
            pause().await;
            assert_eq!(requests_with_prefix("PATCH /api/v1/blog_posts/d1 "), 1);
        }

        assert_eq!(navigated.get_untracked(), None, "{status}");
        assert_eq!(current_url(&window()), EDITOR_D1, "{status}");
        drop(mounted);
    }
}

// 화면 이동 뒤 포커스를 받는 자리(`main`, 목록·검색 제목)는 조작 대상이 아니라 낭독기 위치만 옮긴다.
// 키보드 이동 직후 :focus-visible이 되어 브라우저 기본 포커스 링이 영역 전체에 그려지지 않게 한다.
#[wasm_bindgen_test]
async fn main_focus_target_does_not_draw_a_focus_ring() {
    let _meta = InlineConfig::install(INLINE_CONFIG);
    let (container, _fetch) = mount_app();
    let main = container.query_selector("main#main").unwrap().unwrap();
    assert!(
        has_class(&main, "focus:outline-none"),
        "{}",
        main.class_name()
    );
}

#[wasm_bindgen_test]
async fn article_list_and_search_headings_do_not_draw_a_focus_ring() {
    let _fetch = mock_fetch(&[
        (
            "/api/v1/articles",
            include_str!("../contract/articles_index.json").to_string(),
        ),
        (
            "/api/v1/articles/search?q=rails&page=1",
            search_json(true, 1, 1, 1, &[]),
        ),
        (
            "/api/v1/sidebar",
            include_str!("../contract/sidebar.json").to_string(),
        ),
    ]);
    for path in ["/articles", "/articles?search=rails"] {
        let container = render_app(path);
        wait_until(|| exists(&container, "h1#list-heading")).await;
        let heading = container
            .query_selector("h1#list-heading")
            .unwrap()
            .unwrap();
        assert!(
            has_class(&heading, "focus:outline-none"),
            "{path}: {}",
            heading.class_name()
        );
    }
}

// --- 로그인(`/login`) ---

const OAUTH_META: &str = r#"[{"provider":"google_oauth2","url":"/auth/google_oauth2"},{"provider":"github","url":"/auth/github"}]"#;
const LOGIN_ROUTE: &str = "POST /api/v1/auth/login";
const LOGIN_FORM: &str = "form#login_form";

/// 셸 head에 넣은 meta. 테스트가 끝나면 지운다.
struct HeadMeta(Vec<web_sys::Element>);

impl HeadMeta {
    fn install(pairs: &[(&str, &str)]) -> Self {
        Self(
            pairs
                .iter()
                .map(|(name, content)| {
                    let meta = document().create_element("meta").unwrap();
                    meta.set_attribute("name", name).unwrap();
                    meta.set_attribute("content", content).unwrap();
                    document().head().unwrap().append_child(&meta).unwrap();
                    meta
                })
                .collect(),
        )
    }

    /// 로그인 셸이 내리는 CSRF meta와 OAuth provider meta.
    fn login_shell(oauth: &str) -> Self {
        Self::install(&[
            ("csrf-param", "authenticity_token"),
            ("csrf-token", "token-123"),
            ("spa-oauth", oauth),
        ])
    }
}

impl Drop for HeadMeta {
    fn drop(&mut self) {
        self.0.iter().for_each(|meta| meta.remove());
    }
}

/// 셸처럼 Flash 옆에 경로표를 그리고, 서버 화면 이동은 `ServerNavigate` 신호로 받는다.
fn render_login(path: &str) -> (web_sys::HtmlElement, RwSignal<Option<String>>) {
    set_url(path);
    let navigated = RwSignal::new(None::<String>);
    let container = render(move || {
        provide_context(ServerNavigate(navigated));
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <AppRoutes />
            </leptos_router::components::Router>
        }
    });
    (container, navigated)
}

fn input_value(container: &web_sys::HtmlElement, selector: &str) -> String {
    container
        .query_selector(selector)
        .unwrap()
        .unwrap_or_else(|| panic!("{selector} not found"))
        .unchecked_into::<web_sys::HtmlInputElement>()
        .value()
}

fn fill_input(container: &web_sys::HtmlElement, selector: &str, value: &str) {
    let input = container.query_selector(selector).unwrap().unwrap();
    js_sys::Reflect::set(&input, &"value".into(), &value.into()).unwrap();
    input
        .dispatch_event(&web_sys::Event::new("input").unwrap())
        .unwrap();
}

fn submit_login(container: &web_sys::HtmlElement) {
    fill_input(container, "#user_email", "john@example.com");
    fill_input(container, "#user_password", "secret");
    submit(container, LOGIN_FORM);
}

async fn rejected_login(status: u16, body: &str) -> (web_sys::HtmlElement, FetchMock, HeadMeta) {
    let meta = HeadMeta::login_shell(OAUTH_META);
    let fetch = mock_fetch_status(&[(LOGIN_ROUTE, status, body.to_string())]);
    let (container, _navigated) = render_login("/login");
    wait_until(|| exists(&container, LOGIN_FORM)).await;
    submit_login(&container);
    wait_until(|| exists(&container, "[role=alert]")).await;
    (container, fetch, meta)
}

/// Rails `Views::Sessions::New`: 제목 → OAuth 버튼 줄 → 이메일·비밀번호 → 로그인·회원가입·비밀번호 찾기.
#[wasm_bindgen_test]
async fn login_page_renders_form_and_oauth_buttons() {
    let _meta = HeadMeta::login_shell(OAUTH_META);
    let container = render_app("/login");
    wait_until(|| exists(&container, LOGIN_FORM)).await;

    assert_eq!(text(&container, "h1"), "로그인");
    let email = container.query_selector("#user_email").unwrap().unwrap();
    assert_eq!(email.get_attribute("type").as_deref(), Some("email"));
    assert_eq!(email.get_attribute("name").as_deref(), Some("user[email]"));
    assert_eq!(
        email.get_attribute("autocomplete").as_deref(),
        Some("username")
    );
    assert!(email.has_attribute("required"));
    assert!(email.has_attribute("autofocus"));
    let password = container.query_selector("#user_password").unwrap().unwrap();
    assert_eq!(password.get_attribute("type").as_deref(), Some("password"));
    assert_eq!(
        password.get_attribute("autocomplete").as_deref(),
        Some("current-password")
    );
    assert_eq!(password.get_attribute("maxlength").as_deref(), Some("72"));
    assert!(password.has_attribute("required"));
    assert_eq!(text(&container, r#"label[for="user_email"]"#), "이메일");

    let oauth = container
        .query_selector_all(r#"form[method="post"][action]"#)
        .unwrap();
    let forms: Vec<(String, String, String)> = (0..oauth.length())
        .map(|i| {
            let form: web_sys::Element = oauth.item(i).unwrap().unchecked_into();
            let token = form
                .query_selector(r#"input[type="hidden"][name="authenticity_token"]"#)
                .unwrap()
                .expect("csrf input");
            (
                form.get_attribute("action").unwrap(),
                token.get_attribute("value").unwrap(),
                form.text_content().unwrap(),
            )
        })
        .collect();
    assert_eq!(
        forms,
        [
            (
                "/auth/google_oauth2".to_string(),
                "token-123".to_string(),
                "Google로 계속하기".to_string()
            ),
            (
                "/auth/github".to_string(),
                "token-123".to_string(),
                "GitHub로 계속하기".to_string()
            ),
        ]
    );

    for (href, label) in [
        ("/account/signup", "회원 가입"),
        ("/passwords/new", "비밀번호를 잊으셨나요?"),
    ] {
        let selector = format!(r#"a[href="{href}"][rel="external"]"#);
        assert_eq!(text(&container, &selector), label, "{href}");
    }
    assert_eq!(
        text(&container, &format!("{LOGIN_FORM} button[type=submit]")),
        "로그인"
    );
    assert!(!exists(&container, r#"a[href="/confirmation/new"]"#));
}

/// meta가 없거나 깨지면 OAuth 버튼 줄은 비고 로그인 폼은 그대로다.
#[wasm_bindgen_test]
async fn login_page_without_valid_oauth_meta_renders_no_oauth_forms() {
    for oauth in ["not json", "[]"] {
        let _meta = HeadMeta::login_shell(oauth);
        let container = render_app("/login");
        wait_until(|| exists(&container, LOGIN_FORM)).await;
        assert!(!exists(&container, "form[action]"), "{oauth}");
    }
    let container = render_app("/login");
    wait_until(|| exists(&container, LOGIN_FORM)).await;
    assert!(!exists(&container, "form[action]"));
}

#[wasm_bindgen_test]
async fn login_page_prefills_email_from_query() {
    let container = render_app("/login?email=a%40b.c");
    wait_until(|| exists(&container, LOGIN_FORM)).await;
    assert_eq!(input_value(&container, "#user_email"), "a@b.c");
}

#[wasm_bindgen_test]
async fn login_success_navigates_to_redirect_to() {
    let _meta = HeadMeta::login_shell(OAUTH_META);
    let body = include_str!("../contract/auth_login_session.json")
        .replace(r#""redirect_to": "/""#, r#""redirect_to": "/feed""#);
    let _fetch = mock_fetch_status(&[(LOGIN_ROUTE, 200, body)]);
    let (container, navigated) = render_login("/login");
    wait_until(|| exists(&container, LOGIN_FORM)).await;

    submit_login(&container);
    wait_until(|| navigated.get_untracked().is_some()).await;
    assert_eq!(navigated.get_untracked().as_deref(), Some("/feed"));
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(
        writes(),
        [format!(
            r#"{LOGIN_ROUTE} {{"session_only":true,"user":{{"email":"john@example.com","password":"secret"}}}}"#
        )]
    );
}

/// 실패 문구는 main 상단 알림(Rails flash alert 자리)에 하나만 뜨고 입력값은 남는다.
#[wasm_bindgen_test]
async fn login_invalid_shows_alert() {
    let (container, _fetch, _meta) =
        rejected_login(401, r#"{"error":"unauthorized","reason":"invalid"}"#).await;

    assert_eq!(
        text(&container, "[role=alert]"),
        "이메일 또는 비밀번호가 올바르지 않습니다."
    );
    assert_eq!(input_value(&container, "#user_email"), "john@example.com");
    assert!(!exists(&container, r#"a[href="/confirmation/new"]"#));

    // 다시 실패해도 알림이 쌓이지 않는다.
    submit(&container, LOGIN_FORM);
    wait_until(|| writes().len() == 2).await;
    leptos::task::tick().await;
    leptos::task::tick().await;
    assert_eq!(
        container
            .query_selector_all("[role=alert]")
            .unwrap()
            .length(),
        1
    );
}

#[wasm_bindgen_test]
async fn login_unconfirmed_shows_resend_link() {
    let (container, _fetch, _meta) =
        rejected_login(401, r#"{"error":"unauthorized","reason":"unconfirmed"}"#).await;

    assert_eq!(
        text(&container, "[role=alert]"),
        "이메일 주소 확인이 필요합니다. 확인 메일을 확인해 주세요."
    );
    assert_eq!(
        text(&container, r#"a[href="/confirmation/new"][rel="external"]"#),
        "인증 메일을 다시 받으시겠어요?"
    );
}

#[wasm_bindgen_test]
async fn login_rate_limited_shows_server_message() {
    let (container, _fetch, _meta) =
        rejected_login(429, r#"{"error":"rate_limited","message":"잠시 후"}"#).await;
    assert_eq!(text(&container, "[role=alert]"), "잠시 후");
}

#[wasm_bindgen_test]
async fn login_submit_disables_button_while_pending() {
    let _meta = HeadMeta::login_shell(OAUTH_META);
    let _fetch = mock_fetch_status(&[(
        LOGIN_ROUTE,
        401,
        r#"{"error":"unauthorized","reason":"invalid"}"#.to_string(),
    )]);
    hold_fetch(LOGIN_ROUTE);
    let (container, _navigated) = render_login("/login");
    wait_until(|| exists(&container, LOGIN_FORM)).await;
    let button = format!("{LOGIN_FORM} button[type=submit]");

    submit_login(&container);
    wait_until(|| {
        container
            .query_selector(&button)
            .unwrap()
            .unwrap()
            .has_attribute("disabled")
    })
    .await;
    // 비활성 버튼을 건너뛴 제출(Enter 키 등)도 두 번째 요청을 보내지 않는다.
    let form = container.query_selector(LOGIN_FORM).unwrap().unwrap();
    js_sys::Function::new_with_args(
        "form",
        r#"form.dispatchEvent(new Event("submit", { bubbles: true, cancelable: true }))"#,
    )
    .call1(&wasm_bindgen::JsValue::NULL, &form)
    .unwrap();
    wait_until(|| !writes().is_empty()).await;
    leptos::task::tick().await;
    assert_eq!(writes().len(), 1);

    release_fetch();
    wait_until(|| exists(&container, "[role=alert]")).await;
    assert!(
        !container
            .query_selector(&button)
            .unwrap()
            .unwrap()
            .has_attribute("disabled")
    );
}

// --- 비밀번호 재설정·확인 메일(`/passwords/new`, `/passwords/edit`, `/confirmation/new`) ---

const PASSWORD_ROUTE: &str = "/api/v1/auth/password";
const CONFIRMATION_ROUTE: &str = "/api/v1/auth/confirmation";
const REDIRECT_LOGIN: &str = r#"{"redirect_to":"/login"}"#;
const REDIRECT_HOME: &str = r#"{"redirect_to":"/"}"#;

/// Rails `Views::Passwords::New`: 제목 → 이메일(쿼리로 미리 채움) → 제출.
#[wasm_bindgen_test]
async fn recovery_password_new_renders_and_prefills_email() {
    let (container, _navigated) = render_login("/passwords/new?email=a%40b.c");
    wait_until(|| exists(&container, "#password_new_form")).await;

    assert_eq!(text(&container, "h1"), "비밀번호를 잊으셨나요?");
    assert_eq!(input_value(&container, "#user_email"), "a@b.c");
    let email = container.query_selector("#user_email").unwrap().unwrap();
    assert_eq!(email.get_attribute("type").as_deref(), Some("email"));
    assert_eq!(
        email.get_attribute("autocomplete").as_deref(),
        Some("username")
    );
    assert!(email.has_attribute("required"));
    assert_eq!(text(&container, r#"label[for="user_email"]"#), "이메일");
    assert_eq!(
        text(&container, "#password_new_form button[type=submit]").trim(),
        "재설정 메일 보내기"
    );
    assert!(!exists(&container, "#error_explanation"));
}

#[wasm_bindgen_test]
async fn recovery_password_new_submits_and_navigates() {
    let _fetch = mock_fetch_status(&[(
        &format!("POST {PASSWORD_ROUTE}"),
        200,
        REDIRECT_LOGIN.to_string(),
    )]);
    let (container, navigated) = render_login("/passwords/new?email=a%40b.c");
    wait_until(|| exists(&container, "#password_new_form")).await;

    submit(&container, "#password_new_form");
    wait_until(|| navigated.get_untracked().is_some()).await;
    assert_eq!(navigated.get_untracked().as_deref(), Some("/login"));
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(
        writes(),
        [format!(
            r#"POST {PASSWORD_ROUTE} {{"user":{{"email":"a@b.c"}}}}"#
        )]
    );
}

/// Rails `Views::Passwords::Edit`: 토큰은 쿼리에서 읽어 본문에 싣는다. 성공하면 서버가 정한 곳(`/`)으로 간다.
#[wasm_bindgen_test]
async fn recovery_password_edit_sends_token_from_query() {
    let _fetch = mock_fetch_status(&[(
        &format!("PUT {PASSWORD_ROUTE}"),
        200,
        REDIRECT_HOME.to_string(),
    )]);
    let (container, navigated) = render_login("/passwords/edit?reset_password_token=tok");
    wait_until(|| exists(&container, "#password_edit_form")).await;

    assert_eq!(text(&container, "h1"), "새 비밀번호 설정");
    for id in ["#user_password", "#user_password_confirmation"] {
        let input = container.query_selector(id).unwrap().unwrap();
        assert_eq!(input.get_attribute("type").as_deref(), Some("password"));
        assert_eq!(
            input.get_attribute("autocomplete").as_deref(),
            Some("new-password")
        );
        assert_eq!(input.get_attribute("maxlength").as_deref(), Some("72"));
        assert!(input.has_attribute("required"), "{id}");
    }
    fill_input(&container, "#user_password", "new-secret");
    fill_input(&container, "#user_password_confirmation", "new-secret");
    submit(&container, "#password_edit_form");
    wait_until(|| navigated.get_untracked().is_some()).await;
    assert_eq!(navigated.get_untracked().as_deref(), Some("/"));
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(
        writes(),
        [format!(
            r#"PUT {PASSWORD_ROUTE} {{"user":{{"password":"new-secret","password_confirmation":"new-secret","reset_password_token":"tok"}}}}"#
        )]
    );
}

#[wasm_bindgen_test]
async fn recovery_password_edit_shows_invalid_token_summary() {
    let _fetch = mock_fetch_status(&[(
        &format!("PUT {PASSWORD_ROUTE}"),
        422,
        r#"{"error":"validation_failed","messages":["토큰이 잘못됨"],"fields":{"reset_password_token":["잘못됨"]}}"#
            .to_string(),
    )]);
    let (container, navigated) = render_login("/passwords/edit?reset_password_token=bad");
    wait_until(|| exists(&container, "#password_edit_form")).await;

    fill_input(&container, "#user_password", "new-secret");
    fill_input(&container, "#user_password_confirmation", "new-secret");
    submit(&container, "#password_edit_form");
    wait_until(|| exists(&container, "#error_explanation")).await;

    assert_eq!(
        text(&container, "#error_explanation h2"),
        "1건의 오류가 있습니다"
    );
    assert_eq!(
        texts(&container, "#error_explanation li"),
        ["토큰이 잘못됨"]
    );
    assert_eq!(input_value(&container, "#user_password"), "new-secret");
    assert!(navigated.get_untracked().is_none());
}

#[wasm_bindgen_test]
async fn recovery_confirmation_new_submits() {
    let _fetch = mock_fetch_status(&[(
        &format!("POST {CONFIRMATION_ROUTE}"),
        200,
        REDIRECT_HOME.to_string(),
    )]);
    let (container, navigated) = render_login("/confirmation/new");
    wait_until(|| exists(&container, "#confirmation_new_form")).await;

    assert_eq!(text(&container, "h1"), "이메일 확인");
    assert_eq!(
        text(&container, "#confirmation_new_form button[type=submit]").trim(),
        "확인 메일 재발송"
    );
    let email = container.query_selector("#user_email").unwrap().unwrap();
    assert!(!email.has_attribute("aria-invalid"));
    assert!(!email.class_name().contains("border-danger-text"));
    fill_input(&container, "#user_email", "a@b.c");
    submit(&container, "#confirmation_new_form");
    wait_until(|| navigated.get_untracked().is_some()).await;
    assert_eq!(navigated.get_untracked().as_deref(), Some("/"));
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(
        writes(),
        [format!(
            r#"POST {CONFIRMATION_ROUTE} {{"user":{{"email":"a@b.c"}}}}"#
        )]
    );
}

#[wasm_bindgen_test]
async fn recovery_confirmation_new_shows_rate_limit_and_field_errors() {
    {
        let _fetch = mock_fetch_status(&[(
            &format!("POST {CONFIRMATION_ROUTE}"),
            429,
            r#"{"error":"rate_limited","message":"잠시 후"}"#.to_string(),
        )]);
        let (container, navigated) = render_login("/confirmation/new");
        wait_until(|| exists(&container, "#confirmation_new_form")).await;
        fill_input(&container, "#user_email", "a@b.c");
        submit(&container, "#confirmation_new_form");
        wait_until(|| exists(&container, "[role=alert]")).await;
        assert_eq!(text(&container, "[role=alert]"), "잠시 후");
        assert!(navigated.get_untracked().is_none());
        assert_eq!(input_value(&container, "#user_email"), "a@b.c");
    }
    // 서버 오류는 `forms.failed` 알림.
    {
        let _fetch =
            mock_fetch_status(&[(&format!("POST {CONFIRMATION_ROUTE}"), 500, "{}".to_string())]);
        let (container, _navigated) = render_login("/confirmation/new");
        wait_until(|| exists(&container, "#confirmation_new_form")).await;
        fill_input(&container, "#user_email", "a@b.c");
        submit(&container, "#confirmation_new_form");
        wait_until(|| exists(&container, "[role=alert]")).await;
        assert_eq!(
            text(&container, "[role=alert]"),
            "요청을 처리하지 못했습니다. 잠시 후 다시 시도해 주세요."
        );
    }
    // 이메일 필드 오류는 요약과 입력 아래에 함께 보인다.
    let _fetch = mock_fetch_status(&[(
        &format!("POST {CONFIRMATION_ROUTE}"),
        422,
        r#"{"error":"validation_failed","messages":["이메일 은(는) 올바르지 않습니다"],"fields":{"email":["은(는) 올바르지 않습니다"]}}"#
            .to_string(),
    )]);
    let (container, _navigated) = render_login("/confirmation/new");
    wait_until(|| exists(&container, "#confirmation_new_form")).await;
    fill_input(&container, "#user_email", "a@b.c");
    submit(&container, "#confirmation_new_form");
    wait_until(|| exists(&container, "#error_explanation")).await;
    assert_eq!(
        texts(&container, "#confirmation_new_form p.text-danger-text"),
        ["은(는) 올바르지 않습니다"]
    );
    // 오류가 있는 입력은 오류 테두리와 aria-invalid를 갖는다(Rails `input_classes`가 오류 때 클래스를 바꿨다).
    let email = container.query_selector("#user_email").unwrap().unwrap();
    assert!(email.class_name().contains("border-danger-text"));
    assert_eq!(email.get_attribute("aria-invalid").as_deref(), Some("true"));
}

#[wasm_bindgen_test]
async fn recovery_submit_disables_button_while_pending() {
    let _fetch = mock_fetch_status(&[(
        &format!("POST {PASSWORD_ROUTE}"),
        200,
        REDIRECT_LOGIN.to_string(),
    )]);
    hold_fetch(&format!("POST {PASSWORD_ROUTE}"));
    let (container, navigated) = render_login("/passwords/new?email=a%40b.c");
    wait_until(|| exists(&container, "#password_new_form")).await;
    let button = "#password_new_form button[type=submit]";

    submit(&container, "#password_new_form");
    wait_until(|| {
        container
            .query_selector(button)
            .unwrap()
            .unwrap()
            .has_attribute("disabled")
    })
    .await;
    // 비활성 버튼을 건너뛴 제출(Enter 키 등)도 두 번째 요청을 보내지 않는다.
    let form = container
        .query_selector("#password_new_form")
        .unwrap()
        .unwrap();
    js_sys::Function::new_with_args(
        "form",
        r#"form.dispatchEvent(new Event("submit", { bubbles: true, cancelable: true }))"#,
    )
    .call1(&wasm_bindgen::JsValue::NULL, &form)
    .unwrap();
    wait_until(|| !writes().is_empty()).await;
    leptos::task::tick().await;
    assert_eq!(writes().len(), 1);

    release_fetch();
    wait_until(|| navigated.get_untracked().is_some()).await;
}

// --- OAuth 가입 마무리(`/account/oauth-signup`) ---

const OAUTH_SIGNUP_ROUTE: &str = "/api/v1/auth/oauth_signup";
const OAUTH_SIGNUP_FORM: &str = "#oauth_signup_form";

fn oauth_signup_info() -> String {
    include_str!("../contract/oauth_signup.json").to_string()
}

/// Rails `Views::Users::OauthSignup`: 제목·부제 → 이름·이메일(읽기 전용) → 아이디 → 제출.
#[wasm_bindgen_test]
async fn oauth_signup_renders_form_with_suggested_username() {
    let _fetch = mock_fetch(&[(OAUTH_SIGNUP_ROUTE, oauth_signup_info())]);
    let (container, _navigated) = render_login("/account/oauth-signup");
    wait_until(|| exists(&container, OAUTH_SIGNUP_FORM)).await;

    assert_eq!(text(&container, "h1"), "OAuth 가입 마무리");
    assert_eq!(
        text(&container, "h1 + p"),
        "사용할 아이디를 확인하고 가입을 완료하세요."
    );
    assert_eq!(input_value(&container, "#oauth_name"), "Oauth Contract");
    assert_eq!(
        input_value(&container, "#oauth_email"),
        "oauth-contract@example.com"
    );
    for id in ["#oauth_name", "#oauth_email"] {
        let input = container.query_selector(id).unwrap().unwrap();
        assert!(input.has_attribute("readonly"), "{id}");
    }
    assert_eq!(text(&container, r#"label[for="oauth_name"]"#), "이름");
    assert_eq!(text(&container, r#"label[for="oauth_email"]"#), "이메일");
    assert_eq!(text(&container, r#"label[for="user_username"]"#), "아이디");
    assert_eq!(input_value(&container, "#user_username"), "oauth_contract");
    let username = container.query_selector("#user_username").unwrap().unwrap();
    assert!(username.has_attribute("required"));
    assert!(!username.has_attribute("aria-invalid"));
    assert_eq!(
        username.get_attribute("placeholder").as_deref(),
        Some("영문, 숫자, 밑줄, 점")
    );
    assert_eq!(
        text(
            &container,
            &format!("{OAUTH_SIGNUP_FORM} button[type=submit]")
        )
        .trim(),
        "가입 완료"
    );
    assert!(!exists(&container, "#error_explanation"));
}

#[wasm_bindgen_test]
async fn oauth_signup_success_navigates_to_redirect() {
    let _fetch = mock_fetch_status(&[
        (OAUTH_SIGNUP_ROUTE, 200, oauth_signup_info()),
        (
            &format!("POST {OAUTH_SIGNUP_ROUTE}"),
            201,
            REDIRECT_HOME.to_string(),
        ),
    ]);
    let (container, navigated) = render_login("/account/oauth-signup");
    wait_until(|| exists(&container, OAUTH_SIGNUP_FORM)).await;

    fill_input(&container, "#user_username", "ruby_fan");
    submit(&container, OAUTH_SIGNUP_FORM);
    wait_until(|| navigated.get_untracked().is_some()).await;
    assert_eq!(navigated.get_untracked().as_deref(), Some("/"));
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(
        writes(),
        [format!(
            r#"POST {OAUTH_SIGNUP_ROUTE} {{"user":{{"username":"ruby_fan"}}}}"#
        )]
    );
}

#[wasm_bindgen_test]
async fn oauth_signup_shows_field_error_and_keeps_input() {
    let _fetch = mock_fetch_status(&[
        (OAUTH_SIGNUP_ROUTE, 200, oauth_signup_info()),
        (
            &format!("POST {OAUTH_SIGNUP_ROUTE}"),
            422,
            r#"{"error":"validation_failed","messages":["아이디 이미 사용 중"],"fields":{"username":["이미 사용 중"]}}"#
                .to_string(),
        ),
    ]);
    let (container, navigated) = render_login("/account/oauth-signup");
    wait_until(|| exists(&container, OAUTH_SIGNUP_FORM)).await;

    fill_input(&container, "#user_username", "taken");
    submit(&container, OAUTH_SIGNUP_FORM);
    wait_until(|| exists(&container, "#error_explanation")).await;

    assert_eq!(
        texts(&container, "#error_explanation li"),
        ["아이디 이미 사용 중"]
    );
    assert_eq!(
        texts(
            &container,
            &format!("{OAUTH_SIGNUP_FORM} p.text-danger-text")
        ),
        ["이미 사용 중"]
    );
    let username = container.query_selector("#user_username").unwrap().unwrap();
    assert!(username.class_name().contains("border-danger-text"));
    assert_eq!(
        username.get_attribute("aria-invalid").as_deref(),
        Some("true")
    );
    assert_eq!(input_value(&container, "#user_username"), "taken");
    assert!(navigated.get_untracked().is_none());
}

/// 화면을 연 뒤 세션의 가입 정보가 사라지면(다른 탭에서 완료 등) 제출 404에 셸을 다시 받는다.
/// 셸 guard가 Rails처럼 `/login`과 만료 알림으로 보낸다.
#[wasm_bindgen_test]
async fn oauth_signup_submit_session_missing_reloads_shell() {
    let _fetch = mock_fetch_status(&[
        (OAUTH_SIGNUP_ROUTE, 200, oauth_signup_info()),
        (
            &format!("POST {OAUTH_SIGNUP_ROUTE}"),
            404,
            r#"{"error":"session_missing","message":"만료"}"#.to_string(),
        ),
    ]);
    let (container, navigated) = render_login("/account/oauth-signup");
    wait_until(|| exists(&container, OAUTH_SIGNUP_FORM)).await;

    submit(&container, OAUTH_SIGNUP_FORM);
    wait_until(|| navigated.get_untracked().is_some()).await;
    assert_eq!(
        navigated.get_untracked().as_deref(),
        Some("/account/oauth-signup")
    );
}

/// 세션에 가입 정보가 없으면(뒤로 가기·새 탭) 폼 없이 만료 안내와 로그인 링크를 보인다.
#[wasm_bindgen_test]
async fn oauth_signup_session_missing_shows_login_link() {
    let _fetch = mock_fetch_status(&[(
        OAUTH_SIGNUP_ROUTE,
        404,
        r#"{"error":"session_missing","message":"만료"}"#.to_string(),
    )]);
    let (container, _navigated) = render_login("/account/oauth-signup");
    wait_until(|| exists(&container, "[role=alert]")).await;

    assert_eq!(
        text(&container, "[role=alert]"),
        "OAuth 가입 세션이 만료되었습니다. 다시 로그인해 주세요."
    );
    assert!(!exists(&container, OAUTH_SIGNUP_FORM));
    let link = container
        .query_selector("a[href=\"/login\"]")
        .unwrap()
        .unwrap();
    assert_eq!(link.text_content().unwrap().trim(), "로그인");
    assert_eq!(link.get_attribute("rel").as_deref(), Some("external"));
}

// --- Slack·Discord 연동 결과(`/slack/result`, `/discord/result`) ---

/// Rails `Views::Oauth::Result`: 결과 카드(아이콘·제목, 문구) → 성공일 때만 알림 안내 카드 → 홈 링크.
#[wasm_bindgen_test]
async fn oauth_result_slack_success_with_channel_shows_workspace_and_guide() {
    let container = render_app("/slack/result?success=true&channel_name=Acme%20Team");
    wait_until(|| exists(&container, "h2")).await;

    assert_eq!(text(&container, "h2"), "Slack 연결 완료");
    assert!(exists(&container, "h2 ~ svg, svg + h2"));
    assert_eq!(text(&container, "h3"), "알림 설정 안내");
    assert_eq!(
        texts(&container, "p"),
        [
            "Acme Team 워크스페이스가 성공적으로 연결되었습니다.",
            "Slack Webhook이 설정되었습니다. 선택한 채널로 새 기사 알림이 자동으로 발송됩니다.",
            "별도의 봇 초대나 추가 설정 없이 바로 알림이 전송됩니다.",
        ]
    );
    assert_eq!(text(&container, r#"a[href="/"]"#).trim(), "홈으로 돌아가기");
}

#[wasm_bindgen_test]
async fn oauth_result_discord_success_with_channel_shows_server() {
    let container = render_app("/discord/result?success=true&channel_name=Ruby%20Club");
    wait_until(|| exists(&container, "h2")).await;

    assert_eq!(text(&container, "h2"), "Discord 연결 완료");
    assert_eq!(
        texts(&container, "p")[0],
        "Ruby Club 서버가 성공적으로 연결되었습니다."
    );
    assert!(exists(&container, "h3"));
}

#[wasm_bindgen_test]
async fn oauth_result_success_without_channel_shows_provider_connected() {
    let container = render_app("/slack/result?success=true");
    wait_until(|| exists(&container, "h2")).await;

    assert_eq!(
        texts(&container, "p")[0],
        "Slack이 성공적으로 연결되었습니다."
    );
    assert!(exists(&container, "h3"));
}

#[wasm_bindgen_test]
async fn oauth_result_failure_shows_error_without_guide() {
    let container = render_app("/slack/result?success=false&error=access_denied");
    wait_until(|| exists(&container, "h2")).await;

    assert_eq!(text(&container, "h2"), "Slack 연결 실패");
    assert!(!exists(&container, "h3"));
    assert_eq!(
        texts(&container, "p"),
        ["Slack 연결 중 오류가 발생했습니다.", "access_denied"]
    );
    assert_eq!(text(&container, r#"a[href="/"]"#).trim(), "홈으로 돌아가기");
}

/// `error` 쿼리에 HTML이 들어와도 텍스트로만 그린다.
#[wasm_bindgen_test]
async fn oauth_result_error_query_renders_as_text_only() {
    let container = render_app("/discord/result?success=false&error=%3Cb%3Ex%3C%2Fb%3E");
    wait_until(|| exists(&container, "h2")).await;

    assert_eq!(texts(&container, "p")[1], "<b>x</b>");
    assert!(!exists(&container, "b"));
}

// --- 가입(`/account/signup`) ---

const SIGNUP_ROUTE: &str = "/api/v1/auth/signup";
const SIGNUP_FORM: &str = "#signup_form";

fn fill_signup(container: &web_sys::HtmlElement) {
    fill_input(container, "#user_username", "ruby_fan");
    fill_input(container, "#user_email", "a@b.c");
    fill_input(container, "#user_name", "Ruby Fan");
    fill_input(container, "#user_password", "secret-pass");
    fill_input(container, "#user_password_confirmation", "secret-pass");
}

/// Rails `Views::Users::New` + `Components::Users::Form`: 제목·부제 → 카드(장식 머리, 아바타·제목, 필드, 제출).
#[wasm_bindgen_test]
async fn signup_page_renders_form() {
    let (container, _navigated) = render_login("/account/signup");
    wait_until(|| exists(&container, SIGNUP_FORM)).await;

    assert_eq!(text(&container, "h1"), "회원 가입");
    assert_eq!(text(&container, "h1 + p"), "새 계정을 만듭니다.");
    assert_eq!(text(&container, &format!("{SIGNUP_FORM} h2")), "회원 가입");
    assert_eq!(
        text(&container, &format!("{SIGNUP_FORM} h2 + p")),
        "새로운 시작"
    );
    assert_eq!(
        text(&container, &format!("{SIGNUP_FORM} .rounded-full")),
        "U"
    );
    assert!(!exists(&container, "#error_explanation"));

    let expectations = [
        ("#user_username", "text", "username"),
        ("#user_email", "email", "email"),
        ("#user_name", "text", "name"),
        ("#user_password", "password", "new-password"),
        ("#user_password_confirmation", "password", "new-password"),
    ];
    for (id, kind, autocomplete) in expectations {
        let input = container.query_selector(id).unwrap().unwrap();
        assert_eq!(input.get_attribute("type").as_deref(), Some(kind), "{id}");
        assert_eq!(
            input.get_attribute("autocomplete").as_deref(),
            Some(autocomplete),
            "{id}"
        );
        assert_eq!(input.has_attribute("required"), id != "#user_name", "{id}");
        assert!(!input.has_attribute("aria-invalid"), "{id}");
    }
    assert_eq!(
        container
            .query_selector("#user_username")
            .unwrap()
            .unwrap()
            .get_attribute("placeholder")
            .as_deref(),
        Some("영문, 숫자, 밑줄, 점")
    );
    assert_eq!(text(&container, r#"label[for="user_username"]"#), "아이디");
    assert_eq!(text(&container, r#"label[for="user_email"]"#), "이메일");
    assert_eq!(text(&container, r#"label[for="user_name"]"#), "이름 (선택)");
    assert_eq!(
        text(&container, r#"label[for="user_password"]"#),
        "비밀번호"
    );
    assert_eq!(
        text(&container, r#"label[for="user_password_confirmation"]"#),
        "비밀번호 확인"
    );
    let button = format!("{SIGNUP_FORM} button[type=submit]");
    assert_eq!(text(&container, &button).trim(), "가입하기");
    assert!(exists(&container, &format!("{button} svg")));
}

#[wasm_bindgen_test]
async fn signup_success_navigates_home() {
    let _fetch = mock_fetch_status(&[(
        &format!("POST {SIGNUP_ROUTE}"),
        201,
        REDIRECT_HOME.to_string(),
    )]);
    let (container, navigated) = render_login("/account/signup");
    wait_until(|| exists(&container, SIGNUP_FORM)).await;

    fill_signup(&container);
    submit(&container, SIGNUP_FORM);
    wait_until(|| navigated.get_untracked().is_some()).await;
    assert_eq!(navigated.get_untracked().as_deref(), Some("/"));
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(
        writes(),
        [format!(
            r#"POST {SIGNUP_ROUTE} {{"user":{{"email":"a@b.c","name":"Ruby Fan","password":"secret-pass","password_confirmation":"secret-pass","username":"ruby_fan"}}}}"#
        )]
    );
}

#[wasm_bindgen_test]
async fn signup_shows_field_errors() {
    let _fetch = mock_fetch_status(&[(
        &format!("POST {SIGNUP_ROUTE}"),
        422,
        r#"{"error":"validation_failed","messages":["사용자명 이미 사용 중"],"fields":{"username":["이미 사용 중"]}}"#
            .to_string(),
    )]);
    let (container, navigated) = render_login("/account/signup");
    wait_until(|| exists(&container, SIGNUP_FORM)).await;

    fill_signup(&container);
    submit(&container, SIGNUP_FORM);
    wait_until(|| exists(&container, "#error_explanation")).await;

    assert_eq!(
        text(&container, "#error_explanation h2"),
        "1건의 오류가 있습니다"
    );
    assert_eq!(
        texts(&container, "#error_explanation li"),
        ["사용자명 이미 사용 중"]
    );
    assert_eq!(
        texts(&container, &format!("{SIGNUP_FORM} p.text-danger-text")),
        ["이미 사용 중"]
    );
    let username = container.query_selector("#user_username").unwrap().unwrap();
    assert!(username.class_name().contains("border-danger-text"));
    assert_eq!(
        username.get_attribute("aria-invalid").as_deref(),
        Some("true")
    );
    let email = container.query_selector("#user_email").unwrap().unwrap();
    assert!(!email.class_name().contains("border-danger-text"));
    assert!(!email.has_attribute("aria-invalid"));
    // 입력값은 남기고 비밀번호 두 칸은 비운다(Rails `clean_up_passwords`).
    assert_eq!(input_value(&container, "#user_username"), "ruby_fan");
    assert_eq!(input_value(&container, "#user_email"), "a@b.c");
    assert_eq!(input_value(&container, "#user_name"), "Ruby Fan");
    assert_eq!(input_value(&container, "#user_password"), "");
    assert_eq!(input_value(&container, "#user_password_confirmation"), "");
    assert!(navigated.get_untracked().is_none());
}

#[wasm_bindgen_test]
async fn signup_rate_limited_shows_message() {
    let _fetch = mock_fetch_status(&[(
        &format!("POST {SIGNUP_ROUTE}"),
        429,
        r#"{"error":"rate_limited","message":"잠시 후"}"#.to_string(),
    )]);
    let (container, navigated) = render_login("/account/signup");
    wait_until(|| exists(&container, SIGNUP_FORM)).await;

    fill_signup(&container);
    submit(&container, SIGNUP_FORM);
    wait_until(|| exists(&container, "[role=alert]")).await;
    assert_eq!(text(&container, "[role=alert]"), "잠시 후");
    assert!(navigated.get_untracked().is_none());
    assert_eq!(input_value(&container, "#user_username"), "ruby_fan");
}

#[wasm_bindgen_test]
async fn signup_submit_disables_button_while_pending() {
    let _fetch = mock_fetch_status(&[(
        &format!("POST {SIGNUP_ROUTE}"),
        201,
        REDIRECT_HOME.to_string(),
    )]);
    hold_fetch(&format!("POST {SIGNUP_ROUTE}"));
    let (container, navigated) = render_login("/account/signup");
    wait_until(|| exists(&container, SIGNUP_FORM)).await;
    let button = format!("{SIGNUP_FORM} button[type=submit]");

    fill_signup(&container);
    submit(&container, SIGNUP_FORM);
    wait_until(|| {
        container
            .query_selector(&button)
            .unwrap()
            .unwrap()
            .has_attribute("disabled")
    })
    .await;
    // 비활성 버튼을 건너뛴 제출(Enter 키 등)도 두 번째 요청을 보내지 않는다.
    let form = container.query_selector(SIGNUP_FORM).unwrap().unwrap();
    js_sys::Function::new_with_args(
        "form",
        r#"form.dispatchEvent(new Event("submit", { bubbles: true, cancelable: true }))"#,
    )
    .call1(&wasm_bindgen::JsValue::NULL, &form)
    .unwrap();
    wait_until(|| !writes().is_empty()).await;
    leptos::task::tick().await;
    assert_eq!(writes().len(), 1);

    release_fetch();
    wait_until(|| navigated.get_untracked().is_some()).await;
}

// --- 비밀번호 변경(`/account/password`) ---

const ACCOUNT_PASSWORD_ROUTE: &str = "/api/v1/account/password";
const PASSWORD_FORM: &str = "#account_password_form";
const REDIRECT_ACCOUNT_EDIT: &str = r#"{"redirect_to":"/account/edit"}"#;

fn password_fetch(status: u16, body: &str) -> FetchMock {
    mock_fetch_status(&[
        ("/api/v1/account", 200, ACCOUNT_JSON.into()),
        (
            &format!("PUT {ACCOUNT_PASSWORD_ROUTE}"),
            status,
            body.into(),
        ),
    ])
}

fn fill_password(container: &web_sys::HtmlElement) {
    fill_input(container, "#user_current_password", "old-secret");
    fill_input(container, "#user_password", "new-secret");
    fill_input(container, "#user_password_confirmation", "new-secret");
}

/// Rails `Views::Users::Password` + `Components::Users::PwdForm`: 제목·부제 → 카드(장식 머리, 이니셜·이메일, 세 칸, 돌아가기·저장).
#[wasm_bindgen_test]
async fn account_password_renders_form() {
    let _fetch = password_fetch(200, REDIRECT_ACCOUNT_EDIT);
    let (container, _navigated) = render_login("/account/password");
    wait_until(|| exists(&container, PASSWORD_FORM)).await;
    wait_until(|| text(&container, &format!("{PASSWORD_FORM} .rounded-full")).trim() == "존").await;

    assert_eq!(text(&container, "h1"), "비밀번호 수정");
    assert_eq!(text(&container, "h1 + p"), "비밀번호를 변경합니다.");
    wait_until(|| text(&container, &format!("{PASSWORD_FORM} .text-lg")) == "john@example.com")
        .await;
    assert!(!exists(&container, "#error_explanation"));

    let expectations = [
        (
            "#user_current_password",
            "current-password",
            "현재 비밀번호",
        ),
        ("#user_password", "new-password", "비밀번호"),
        (
            "#user_password_confirmation",
            "new-password",
            "비밀번호 확인",
        ),
    ];
    for (id, autocomplete, label) in expectations {
        let input = container.query_selector(id).unwrap().unwrap();
        assert_eq!(
            input.get_attribute("type").as_deref(),
            Some("password"),
            "{id}"
        );
        assert_eq!(
            input.get_attribute("autocomplete").as_deref(),
            Some(autocomplete),
            "{id}"
        );
        assert!(input.has_attribute("required"), "{id}");
        assert!(!input.has_attribute("aria-invalid"), "{id}");
        assert_eq!(
            text(&container, &format!(r#"label[for="{}"]"#, &id[1..])),
            label
        );
    }
    let back = container
        .query_selector(&format!("{PASSWORD_FORM} a"))
        .unwrap()
        .unwrap();
    assert_eq!(back.get_attribute("href").as_deref(), Some("/account/edit"));
    assert_eq!(back.text_content().unwrap().trim(), "돌아가기");
    assert!(exists(&container, &format!("{PASSWORD_FORM} a svg")));
    let button = format!("{PASSWORD_FORM} button[type=submit]");
    assert_eq!(text(&container, &button).trim(), "비밀번호 저장");
    assert!(exists(&container, &format!("{button} svg")));
}

#[wasm_bindgen_test]
async fn account_password_success_navigates_to_account_edit() {
    let _fetch = password_fetch(200, REDIRECT_ACCOUNT_EDIT);
    let (container, navigated) = render_login("/account/password");
    wait_until(|| exists(&container, PASSWORD_FORM)).await;

    fill_password(&container);
    submit(&container, PASSWORD_FORM);
    wait_until(|| navigated.get_untracked().is_some()).await;
    assert_eq!(navigated.get_untracked().as_deref(), Some("/account/edit"));
    wait_until(|| !writes().is_empty()).await;
    assert_eq!(
        writes(),
        [format!(
            r#"PUT {ACCOUNT_PASSWORD_ROUTE} {{"user":{{"current_password":"old-secret","password":"new-secret","password_confirmation":"new-secret"}}}}"#
        )]
    );
}

#[wasm_bindgen_test]
async fn account_password_shows_field_errors_and_clears_inputs() {
    let _fetch = password_fetch(
        422,
        r#"{"error":"validation_failed","messages":["현재 비밀번호 올바르지 않음"],"fields":{"current_password":["올바르지 않음"]}}"#,
    );
    let (container, navigated) = render_login("/account/password");
    wait_until(|| exists(&container, PASSWORD_FORM)).await;

    fill_password(&container);
    submit(&container, PASSWORD_FORM);
    wait_until(|| exists(&container, "#error_explanation")).await;

    assert_eq!(
        text(&container, "#error_explanation h2"),
        "1건의 오류가 있습니다"
    );
    assert_eq!(
        texts(&container, "#error_explanation li"),
        ["현재 비밀번호 올바르지 않음"]
    );
    assert_eq!(
        texts(&container, &format!("{PASSWORD_FORM} p.text-danger-text")),
        ["올바르지 않음"]
    );
    let current = container
        .query_selector("#user_current_password")
        .unwrap()
        .unwrap();
    assert!(current.class_name().contains("border-danger-text"));
    assert_eq!(
        current.get_attribute("aria-invalid").as_deref(),
        Some("true")
    );
    let password = container.query_selector("#user_password").unwrap().unwrap();
    assert!(!password.has_attribute("aria-invalid"));
    // Rails `clean_up_passwords`처럼 세 칸 모두 비운다.
    for id in [
        "#user_current_password",
        "#user_password",
        "#user_password_confirmation",
    ] {
        assert_eq!(input_value(&container, id), "", "{id}");
    }
    assert!(navigated.get_untracked().is_none());
}

#[wasm_bindgen_test]
async fn account_password_submit_disables_button_while_pending() {
    let _fetch = password_fetch(200, REDIRECT_ACCOUNT_EDIT);
    hold_fetch(&format!("PUT {ACCOUNT_PASSWORD_ROUTE}"));
    let (container, navigated) = render_login("/account/password");
    wait_until(|| exists(&container, PASSWORD_FORM)).await;
    let button = format!("{PASSWORD_FORM} button[type=submit]");

    fill_password(&container);
    submit(&container, PASSWORD_FORM);
    wait_until(|| {
        container
            .query_selector(&button)
            .unwrap()
            .unwrap()
            .has_attribute("disabled")
    })
    .await;
    // 비활성 버튼을 건너뛴 제출(Enter 키 등)도 두 번째 요청을 보내지 않는다.
    let form = container.query_selector(PASSWORD_FORM).unwrap().unwrap();
    js_sys::Function::new_with_args(
        "form",
        r#"form.dispatchEvent(new Event("submit", { bubbles: true, cancelable: true }))"#,
    )
    .call1(&wasm_bindgen::JsValue::NULL, &form)
    .unwrap();
    wait_until(|| !writes().is_empty()).await;
    leptos::task::tick().await;
    assert_eq!(writes().len(), 1);

    release_fetch();
    wait_until(|| navigated.get_untracked().is_some()).await;
}

// --- 계정 편집(`/account/edit`) ---

const ACCOUNT_ROUTE: &str = "PATCH /api/v1/account";
const EDIT_FORM: &str = "#account_edit_form";

/// 계약 픽스처의 계정에 아바타·locale을 입힌다.
fn account_json_with(avatar_url: Option<&str>, locale: Option<&str>) -> String {
    let mut account: serde_json::Value = serde_json::from_str(ACCOUNT_JSON).unwrap();
    account["user"]["avatar_url"] = avatar_url.into();
    account["user"]["locale"] = locale.into();
    account.to_string()
}

fn edit_fetch(account: String, status: u16, body: &str) -> FetchMock {
    mock_fetch_status(&[
        ("/api/v1/account", 200, account),
        (ACCOUNT_ROUTE, status, body.into()),
    ])
}

fn select_value(container: &web_sys::HtmlElement, selector: &str) -> String {
    let select = container.query_selector(selector).unwrap().unwrap();
    js_sys::Reflect::get(&select, &"value".into())
        .unwrap()
        .as_string()
        .unwrap()
}

/// Rails `Views::Users::Edit` + `Components::Users::Form`: 제목·부제 → 카드(장식 머리, 이니셜·이메일, 아바타·이름·이메일·언어, 링크·저장) → 블로그 관리 링크.
#[wasm_bindgen_test]
async fn account_edit_renders_form_without_avatar() {
    let _fetch = edit_fetch(ACCOUNT_JSON.into(), 200, REDIRECT_ACCOUNT_EDIT);
    let (container, _navigated) = render_login("/account/edit");
    wait_until(|| exists(&container, EDIT_FORM)).await;

    assert_eq!(text(&container, "h1"), "사용자 정보 수정");
    assert_eq!(text(&container, "h1 + p"), "계정 정보를 업데이트합니다.");
    assert_eq!(text(&container, &format!("{EDIT_FORM} h2")), "정보 수정");
    assert_eq!(
        text(&container, &format!("{EDIT_FORM} .rounded-full")),
        "존"
    );
    assert!(!exists(&container, &format!("{EDIT_FORM} img")));
    assert_eq!(
        text(&container, &format!("{EDIT_FORM} .text-lg")),
        "john@example.com"
    );
    assert!(!exists(&container, "#error_explanation"));
    // 아바타가 없으면 삭제 체크박스도 없다.
    assert!(!exists(&container, "#user_remove_avatar"));
    // 이메일을 바꿀 때 쓰는 현재 비밀번호 칸.
    let current = container
        .query_selector("#user_current_password")
        .unwrap()
        .unwrap();
    assert_eq!(current.get_attribute("type").as_deref(), Some("password"));
    assert_eq!(
        current.get_attribute("name").as_deref(),
        Some("user[current_password]")
    );
    assert_eq!(
        current.get_attribute("autocomplete").as_deref(),
        Some("current-password")
    );
    assert_eq!(
        text(&container, "label[for=user_current_password]"),
        "현재 비밀번호"
    );
    assert_eq!(
        text(&container, "#user_current_password_hint"),
        "이메일을 바꿀 때만 입력합니다. 소셜 로그인으로 가입해 비밀번호를 모르면 로그아웃한 뒤 비밀번호 재설정으로 먼저 설정해 주세요."
    );
    assert_eq!(
        current.get_attribute("aria-describedby").as_deref(),
        Some("user_current_password_hint")
    );
    assert_eq!(
        text(
            &container,
            &format!("{EDIT_FORM} p.text-content-muted.mb-1")
        ),
        "정사각형 대표 썸네일로 400x400 크롭되어 외부에 공개됩니다."
    );

    let avatar = container.query_selector("#user_avatar").unwrap().unwrap();
    assert_eq!(avatar.get_attribute("type").as_deref(), Some("file"));
    assert_eq!(
        avatar.get_attribute("name").as_deref(),
        Some("user[avatar]")
    );
    assert_eq!(
        avatar.get_attribute("accept").as_deref(),
        Some("image/png,image/jpeg,image/webp,image/gif")
    );
    assert_eq!(input_value(&container, "#user_name"), "존 도");
    assert_eq!(input_value(&container, "#user_email"), "john@example.com");
    let email = container.query_selector("#user_email").unwrap().unwrap();
    assert_eq!(email.get_attribute("type").as_deref(), Some("email"));
    assert_eq!(
        email.get_attribute("autocomplete").as_deref(),
        Some("email")
    );
    for (id, label) in [
        ("user_avatar", "프로필 사진"),
        ("user_name", "이름"),
        ("user_email", "이메일"),
        ("user_locale", "표시 언어"),
    ] {
        assert_eq!(text(&container, &format!(r#"label[for="{id}"]"#)), label);
    }
    assert_eq!(select_value(&container, "#user_locale"), "");
    assert_eq!(
        texts(&container, "#user_locale option"),
        ["자동 (브라우저 설정)", "한국어", "일본어", "영어"]
    );

    let links = container
        .query_selector_all(&format!("{EDIT_FORM} a"))
        .unwrap();
    let hrefs: Vec<_> = (0..links.length())
        .map(|i| {
            let link: web_sys::Element = links.item(i).unwrap().unchecked_into();
            (
                link.get_attribute("href").unwrap(),
                link.text_content().unwrap().trim().to_string(),
            )
        })
        .collect();
    assert_eq!(
        hrefs,
        [
            ("/account/password".to_string(), "비밀번호 변경".to_string()),
            ("/@john".to_string(), "돌아가기".to_string()),
        ]
    );
    assert!(exists(&container, &format!("{EDIT_FORM} a svg")));
    let button = format!("{EDIT_FORM} button[type=submit]");
    assert_eq!(text(&container, &button).trim(), "변경사항 저장");
    assert!(exists(&container, &format!("{button} svg")));
    let blog = container
        .query_selector("a[href='/account/blog']")
        .unwrap()
        .unwrap();
    assert_eq!(blog.text_content().as_deref(), Some("블로그 글 관리"));
}

#[wasm_bindgen_test]
async fn account_edit_shows_avatar_remove_checkbox_and_locale() {
    let _fetch = edit_fetch(
        account_json_with(Some("https://cdn.example/me.png"), Some("ja")),
        200,
        REDIRECT_ACCOUNT_EDIT,
    );
    let (container, _navigated) = render_login("/account/edit");
    wait_until(|| exists(&container, EDIT_FORM)).await;

    let image = container
        .query_selector(&format!("{EDIT_FORM} img"))
        .unwrap()
        .unwrap();
    assert_eq!(
        image.get_attribute("src").as_deref(),
        Some("https://cdn.example/me.png")
    );
    assert_eq!(image.get_attribute("alt").as_deref(), Some("존 도"));
    assert!(!exists(
        &container,
        &format!("{EDIT_FORM} span.rounded-full")
    ));
    let checkbox = container
        .query_selector("#user_remove_avatar")
        .unwrap()
        .unwrap();
    assert_eq!(checkbox.get_attribute("type").as_deref(), Some("checkbox"));
    assert_eq!(
        checkbox.get_attribute("name").as_deref(),
        Some("user[remove_avatar]")
    );
    assert_eq!(
        text(&container, r#"label[for="user_remove_avatar"]"#),
        "현재 프로필 사진 제거"
    );
    assert_eq!(select_value(&container, "#user_locale"), "ja");
}

/// 저장은 multipart다: `X-CSRF-Token`(셸 meta)과 브라우저가 정한 boundary, `user[...]` 필드, 고른 파일, 체크한 삭제 값.
#[wasm_bindgen_test]
async fn account_edit_submit_sends_multipart_with_csrf_and_navigates() {
    let _meta = HeadMeta::install(&[("csrf-token", "token-edit")]);
    let _fetch = edit_fetch(
        account_json_with(Some("https://cdn.example/me.png"), Some("ja")),
        200,
        REDIRECT_ACCOUNT_EDIT,
    );
    let (container, navigated) = render_login("/account/edit");
    wait_until(|| exists(&container, EDIT_FORM)).await;
    js_sys::eval(
        r#"
        const inner = globalThis.fetch;
        globalThis.__seenHeaders = [];
        globalThis.fetch = (input) => {
            if (input.method === "PATCH") {
                globalThis.__seenHeaders.push([input.headers.get("X-CSRF-Token"), input.headers.get("Content-Type")]);
            }
            return inner(input);
        };
        "#,
    )
    .unwrap();

    fill_input(&container, "#user_name", "새 이름");
    fill_input(&container, "#user_email", "new@example.com");
    fill_input(&container, "#user_current_password", "old-secret");
    click(&container, "#user_remove_avatar");
    let avatar = container.query_selector("#user_avatar").unwrap().unwrap();
    js_sys::Function::new_with_args(
        "input",
        r#"const data = new DataTransfer(); data.items.add(new File(["png"], "me.png", { type: "image/png" })); input.files = data.files;"#,
    )
    .call1(&wasm_bindgen::JsValue::NULL, &avatar)
    .unwrap();
    submit(&container, EDIT_FORM);

    wait_until(|| navigated.get_untracked().is_some()).await;
    assert_eq!(navigated.get_untracked().as_deref(), Some("/account/edit"));
    let seen = js_sys::eval("JSON.stringify(globalThis.__seenHeaders)")
        .unwrap()
        .as_string()
        .unwrap();
    let seen: Vec<(String, String)> = serde_json::from_str(&seen).unwrap();
    assert_eq!(seen.len(), 1);
    assert_eq!(seen[0].0, "token-edit");
    assert!(
        seen[0].1.starts_with("multipart/form-data; boundary="),
        "{}",
        seen[0].1
    );

    wait_until(|| !writes().is_empty()).await;
    let request = writes().remove(0);
    assert!(request.starts_with("PATCH /api/v1/account "), "{request}");
    for (field, value) in [
        ("user[name]", "새 이름"),
        ("user[email]", "new@example.com"),
        ("user[current_password]", "old-secret"),
        ("user[locale]", "ja"),
        ("user[remove_avatar]", "1"),
    ] {
        assert!(
            request.contains(&format!("name=\"{field}\"\r\n\r\n{value}\r\n")),
            "{field}: {request}"
        );
    }
    assert!(
        request.contains(r#"name="user[avatar]"; filename="me.png""#),
        "{request}"
    );
}

#[wasm_bindgen_test]
async fn account_edit_leaves_remove_avatar_out_unless_checked() {
    let _fetch = edit_fetch(
        account_json_with(Some("https://cdn.example/me.png"), None),
        200,
        REDIRECT_ACCOUNT_EDIT,
    );
    let (container, navigated) = render_login("/account/edit");
    wait_until(|| exists(&container, EDIT_FORM)).await;

    submit(&container, EDIT_FORM);
    wait_until(|| navigated.get_untracked().is_some()).await;
    wait_until(|| !writes().is_empty()).await;
    let request = writes().remove(0);
    assert!(!request.contains("user[remove_avatar]"), "{request}");
    assert!(
        request.contains("name=\"user[locale]\"\r\n\r\n\r\n"),
        "{request}"
    );
}

#[wasm_bindgen_test]
async fn account_edit_shows_field_errors_and_keeps_input() {
    let _fetch = edit_fetch(
        ACCOUNT_JSON.into(),
        422,
        r#"{"error":"validation_failed","messages":["이메일 이미 사용 중"],"fields":{"email":["이미 사용 중"]}}"#,
    );
    let (container, navigated) = render_login("/account/edit");
    wait_until(|| exists(&container, EDIT_FORM)).await;

    fill_input(&container, "#user_name", "새 이름");
    fill_input(&container, "#user_email", "taken@example.com");
    submit(&container, EDIT_FORM);
    wait_until(|| exists(&container, "#error_explanation")).await;

    assert_eq!(
        text(&container, "#error_explanation h2"),
        "1건의 오류가 있습니다"
    );
    assert_eq!(
        texts(&container, "#error_explanation li"),
        ["이메일 이미 사용 중"]
    );
    assert_eq!(
        texts(&container, &format!("{EDIT_FORM} p.text-danger-text")),
        ["이미 사용 중"]
    );
    let email = container.query_selector("#user_email").unwrap().unwrap();
    assert!(email.class_name().contains("border-danger-text"));
    assert_eq!(email.get_attribute("aria-invalid").as_deref(), Some("true"));
    let name = container.query_selector("#user_name").unwrap().unwrap();
    assert!(!name.has_attribute("aria-invalid"));
    // 입력값은 남는다.
    assert_eq!(input_value(&container, "#user_name"), "새 이름");
    assert_eq!(input_value(&container, "#user_email"), "taken@example.com");
    assert!(navigated.get_untracked().is_none());
}

#[wasm_bindgen_test]
async fn account_edit_shows_current_password_error_and_clears_password() {
    let _fetch = edit_fetch(
        ACCOUNT_JSON.into(),
        422,
        r#"{"error":"validation_failed","messages":["현재 비밀번호 올바르지 않음"],"fields":{"current_password":["올바르지 않음"]}}"#,
    );
    let (container, navigated) = render_login("/account/edit");
    wait_until(|| exists(&container, EDIT_FORM)).await;

    fill_input(&container, "#user_name", "새 이름");
    fill_input(&container, "#user_email", "new@example.com");
    fill_input(&container, "#user_current_password", "wrong-secret");
    submit(&container, EDIT_FORM);
    wait_until(|| exists(&container, "#error_explanation")).await;

    assert_eq!(
        texts(&container, &format!("{EDIT_FORM} p.text-danger-text")),
        ["올바르지 않음"]
    );
    let current = container
        .query_selector("#user_current_password")
        .unwrap()
        .unwrap();
    assert!(current.class_name().contains("border-danger-text"));
    assert_eq!(
        current.get_attribute("aria-invalid").as_deref(),
        Some("true")
    );
    // 422 뒤에 다른 입력은 남고 현재 비밀번호 칸만 비워진다.
    assert_eq!(input_value(&container, "#user_name"), "새 이름");
    assert_eq!(input_value(&container, "#user_email"), "new@example.com");
    assert_eq!(input_value(&container, "#user_current_password"), "");
    assert!(navigated.get_untracked().is_none());
}

#[wasm_bindgen_test]
async fn account_edit_submit_disables_button_while_pending() {
    let _fetch = edit_fetch(ACCOUNT_JSON.into(), 200, REDIRECT_ACCOUNT_EDIT);
    hold_fetch(ACCOUNT_ROUTE);
    let (container, navigated) = render_login("/account/edit");
    wait_until(|| exists(&container, EDIT_FORM)).await;
    let button = format!("{EDIT_FORM} button[type=submit]");

    submit(&container, EDIT_FORM);
    wait_until(|| {
        container
            .query_selector(&button)
            .unwrap()
            .unwrap()
            .has_attribute("disabled")
    })
    .await;
    // 비활성 버튼을 건너뛴 제출(Enter 키 등)도 두 번째 요청을 보내지 않는다.
    let form = container.query_selector(EDIT_FORM).unwrap().unwrap();
    js_sys::Function::new_with_args(
        "form",
        r#"form.dispatchEvent(new Event("submit", { bubbles: true, cancelable: true }))"#,
    )
    .call1(&wasm_bindgen::JsValue::NULL, &form)
    .unwrap();
    wait_until(|| !writes().is_empty()).await;
    leptos::task::tick().await;
    assert_eq!(writes().len(), 1);

    release_fetch();
    wait_until(|| navigated.get_untracked().is_some()).await;
}

/// 계정을 못 불러오면 빈 폼 대신 오류만 보인다(빈 값으로 저장하지 못한다).
#[wasm_bindgen_test]
async fn account_edit_shows_error_when_account_fails_to_load() {
    let _fetch = mock_fetch_status(&[("/api/v1/account", 500, r#"{"error":"boom"}"#.into())]);
    let (container, _navigated) = render_login("/account/edit");
    wait_until(|| exists(&container, "[role=alert]")).await;

    assert!(!exists(&container, EDIT_FORM));
    assert_eq!(
        text(&container, "[role=alert]"),
        "요청을 처리하지 못했습니다. 잠시 후 다시 시도해 주세요."
    );
    assert!(writes().is_empty());
}

// --- CSRF 토큰과 multipart 제출(계정 편집이 쓴다) ---

#[wasm_bindgen_test]
fn api_csrf_token_reads_the_shell_meta() {
    let _meta = HeadMeta::install(&[("csrf-token", "token-abc")]);
    assert_eq!(news_spa::api::csrf_token().as_deref(), Some("token-abc"));
}

/// 파일이 든 PATCH는 JSON이 아니라 CSRF 면제를 못 받으므로 `X-CSRF-Token`이 실려야 하고,
/// Content-Type은 브라우저가 boundary와 함께 정한다.
#[wasm_bindgen_test]
async fn api_csrf_submit_multipart_sends_header_and_form_data() {
    let _meta = HeadMeta::install(&[("csrf-token", "token-abc")]);
    let _fetch = mock_fetch_status(&[(
        "PATCH /api/v1/account",
        200,
        REDIRECT_ACCOUNT_EDIT.to_string(),
    )]);
    js_sys::eval(
        r#"
        const inner = globalThis.fetch;
        globalThis.__seenHeaders = [];
        globalThis.fetch = (input) => {
            globalThis.__seenHeaders.push([input.headers.get("X-CSRF-Token"), input.headers.get("Content-Type")]);
            return inner(input);
        };
        "#,
    )
    .unwrap();
    let form = web_sys::FormData::new().unwrap();
    form.append_with_str("user[name]", "새 이름").unwrap();

    let done =
        news_spa::api::submit_multipart("/api/v1", news_spa::api::Method::Patch, "/account", form)
            .await
            .unwrap();
    assert_eq!(done.redirect_to, "/account/edit");

    let seen = js_sys::eval("JSON.stringify(globalThis.__seenHeaders)")
        .unwrap()
        .as_string()
        .unwrap();
    let seen: Vec<(String, String)> = serde_json::from_str(&seen).unwrap();
    assert_eq!(seen.len(), 1);
    assert_eq!(seen[0].0, "token-abc");
    assert!(
        seen[0].1.starts_with("multipart/form-data; boundary="),
        "{}",
        seen[0].1
    );
    wait_until(|| !writes().is_empty()).await;
    let request = writes().remove(0);
    assert!(request.starts_with("PATCH /api/v1/account "), "{request}");
    assert!(request.contains(r#"name="user[name]""#), "{request}");
    assert!(request.contains("새 이름"), "{request}");
}

/// `api_base`가 다른 출처면 셸의 CSRF 토큰을 싣지 않는다(토큰이 셸 밖으로 새지 않게).
#[wasm_bindgen_test]
async fn api_csrf_submit_multipart_omits_header_for_other_origin() {
    let _meta = HeadMeta::install(&[("csrf-token", "token-abc")]);
    let _fetch = mock_fetch_status(&[(
        "PATCH /api/v1/account",
        200,
        REDIRECT_ACCOUNT_EDIT.to_string(),
    )]);
    js_sys::eval(
        r#"
        const inner = globalThis.fetch;
        globalThis.__seenHeaders = [];
        globalThis.fetch = (input) => {
            globalThis.__seenHeaders.push(input.headers.get("X-CSRF-Token"));
            return inner(input);
        };
        "#,
    )
    .unwrap();
    for api_base in ["https://other.example/api/v1", "//other.example/api/v1"] {
        let form = web_sys::FormData::new().unwrap();
        form.append_with_str("user[name]", "새 이름").unwrap();
        news_spa::api::submit_multipart(api_base, news_spa::api::Method::Patch, "/account", form)
            .await
            .unwrap();
    }
    let seen = js_sys::eval("JSON.stringify(globalThis.__seenHeaders)")
        .unwrap()
        .as_string()
        .unwrap();
    assert_eq!(seen, "[null,null]");
}

/// 같은 편집기 Route 안에서 다른 글로 옮겨 가면 그 글을 다시 불러온다(#1293).
#[wasm_bindgen_test]
async fn blog_editor_reloads_when_route_id_changes() {
    let _fetch = mock_fetch(&[
        ("/api/v1/blog_posts/d1", editor_json()),
        ("/api/v1/blog_posts/d2", other_editor_json()),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    assert_eq!(area_value(&container, "input[type=text]"), "제목");

    pop_to("/blog_posts/d2/edit");

    wait_until(|| {
        exists(&container, "input[type=text]")
            && area_value(&container, "input[type=text]") == "다른 글"
    })
    .await;
}

/// 같은 Route 안에서 `?draft_key=`가 바뀌면 그 보관본을 다시 불러온다(#1308 리뷰).
#[wasm_bindgen_test]
async fn blog_editor_reloads_when_draft_key_changes() {
    let _fetch = mock_fetch_status(&[
        (
            "GET /api/v1/blog_drafts/a",
            200,
            r#"{"body":"<p>첫 보관본</p>"}"#.into(),
        ),
        (
            "GET /api/v1/blog_drafts/b",
            200,
            r#"{"body":"<p>둘째 보관본</p>"}"#.into(),
        ),
        ("POST /api/v1/blog_posts", 0, String::new()),
    ]);
    let (container, _mounted) = render_editor("/blog_posts/new?draft_key=a", NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    assert_eq!(
        lexxy(&container).get_attribute("value").as_deref(),
        Some("<p>첫 보관본</p>")
    );

    pop_to("/blog_posts/new?draft_key=b");

    wait_until(|| {
        container
            .query_selector("lexxy-editor")
            .unwrap()
            .and_then(|editor| editor.get_attribute("value"))
            .as_deref()
            == Some("<p>둘째 보관본</p>")
    })
    .await;
}

/// 대상(id·`draft_key`)이 같으면 다른 쿼리가 바뀌어도 다시 불러오지 않아 입력이 남는다(#1308 리뷰).
#[wasm_bindgen_test]
async fn blog_editor_keeps_input_when_unrelated_query_changes() {
    let _fetch = mock_fetch(&[("/api/v1/blog_posts/d1", editor_json())]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    input_text(&title_input(&container), "고친 제목");
    let editor = lexxy(&container);

    pop_to("/blog_posts/d1/edit?x=1");
    pause().await;

    assert!(lexxy(&container).is_same_node(Some(&editor)));
    // 다시 불러오면 로딩을 거쳐 편집기가 새로 만들어진다. GET 횟수는 다른 테스트가 남긴 Router도 popstate를 받아 세지 않는다.
    assert_eq!(area_value(&container, "input[type=text]"), "고친 제목");
}

/// 뒤로·앞으로 가기처럼 라우터가 popstate로 주소 변화를 받는다.
/// `set_url`처럼 Chrome이 조용히 무시한 history 호출을 잡도록 주소 반영을 단언한다(#1283).
fn pop_to(path: &str) {
    window()
        .history()
        .unwrap()
        .push_state_with_url(&wasm_bindgen::JsValue::NULL, "", Some(path))
        .unwrap();
    assert_eq!(
        current_url(&window()),
        path,
        "history.pushState가 무시되었습니다: {path}"
    );
    window()
        .dispatch_event(&web_sys::PopStateEvent::new("popstate").unwrap())
        .unwrap();
}

const LEAVE_UNSAVABLE: &str = "새 글이 저장됐는지 확인하지 못해 마지막 변경을 저장하지 않았습니다. '블로그 글 관리'에서 확인해 주세요.";
const LEAVE_SAVE_FAILED: &str =
    "편집기를 떠나기 전 마지막 변경을 저장하지 못했습니다. 글을 다시 열어 확인해 주세요.";

/// 자동저장 주기 전에 다른 화면으로 떠나도 마지막 변경을 한 번 저장한다(#1309).
#[wasm_bindgen_test]
async fn blog_editor_saves_once_when_leaving() {
    let _fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        ("PATCH /api/v1/blog_posts/d1", 200, SAVED_D1.into()),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    edit_body(&container, "<p>떠나기 전 본문</p>");

    pop_to("/feed");

    let expected =
        r#"PATCH /api/v1/blog_posts/d1 {"post":{"title":"제목","body":"<p>떠나기 전 본문</p>"}}"#
            .to_string();
    assert!(
        wait_for(|| writes().contains(&expected)).await,
        "{:?}",
        writes()
    );
    pause().await;
    assert_eq!(requests_with_prefix("PATCH "), 1);
    assert!(!page_text(&container).contains(LEAVE_SAVE_FAILED));
}

/// 바뀐 것이 없으면 떠날 때 보내지 않는다.
#[wasm_bindgen_test]
async fn blog_editor_leaving_clean_sends_nothing() {
    let _fetch = mock_fetch_status(&[("GET /api/v1/blog_posts/d1", 200, editor_json())]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;

    pop_to("/feed");
    wait_until(|| !exists(&container, "lexxy-editor")).await;
    pause().await;

    assert_eq!(writes(), Vec::<String>::new());
}

/// 아직 만들지 않은 새 글도 떠날 때 초안으로 만든다.
#[wasm_bindgen_test]
async fn blog_editor_leaving_new_post_creates_it() {
    let _fetch = mock_fetch_status(&[("POST /api/v1/blog_posts", 201, CREATED_N1.into())]);
    let (container, _mounted) = render_editor("/blog_posts/new", NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    input_text(&title_input(&container), "떠나는 새 글");

    pop_to("/feed");

    let expected =
        r#"POST /api/v1/blog_posts {"post":{"title":"떠나는 새 글","body":""}}"#.to_string();
    assert!(
        wait_for(|| writes().contains(&expected)).await,
        "{:?}",
        writes()
    );
}

/// 같은 편집기 Route에서 대상이 바뀌어도(뒤로·앞으로 가기) 앞 글의 변경을 저장한다.
#[wasm_bindgen_test]
async fn blog_editor_saves_previous_post_when_target_changes() {
    let _fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        ("GET /api/v1/blog_posts/d2", 200, other_editor_json()),
        ("PATCH /api/v1/blog_posts/d1", 200, SAVED_D1.into()),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    input_text(&title_input(&container), "고친 제목");

    pop_to("/blog_posts/d2/edit");

    wait_until(|| area_value(&container, "input[type=text]") == "다른 글").await;
    let expected =
        r#"PATCH /api/v1/blog_posts/d1 {"post":{"title":"고친 제목","body":"<p>본문</p>"}}"#
            .to_string();
    assert!(
        wait_for(|| writes().contains(&expected)).await,
        "{:?}",
        writes()
    );
}

/// 자동저장이 거절(422)된 채 떠나면 한 번 더 보내고, 또 실패하면 알린다.
#[wasm_bindgen_test]
async fn blog_editor_leaving_after_failed_save_retries_and_alerts() {
    let _fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        (
            "PATCH /api/v1/blog_posts/d1",
            422,
            r#"{"error":"validation_failed","messages":["제목이 너무 깁니다"]}"#.into(),
        ),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, 20);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    edit_body(&container, "<p>거절될 본문</p>");
    wait_until(|| editor_status(&container) == "저장 실패").await;
    pause().await;
    assert_eq!(requests_with_prefix("PATCH "), 1);

    pop_to("/feed");

    wait_until(|| page_text(&container).contains(LEAVE_SAVE_FAILED)).await;
    assert!(
        wait_for(|| requests_with_prefix("PATCH ") == 2).await,
        "{:?}",
        writes()
    );
}

/// 생성 결과가 불확실한 새 글은 떠날 때도 다시 만들지 않는다(중복 생성 방지).
#[wasm_bindgen_test]
async fn blog_editor_leaving_uncertain_create_does_not_retry() {
    let (container, _mounted, _fetch) = render_uncertain_editor().await;

    pop_to("/feed");
    wait_until(|| !exists(&container, "lexxy-editor")).await;
    pause().await;

    assert_eq!(requests_with_prefix("POST "), 1);
    // 보내지 못한 입력은 알린다.
    assert!(page_text(&container).contains(LEAVE_UNSAVABLE));
}

/// 생성 응답을 기다리는 동안 더 입력하고 떠나면 그 입력은 보내지 못하므로 알린다(중복 생성 방지).
#[wasm_bindgen_test]
async fn blog_editor_leaving_during_create_alerts_unsaved_input() {
    let _fetch = mock_fetch_status(&[("POST /api/v1/blog_posts", 0, String::new())]);
    let (container, _mounted) = render_editor("/blog_posts/new", 20);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    input_text(&title_input(&container), "새 글");
    wait_until(|| requests_with_prefix("POST ") == 1).await;
    edit_body(&container, "<p>생성 중 입력</p>");

    pop_to("/feed");

    wait_until(|| page_text(&container).contains(LEAVE_UNSAVABLE)).await;
    assert_eq!(requests_with_prefix("POST "), 1);
}

/// 자동저장 PATCH가 붙잡힌 동안 떠나면, 그 요청이 끝난 뒤에 최신 내용을 보낸다.
#[wasm_bindgen_test]
async fn blog_editor_leave_save_waits_for_inflight_autosave() {
    let _fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        ("PATCH /api/v1/blog_posts/d1", 200, SAVED_D1.into()),
    ]);
    hold_fetch("PATCH /api/v1/blog_posts/d1");
    let (container, _mounted) = render_editor(EDITOR_D1, 20);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    edit_body(&container, "<p>첫 입력</p>");
    wait_until(|| requests_with_prefix("PATCH /api/v1/blog_posts/d1 ") == 1).await;
    edit_body(&container, "<p>마지막 입력</p>");

    pop_to("/feed");
    wait_until(|| !exists(&container, "lexxy-editor")).await;
    pause().await;
    assert_eq!(requests_with_prefix("PATCH /api/v1/blog_posts/d1 "), 1);

    release_fetch();
    let last =
        r#"PATCH /api/v1/blog_posts/d1 {"post":{"title":"제목","body":"<p>마지막 입력</p>"}}"#
            .to_string();
    assert!(
        wait_for(|| writes().contains(&last)).await,
        "{:?}",
        writes()
    );
    assert_eq!(requests_with_prefix("PATCH /api/v1/blog_posts/d1 "), 2);
}

/// 떠날 때의 저장이 끝나기 전에 같은 글을 다시 열면, 그 저장이 끝난 뒤에 불러온다.
/// 먼저 불러오면 저장 전 내용을 받아, 늦게 커밋된 떠날 때의 저장과 서로 덮어쓴다.
#[wasm_bindgen_test]
async fn blog_editor_reopen_waits_for_leave_save() {
    let fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        ("PATCH /api/v1/blog_posts/d1", 200, SAVED_D1.into()),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    edit_body(&container, "<p>떠나기 전 본문</p>");
    hold_fetch("PATCH /api/v1/blog_posts/d1");
    let d1 = |fetch: &FetchMock| {
        logged(fetch)
            .iter()
            .filter(|p| *p == "/api/v1/blog_posts/d1")
            .count()
    };

    pop_to("/feed");
    assert!(
        wait_for(|| d1(&fetch) == 2).await,
        "leave {:?}",
        logged(&fetch)
    );
    pop_to(EDITOR_D1);
    pause().await;
    assert_eq!(d1(&fetch), 2, "{:?}", logged(&fetch));

    release_fetch();
    // 다른 테스트가 남긴 Router도 popstate를 받아 같은 글을 불러오므로 하한만 본다.
    assert!(
        wait_for(|| d1(&fetch) >= 3).await,
        "reopen {:?}",
        logged(&fetch)
    );
    wait_until(|| exists(&container, "lexxy-editor")).await;
}

/// 발행이 지금 내용을 저장했으므로 상세로 이동할 때 떠날 때의 저장을 보내지 않는다.
/// 첫 발행은 slug를 바꾸므로 예전 slug로 보낸 PATCH는 404가 되어 실패 알림까지 띄웠다.
#[wasm_bindgen_test]
async fn blog_editor_publish_success_skips_leave_save() {
    let _fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        (
            "PATCH /api/v1/blog_posts/d1/publish",
            200,
            r#"{"id":"new-slug","permalink":"/@john/blog/new-slug"}"#.into(),
        ),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    edit_body(&container, "<p>발행할 본문</p>");

    button_with_text(&container, "발행").click();
    wait_until(|| current_url(&window()) == "/@john/blog/new-slug").await;
    pause().await;

    assert_eq!(
        requests_with_prefix("PATCH /api/v1/blog_posts/d1 "),
        0,
        "{:?}",
        writes()
    );
    assert!(!page_text(&container).contains(LEAVE_SAVE_FAILED));
}

/// 발행 응답이 오기 전에 떠나면 화면을 되돌리지 않고 결과만 알린다.
#[wasm_bindgen_test]
async fn blog_editor_publish_finishing_after_leave_notifies() {
    let _fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        (
            "PATCH /api/v1/blog_posts/d1/publish",
            200,
            r#"{"id":"d1","permalink":"/@john/blog/d1"}"#.into(),
        ),
    ]);
    hold_fetch("PATCH /api/v1/blog_posts/d1/publish");
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    edit_body(&container, "<p>발행할 본문</p>");
    button_with_text(&container, "발행").click();
    wait_until(|| requests_with_prefix("PATCH /api/v1/blog_posts/d1/publish") == 1).await;
    // 발행 중에는 본문 입력을 키보드까지 막는다.
    assert!(exists(&container, "[inert] lexxy-editor"));

    pop_to("/feed");
    pause().await;
    release_fetch();

    wait_until(|| page_text(&container).contains("글을 발행했습니다.")).await;
    assert_eq!(current_url(&window()), "/feed");
    // 발행이 보낸 내용을 떠날 때 다시 보내지 않는다.
    pause().await;
    assert_eq!(
        requests_with_prefix("PATCH /api/v1/blog_posts/d1 "),
        0,
        "{:?}",
        writes()
    );
    assert!(!page_text(&container).contains(LEAVE_SAVE_FAILED));
}

/// 발행 요청이 나간 뒤 떠났는데 발행이 실패하면, 그 내용을 한 번 저장하고 발행 실패를 알린다.
/// 발행이 끝나기 전에 같은 글을 다시 열면 발행과 그 저장이 끝난 뒤에 불러온다.
#[wasm_bindgen_test]
async fn blog_editor_publish_failing_after_leave_saves_content() {
    let fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        (
            "PATCH /api/v1/blog_posts/d1/publish",
            500,
            r#"{"error":"x"}"#.into(),
        ),
        ("PATCH /api/v1/blog_posts/d1", 200, SAVED_D1.into()),
    ]);
    hold_fetch("PATCH /api/v1/blog_posts/d1/publish");
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    edit_body(&container, "<p>발행 실패할 본문</p>");
    button_with_text(&container, "발행").click();
    wait_until(|| requests_with_prefix("PATCH /api/v1/blog_posts/d1/publish") == 1).await;
    let gets = |fetch: &FetchMock| {
        logged(fetch)
            .iter()
            .filter(|p| *p == "/api/v1/blog_posts/d1")
            .count()
    };

    pop_to("/feed");
    wait_until(|| !exists(&container, "lexxy-editor")).await;
    pop_to(EDITOR_D1);
    pause().await;
    assert_eq!(gets(&fetch), 1, "{:?}", logged(&fetch));

    release_fetch();
    let saved =
        r#"PATCH /api/v1/blog_posts/d1 {"post":{"title":"제목","body":"<p>발행 실패할 본문</p>"}}"#
            .to_string();
    assert!(
        wait_for(|| writes().contains(&saved)).await,
        "{:?}",
        writes()
    );
    wait_until(|| page_text(&container).contains("글을 발행하지 못했습니다.")).await;
    assert!(!page_text(&container).contains(LEAVE_SAVE_FAILED));
    // 다른 테스트가 남긴 Router도 popstate를 받아 같은 글을 불러오므로 하한만 본다.
    assert!(wait_for(|| gets(&fetch) >= 3).await, "{:?}", logged(&fetch));
}

/// 편집기에 머문 채 발행이 실패하면 그 내용을 다시 저장 대기로 돌려, 떠날 때 저장한다.
#[wasm_bindgen_test]
async fn blog_editor_publish_failure_keeps_content_unsaved() {
    let _fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        (
            "PATCH /api/v1/blog_posts/d1/publish",
            500,
            r#"{"error":"x"}"#.into(),
        ),
        ("PATCH /api/v1/blog_posts/d1", 200, SAVED_D1.into()),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    edit_body(&container, "<p>발행 실패할 본문</p>");
    button_with_text(&container, "발행").click();
    wait_until(|| exists(&container, "[role=alert] li")).await;
    assert_eq!(editor_status(&container), "저장 대기 중");

    pop_to("/feed");

    let saved =
        r#"PATCH /api/v1/blog_posts/d1 {"post":{"title":"제목","body":"<p>발행 실패할 본문</p>"}}"#
            .to_string();
    assert!(
        wait_for(|| writes().contains(&saved)).await,
        "{:?}",
        writes()
    );
}

/// 앞 저장을 기다리던 발행은 떠나면 보내지 않고, 발행하지 못했다고 알린다.
#[wasm_bindgen_test]
async fn blog_editor_publish_cancelled_by_leave_alerts() {
    let fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        ("PATCH /api/v1/blog_posts/d1", 200, SAVED_D1.into()),
    ]);
    hold_fetch("PATCH /api/v1/blog_posts/d1");
    let (container, _mounted) = render_editor(EDITOR_D1, 20);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    edit_body(&container, "<p>발행 전 본문</p>");
    wait_until(|| requests_with_prefix("PATCH /api/v1/blog_posts/d1 ") == 1).await;
    button_with_text(&container, "발행").click();
    leptos::task::tick().await;

    pop_to("/feed");
    release_fetch();

    assert!(
        wait_for(|| page_text(&container).contains("글을 발행하지 못했습니다.")).await,
        "{} {:?}",
        page_text(&container),
        logged(&fetch)
    );
    pause().await;
    assert!(
        !logged(&fetch).iter().any(|p| p.ends_with("/publish")),
        "{:?}",
        logged(&fetch)
    );
}

fn other_editor_json() -> String {
    let mut other: serde_json::Value = serde_json::from_str(&editor_json()).unwrap();
    other["id"] = "d2".into();
    other["title"] = "다른 글".into();
    other.to_string()
}

/// 앞 글의 오류는 다음 글을 불러오는 동안 남지 않는다(#1308 리뷰).
#[wasm_bindgen_test]
async fn blog_editor_hides_previous_error_while_loading_next_post() {
    let _fetch = mock_fetch_status(&[
        ("/api/v1/blog_posts/d1", 500, r#"{"error":"boom"}"#.into()),
        ("/api/v1/blog_posts/d2", 200, other_editor_json()),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "[role=alert]")).await;

    hold_fetch("GET /api/v1/blog_posts/d2");
    pop_to("/blog_posts/d2/edit");
    wait_until(|| exists(&container, "[role=status].appear-delayed")).await;
    assert!(!exists(&container, "[role=alert]"));

    release_fetch();
    wait_until(|| {
        exists(&container, "input[type=text]")
            && area_value(&container, "input[type=text]") == "다른 글"
    })
    .await;
}

/// d1 → d2 → d1로 오가는 동안 늦게 온 d2 응답이 다시 연 d1 편집기를 지우지 않는다(#1308 리뷰).
#[wasm_bindgen_test]
async fn blog_editor_ignores_late_response_of_previous_visit() {
    let _fetch = mock_fetch(&[
        ("/api/v1/blog_posts/d1", editor_json()),
        ("/api/v1/blog_posts/d2", other_editor_json()),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;

    hold_fetch("GET /api/v1/blog_posts/d2");
    pop_to("/blog_posts/d2/edit");
    wait_until(|| {
        fetch_requests()
            .iter()
            .any(|request| request.starts_with("GET /api/v1/blog_posts/d2"))
    })
    .await;
    pop_to(EDITOR_D1);
    leptos::task::tick().await;
    // 지금 방문의 d1 응답 전에는 첫 방문의 d1 결과로 편집기를 열지 않는다(늦게 온 d2가 그 편집기를 지운다).
    assert!(!exists(&container, "lexxy-editor"));
    assert!(exists(&container, "[role=status].appear-delayed"));

    release_fetch();
    wait_until(|| exists(&container, "lexxy-editor")).await;
    let editor = container.query_selector("lexxy-editor").unwrap().unwrap();
    let replaced = wait_for(|| {
        container
            .query_selector("lexxy-editor")
            .unwrap()
            .is_none_or(|current| !current.is_same_node(Some(&editor)))
    })
    .await;
    assert!(!replaced, "d1 편집기가 다시 만들어지거나 사라졌다");
    assert_eq!(area_value(&container, "input[type=text]"), "제목");
}

// --- 기능 토글(`config.features`) ---

fn not_found_shown(container: &web_sys::HtmlElement) -> bool {
    container
        .text_content()
        .unwrap_or_default()
        .contains("찾을 수 없는 페이지입니다.")
}

#[wasm_bindgen_test]
async fn federation_off_turns_feed_routes_into_not_found() {
    let _features = set_features(false, true);
    let post_thread = include_str!("../contract/post_thread.json").to_string();
    let feed = include_str!("../contract/feed.json").to_string();
    for path in ["/feed", "/posts/short-post"] {
        // 200 응답이 준비돼 있어도 게이트가 API를 호출하지 않고 즉시 NotFound를 그려야 한다.
        let fetch = mock_fetch(&[
            ("/api/v1/feed", feed.clone()),
            ("/api/v1/posts/short-post", post_thread.clone()),
        ]);
        let container = render_app(path);
        wait_until(|| not_found_shown(&container)).await;
        pause().await;
        assert!(!exists(&container, "#post_form"), "{path}");
        assert!(
            logged(&fetch).is_empty(),
            "{path}에서 게이트가 API 호출을 막지 못했습니다: {:?}",
            logged(&fetch)
        );
    }
}

#[wasm_bindgen_test]
async fn blog_off_turns_blog_routes_into_not_found() {
    let _features = set_features(true, false);
    for path in [
        "/account/blog",
        "/blog_posts/new",
        "/blog_posts/d1/edit",
        "/@john/blog/lf-published",
    ] {
        // 200 응답이 준비돼 있어도 게이트가 API를 호출하지 않고 즉시 NotFound를 그려야 한다.
        let fetch = mock_fetch(&[
            (BLOG_POSTS_API, blog_posts_json()),
            ("/api/v1/blog_posts/d1", editor_json()),
            (
                "/api/v1/users/john/blog/lf-published",
                blog_thread_json(false),
            ),
        ]);
        let container = render_app(path);
        wait_until(|| not_found_shown(&container)).await;
        pause().await;
        assert!(!exists(&container, "lexxy-editor"), "{path}");
        assert!(
            logged(&fetch).is_empty(),
            "{path}에서 게이트가 API 호출을 막지 못했습니다: {:?}",
            logged(&fetch)
        );
    }
}

/// 빈 관리 목록에서도 피드 설정과 관계없이 새 블로그 글을 시작할 수 있다.
#[wasm_bindgen_test]
async fn blog_manage_new_post_link_is_independent_of_feed() {
    let _fetch = mock_fetch(&[(
        BLOG_POSTS_API,
        r#"{"drafts":[],"published":[],"trash":[]}"#.into(),
    )]);
    for federation in [true, false] {
        let _features = set_features(federation, true);
        for (locale, label) in [
            (Locale::Ko, "새 블로그 글 작성"),
            (Locale::Ja, "ブログ記事を新規作成"),
        ] {
            let (container, _mounted) = mount_routes("/account/blog", NO_AUTOSAVE, move || {
                provide_context(Arc::new(I18n::new(locale)));
            });
            wait_until(|| exists(&container, "h2")).await;
            assert_eq!(
                text(&container, r#"a[href="/blog_posts/new"]"#),
                label,
                "federation={federation}, locale={locale:?}"
            );
        }
    }
}

#[wasm_bindgen_test]
async fn blog_off_has_no_new_post_link_regardless_of_feed() {
    for federation in [true, false] {
        let _features = set_features(federation, false);
        let fetch = mock_fetch(&[]);
        let (container, _mounted) = mount_routes("/account/blog", NO_AUTOSAVE, || {});
        wait_until(|| not_found_shown(&container)).await;
        assert!(!exists(&container, r#"a[href="/blog_posts/new"]"#));
        assert!(logged(&fetch).is_empty());
    }
}

#[wasm_bindgen_test]
fn federation_off_hides_header_feed_link() {
    let _features = set_features(false, true);
    let account: Account = serde_json::from_str(include_str!("../contract/account.json")).unwrap();
    let container = account_container(AccountState::User(account));
    assert!(!exists(&container, r#"a[href="/feed"]"#));
    assert!(exists(&container, r#"a[href="/articles/new"]"#));
    // 로딩 자리도 피드 칸을 잡지 않는다.
    let loading = account_container(AccountState::LoadingUser);
    let text = loading.text_content().unwrap_or_default();
    assert!(text.contains("글 등록") && !text.contains("피드"));
}

/// 부스트는 연합 기능이라 숨기고, 연합 없이도 쓰는 좋아요·답글은 남긴다.
#[wasm_bindgen_test]
fn federation_off_hides_boost_but_keeps_like_and_reply() {
    let _features = set_features(false, true);
    let thread: serde_json::Value =
        serde_json::from_str(include_str!("../contract/post_thread.json")).unwrap();
    let post: news_spa::types::Post = serde_json::from_value(thread["root"].clone()).unwrap();
    let on_reply = Callback::new(|_: u64| {});
    let container = render(move || view! { <PostCard post on_reply=Some(on_reply) /> });
    let buttons = container
        .query_selector_all("button[aria-pressed]")
        .unwrap();
    assert_eq!(buttons.length(), 1);
    let label = buttons.item(0).unwrap().text_content().unwrap();
    assert!(label.starts_with("좋아요"), "{label}");
    assert!(exists(&container, "button[data-reply]"));
}

/// 기사 상세에서도 부스트만 숨기고, 남은 좋아요는 그대로 요청에 성공한다.
#[wasm_bindgen_test]
async fn federation_off_article_show_hides_boost_and_like_still_works() {
    let _features = set_features(false, true);
    let _fetch = mock_fetch_status(&[
        (
            "/api/v1/articles/ruby-3-4-features",
            200,
            include_str!("../contract/article_show.json").into(),
        ),
        (
            "/api/v1/articles/ruby-3-4-features/like",
            200,
            r#"{"liked":true,"likes_count":1}"#.into(),
        ),
    ]);
    let container = render_app("/articles/ruby-3-4-features");
    let reactions = "article button[aria-pressed]";
    wait_until(|| exists(&container, reactions)).await;
    let labels = texts(&container, reactions);
    assert_eq!(labels.len(), 1, "{labels:?}");
    assert!(labels[0].contains("좋아요"), "{labels:?}");

    click(&container, reactions);
    wait_until(|| exists(&container, "article button[aria-pressed=true]")).await;
    assert_eq!(writes(), ["POST /api/v1/articles/ruby-3-4-features/like "]);
}

/// 원격 작성자는 이름만 남기고 `/actors/:id`로 잇지 않는다.
#[wasm_bindgen_test]
fn federation_off_remote_author_is_plain_text() {
    let _features = set_features(false, true);
    let thread: serde_json::Value = serde_json::from_str(&short_thread_json()).unwrap();
    let remote = thread["replies"].as_array().unwrap().last().unwrap();
    let post: news_spa::types::Post = serde_json::from_value(remote.clone()).unwrap();
    let container = render(move || view! { <PostCard post /> });
    assert!(container.text_content().unwrap().contains("원격 작성자"));
    assert!(!exists(&container, r#"a[href^="/actors/"]"#));
}

/// 본인 프로필: 팔로우 검색·팔로워/팔로잉 수·연합 주소와 해당 탭을 숨기고, 설정 링크와 좋아요 탭은 남긴다.
#[wasm_bindgen_test]
async fn federation_off_own_profile_hides_follow_and_handle() {
    let _features = set_features(false, true);
    let _fetch = mock_fetch(&[
        ("/api/v1/users/john", profile_json(true)),
        ("/api/v1/users/john/comments?page=1", EMPTY_ACTIVITY.into()),
    ]);
    let container = render_app("/@john");
    wait_until(|| exists(&container, "h1") && exists(&container, "a[data-state]")).await;
    let tabs: Vec<String> = profile_tabs(&container)
        .into_iter()
        .map(|(label, _, _)| label)
        .collect();
    assert_eq!(tabs, ["댓글", "블로그", "좋아요"]);
    assert!(exists(&container, r#"a[href="/account/edit"]"#));
    for hidden in [
        r#"a[href="/actors/lookup"]"#,
        "[data-profile-counts]",
        "[data-fediverse]",
    ] {
        assert!(!exists(&container, hidden), "{hidden}");
    }
}

#[wasm_bindgen_test]
async fn federation_off_profile_skips_posts_and_boosts_and_opens_comments() {
    let _features = set_features(false, true);
    let _fetch = mock_fetch(&[
        ("/api/v1/users/john", profile_json(false)),
        ("/api/v1/users/john/comments?page=1", EMPTY_ACTIVITY.into()),
    ]);
    let container = render_app("/@john");
    wait_until(|| exists(&container, "a[data-state]")).await;
    let tabs: Vec<String> = profile_tabs(&container)
        .into_iter()
        .map(|(label, _, _)| label)
        .collect();
    assert_eq!(tabs, ["댓글", "블로그"]);
    assert_eq!(text(&container, "a[data-state=active]"), "댓글");
}

#[wasm_bindgen_test]
async fn blog_off_profile_skips_blog_tab() {
    let _features = set_features(true, false);
    let container = rendered_profile(false).await;
    let tabs: Vec<String> = profile_tabs(&container)
        .into_iter()
        .map(|(label, _, _)| label)
        .collect();
    assert_eq!(tabs, ["글", "댓글", "부스트"]);
}

#[wasm_bindgen_test]
fn blog_off_hides_recent_blog_posts_sidebar() {
    let _features = set_features(true, false);
    let posts = sidebar().recent_blog_posts;
    let container = render(move || view! { <RecentBlogPostsSidebar posts /> });
    assert!(!exists(&container, "aside"));
}

#[wasm_bindgen_test]
async fn blog_off_composer_has_no_blog_button() {
    let _features = set_features(true, false);
    let (container, _observer, _navigated, _fetch) =
        open_composer((201, String::new()), (201, String::new())).await;
    assert!(exists(&container, "#post_form"));
    assert!(!exists(&container, "#post_blog"));
}

#[wasm_bindgen_test]
async fn blog_off_account_edit_hides_blog_link() {
    let _features = set_features(true, false);
    let _fetch = edit_fetch(ACCOUNT_JSON.into(), 200, REDIRECT_ACCOUNT_EDIT);
    let (container, _navigated) = render_login("/account/edit");
    wait_until(|| exists(&container, EDIT_FORM)).await;
    assert!(!exists(&container, r#"a[href="/account/blog"]"#));
}

/// 연합만 끈 서비스: 블로그 상세·편집기의 뒤로 링크는 꺼진 `/feed` 대신 블로그 쪽으로 간다(ko·ja).
/// `author_username`이 없는 비정상 응답에서는 라벨과 목적지가 어긋나지 않도록 링크를 숨긴다.
#[wasm_bindgen_test]
async fn federation_off_blog_pages_link_back_to_blog() {
    let _features = set_features(false, true);
    let _fetch = mock_fetch(&[(
        "/api/v1/users/john/blog/lf-published",
        blog_thread_json(false),
    )]);
    for (locale, blog_label, manage_label) in [
        (Locale::Ko, "블로그로 돌아가기", "블로그 글 관리로 돌아가기"),
        (Locale::Ja, "ブログに戻る", "ブログ記事の管理に戻る"),
    ] {
        let (container, _mounted) =
            mount_routes("/@john/blog/lf-published", NO_AUTOSAVE, move || {
                provide_context(Arc::new(I18n::new(locale)));
            });
        wait_until(|| exists(&container, "article h1")).await;
        assert!(!exists(&container, r#"a[href="/feed"]"#));
        assert_eq!(
            text(&container, r#"a[href="/@john/blog"]"#),
            blog_label,
            "locale={locale:?}"
        );

        let (editor, _mounted) = mount_routes("/blog_posts/new", NO_AUTOSAVE, move || {
            provide_context(Arc::new(I18n::new(locale)));
        });
        wait_until(|| exists(&editor, "lexxy-editor")).await;
        assert!(!exists(&editor, r#"a[href="/feed"]"#));
        assert_eq!(
            text(&editor, r#"a[href="/account/blog"]"#),
            manage_label,
            "locale={locale:?}"
        );
    }

    let mut missing_author: serde_json::Value =
        serde_json::from_str(&blog_thread_json(false)).unwrap();
    missing_author["root"]["author_username"] = serde_json::Value::Null;
    let _fetch = mock_fetch(&[(
        "/api/v1/users/john/blog/lf-published",
        missing_author.to_string(),
    )]);
    let container = render_post_show("/@john/blog/lf-published");
    wait_until(|| exists(&container, "article h1")).await;
    assert!(!exists(&container, r#"a[href="/"]"#));
    assert!(!exists(&container, r#"a[href="/feed"]"#));
}

/// 연합 비활성 시 편집기에서 관리 목록으로 돌아가면, 떠날 때의 저장(PATCH)이 끝난 뒤에 목록을 조회한다.
#[wasm_bindgen_test]
async fn federation_off_blog_editor_back_to_manage_waits_for_leave_save() {
    let _features = set_features(false, true);
    let _fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        ("PATCH /api/v1/blog_posts/d1", 200, SAVED_D1.into()),
        ("GET /api/v1/blog_posts", 200, blog_posts_json()),
    ]);
    let (container, _mounted) = render_editor(EDITOR_D1, NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    assert!(exists(&container, r#"a[href="/account/blog"]"#));
    input_text(&title_input(&container), "고친 제목");
    hold_fetch("PATCH /api/v1/blog_posts/d1");

    pop_to("/account/blog");
    wait_until(|| requests_with_prefix("PATCH /api/v1/blog_posts/d1 ") == 1).await;
    pause().await;
    let list_gets = || {
        fetch_requests()
            .iter()
            .filter(|req| *req == "GET /api/v1/blog_posts ")
            .count()
    };
    assert_eq!(
        list_gets(),
        0,
        "저장 완료 전에 관리 목록을 조회했습니다: {:?}",
        fetch_requests()
    );

    release_fetch();
    wait_until(|| exists(&container, "h2")).await;
    assert!(list_gets() >= 1, "{:?}", fetch_requests());
}

/// 새 글 초안에서 자동저장 전 관리 목록으로 돌아가도 생성(POST)이 끝난 뒤에 목록을 조회한다.
#[wasm_bindgen_test]
async fn blog_editor_new_draft_back_to_manage_waits_for_leave_save() {
    let _features = set_features(false, true);
    let _fetch = mock_fetch_status(&[
        ("POST /api/v1/blog_posts", 201, SAVED_D1.into()),
        ("GET /api/v1/blog_posts", 200, blog_posts_json()),
    ]);
    let (container, _mounted) = render_editor("/blog_posts/new", NO_AUTOSAVE);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    assert!(exists(&container, r#"a[href="/account/blog"]"#));
    input_text(&title_input(&container), "새 초안");
    hold_fetch("POST /api/v1/blog_posts");

    pop_to("/account/blog");
    wait_until(|| requests_with_prefix("POST /api/v1/blog_posts ") == 1).await;
    pause().await;
    let list_gets = || {
        fetch_requests()
            .iter()
            .filter(|req| *req == "GET /api/v1/blog_posts ")
            .count()
    };
    assert_eq!(
        list_gets(),
        0,
        "생성 완료 전에 관리 목록을 조회했습니다: {:?}",
        fetch_requests()
    );

    release_fetch();
    wait_until(|| exists(&container, "h2")).await;
    assert!(list_gets() >= 1, "{:?}", fetch_requests());
}

/// 연합이 꺼진 경우 댓글·좋아요 목록의 `/posts/...` 링크는 숨기되 기사 미리보기와 활성 블로그 상세 링크는 유지한다.
#[wasm_bindgen_test]
async fn federation_off_profile_hides_post_permalinks_but_keeps_article_and_blog_links() {
    let _features = set_features(false, true);
    let likes_json = include_str!("../contract/profile_likes.json").to_string();
    let blog_post: serde_json::Value =
        serde_json::from_str(include_str!("../contract/blog_thread.json")).unwrap();
    let blog_list_json = serde_json::json!({
        "items": [{ "kind": "post", "post": blog_post["root"] }],
        "page": 1,
        "pages": 1,
        "count": 1
    })
    .to_string();
    let _fetch = mock_fetch(&[
        ("/api/v1/users/john", profile_json(true)),
        ("/api/v1/users/john/comments?page=1", likes_json.clone()),
        ("/api/v1/users/john/likes?page=1", likes_json),
        ("/api/v1/users/john/blog?page=1", blog_list_json),
    ]);

    for path in ["/@john", "/@john/likes"] {
        let container = render_app(path);
        wait_until(|| exists(&container, "#post_1019006641")).await;
        assert!(
            !exists(&container, r#"a[href="/posts/bjmmyfgsxmk3gwwrjkgeba"]"#),
            "{path}에 비활성 /posts 링크가 남았습니다"
        );
        assert!(exists(&container, "#post_1019006641 time"), "{path}");
        assert!(
            exists(&container, r#"a[href="/articles/ruby-3-4-features"]"#),
            "{path}의 기사 미리보기 링크가 사라졌습니다"
        );
    }

    let blog_container = render_app("/@john/blog");
    wait_until(|| exists(&blog_container, r#"a[href="/@john/blog/lf-published"]"#)).await;
    assert!(exists(
        &blog_container,
        r#"a[href="/@john/blog/lf-published"] time"#
    ));
}

/// 블로그가 꺼진 경우 `PostCard`의 블로그 상세 링크는 숨기고 제목·시각은 평문으로 그린다.
#[wasm_bindgen_test]
fn blog_off_post_card_hides_blog_permalink_links() {
    let _features = set_features(true, false);
    let thread: serde_json::Value =
        serde_json::from_str(include_str!("../contract/blog_thread.json")).unwrap();
    let post: news_spa::types::Post = serde_json::from_value(thread["root"].clone()).unwrap();
    let container = render(move || view! { <PostCard post /> });
    assert!(!exists(&container, r#"a[href="/@john/blog/lf-published"]"#));
    assert!(exists(&container, "h2"));
    assert!(exists(&container, "time"));
}

/// 새 글 생성 자동저장이 진행 중일 때 추가 입력 후 관리 목록으로 떠나면(`Leave::Unsavable`),
/// 경고를 띄우면서도 진행 중인 생성(POST)이 끝난 뒤에 관리 목록을 조회한다.
#[wasm_bindgen_test]
async fn leave_unsavable_still_waits_for_in_flight_create_before_manage_list() {
    let _features = set_features(false, true);
    let _fetch = mock_fetch_status(&[
        ("POST /api/v1/blog_posts", 201, SAVED_D1.into()),
        ("GET /api/v1/blog_posts", 200, blog_posts_json()),
    ]);
    let (container, _mounted) = render_editor("/blog_posts/new", 20);
    wait_until(|| exists(&container, "lexxy-editor")).await;
    hold_fetch("POST /api/v1/blog_posts");
    input_text(&title_input(&container), "첫 제목");
    wait_until(|| requests_with_prefix("POST /api/v1/blog_posts ") == 1).await;
    // 생성 요청이 진행 중일 때 추가 입력을 해 Leave::Unsavable 경로를 태운다.
    input_text(&title_input(&container), "첫 제목 + 추가");

    pop_to("/account/blog");
    wait_until(|| exists(&container, "[role=alert]")).await;
    pause().await;
    let list_gets = || {
        fetch_requests()
            .iter()
            .filter(|req| *req == "GET /api/v1/blog_posts ")
            .count()
    };
    assert_eq!(
        list_gets(),
        0,
        "진행 중 생성이 끝나기 전에 관리 목록을 조회했습니다: {:?}",
        fetch_requests()
    );

    release_fetch();
    wait_until(|| exists(&container, "h2")).await;
    assert!(list_gets() >= 1, "{:?}", fetch_requests());
}

/// 편집기 이탈 저장이 상한 시간을 넘겨도 블로그 관리 목록이 무한 로딩에 묶이지 않고 조회를 진행한다.
#[wasm_bindgen_test]
async fn blog_manage_proceeds_when_leave_save_exceeds_wait_limit() {
    let _features = set_features(false, true);
    let _fetch = mock_fetch_status(&[
        ("GET /api/v1/blog_posts/d1", 200, editor_json()),
        ("PATCH /api/v1/blog_posts/d1", 200, SAVED_D1.into()),
        ("GET /api/v1/blog_posts", 200, blog_posts_json()),
    ]);
    let (container, _mounted) = mount_routes(EDITOR_D1, NO_AUTOSAVE, || {
        provide_context(LeaveSaveWaitLimit(100));
    });
    wait_until(|| exists(&container, "lexxy-editor")).await;
    input_text(&title_input(&container), "느린 저장");
    hold_fetch("PATCH /api/v1/blog_posts/d1");

    pop_to("/account/blog");
    wait_until(|| requests_with_prefix("PATCH /api/v1/blog_posts/d1 ") == 1).await;
    // PATCH 응답을 풀지 않아도 대기 상한(100ms)을 넘기면 관리 목록을 불러와야 한다.
    wait_until(|| exists(&container, "h2")).await;
    assert!(
        fetch_requests()
            .iter()
            .any(|req| req == "GET /api/v1/blog_posts "),
        "{:?}",
        fetch_requests()
    );
    release_fetch();
    // 붙잡았던 저장이 가드를 풀 때까지 기다려 다음 테스트의 등록과 섞이지 않게 한다.
    wait_until(|| !leave_saves_pending_for_tests()).await;
}

/// 꺼진 프로필 탭으로 클라이언트 이동해도 서버 전체 새로고침(`ServerFallback`) 없이 즉시 NotFound를 그린다.
#[wasm_bindgen_test]
async fn disabled_profile_tabs_render_not_found_without_server_fallback() {
    for (federation, blog, target) in [
        (false, true, "/@john/posts"),
        (false, true, "/@john/boosts"),
        (false, true, "/@john/followers"),
        (false, true, "/@john/following"),
        (true, false, "/@john/blog"),
    ] {
        let _features = set_features(federation, blog);
        let fetch = mock_fetch(&[
            ("/api/v1/users/john", profile_json(false)),
            ("/api/v1/users/john/posts?page=1", EMPTY_ACTIVITY.into()),
            ("/api/v1/users/john/boosts?page=1", EMPTY_ACTIVITY.into()),
            ("/api/v1/users/john/blog?page=1", EMPTY_ACTIVITY.into()),
        ]);
        set_url("/about");
        let navigated = RwSignal::new(None::<String>);
        // 초기 경로는 `/about`으로 두고 `use_navigate`로 클라이언트 이동해
        // ServerFallback이 실행되면 반드시 `ServerNavigate`가 기록되게 한다.
        let container = render(move || {
            provide_context(ServerNavigate(navigated));
            view! {
                <leptos_router::components::Router>
                    <FlashMessages />
                    <button id="go-disabled" on:click=move |_| leptos_router::hooks::use_navigate()(target, Default::default())>"go"</button>
                    <AppRoutes />
                </leptos_router::components::Router>
            }
        });
        click(&container, "#go-disabled");
        wait_until(|| not_found_shown(&container)).await;
        pause().await;
        assert_eq!(
            navigated.get_untracked(),
            None,
            "{target}이 ServerFallback으로 새었습니다"
        );
        assert!(
            logged(&fetch).is_empty(),
            "{target}에서 프로필 API가 호출되었습니다: {:?}",
            logged(&fetch)
        );
    }
}

/// `federation`·`blog` 둘 다 꺼진 조합에서도 프로필 댓글 탭은 동작하고 두 기능 라우트는 모두 NotFound다.
#[wasm_bindgen_test]
async fn both_features_off_keeps_comments_tab_and_blocks_feed_and_blog() {
    let _features = set_features(false, false);
    let _fetch = mock_fetch(&[
        ("/api/v1/users/john", profile_json(false)),
        ("/api/v1/users/john/comments?page=1", EMPTY_ACTIVITY.into()),
    ]);
    let container = render_app("/@john");
    wait_until(|| exists(&container, "a[data-state]")).await;
    let tabs: Vec<String> = profile_tabs(&container)
        .into_iter()
        .map(|(label, _, _)| label)
        .collect();
    assert_eq!(tabs, ["댓글"]);
    assert_eq!(text(&container, "a[data-state=active]"), "댓글");

    for path in ["/feed", "/account/blog", "/@john/posts", "/@john/blog"] {
        let fetch = mock_fetch(&[]);
        let blocked = render_app(path);
        wait_until(|| not_found_shown(&blocked)).await;
        pause().await;
        assert!(logged(&fetch).is_empty(), "{path}: {:?}", logged(&fetch));
    }
}

/// `TEST_FEATURES` 우회 없이 셸 `meta[name=spa-config]`에 실린 `features`가 실제 `App` 부팅에 적용된다.
#[wasm_bindgen_test]
async fn inline_config_features_apply_without_test_override() {
    let _meta = InlineConfig::install(
        r#"{"service_name":"Blogless","logo_url":null,"login_url":"/login","api_base":"/api/v1","features":{"federation":false,"blog":false}}"#,
    );
    set_url("/feed");
    let fetch = mock_fetch(&[
        ("/spa-assets/config.json", INLINE_CONFIG.to_string()),
        ("/api/v1/account", ACCOUNT_JSON.into()),
        ("/api/v1/feed", include_str!("../contract/feed.json").into()),
    ]);
    let container: web_sys::HtmlElement = document()
        .create_element("section")
        .unwrap()
        .unchecked_into();
    document().body().unwrap().append_child(&container).unwrap();
    // `App` 안의 `track_history_navigation`이 전역 window 리스너를 등록하므로 `mount_app`과 같이 forget한다.
    leptos::mount::mount_to(container.clone(), App).forget();
    wait_until(|| not_found_shown(&container)).await;
    pause().await;
    assert!(!requested_config_json(&fetch), "{:?}", logged(&fetch));
    // 피드 링크와 같은 자리(로그인 메뉴)가 그려진 뒤에야 링크가 없다는 단언이 의미를 갖는다.
    wait_until(|| exists(&container, r#"#site-menu a[href="/articles/new"]"#)).await;
    assert!(!exists(&container, r#"#site-menu a[href="/feed"]"#));
    assert!(
        !logged(&fetch).iter().any(|path| path == "/api/v1/feed"),
        "{:?}",
        logged(&fetch)
    );
}

/// `config.json`의 `service_name`, `home_heading`, `search.google_cse_id`, `docs`가
/// 홈 제목·검색 탭·정적 문서에 반영된다.
#[wasm_bindgen_test]
async fn custom_brand_config_overrides_search_home_and_static_docs() {
    let custom_config = Arc::new(
        Config::parse(
            r#"{
                "service_name": "Swift-News",
                "logo_url": null,
                "login_url": "/login",
                "api_base": "/api/v1",
                "home_heading": { "ko": "Swift 개발자를 위한 한국어 AI 뉴스" },
                "search": { "google_cse_id": null },
                "docs": {
                    "overrides": {
                        "docs.about.lead": "Swift 생태계 소식을 매일 전합니다."
                    },
                    "contacts": [
                        {
                            "prefix": "GitHub: ",
                            "label": "stadia/swift-news",
                            "href": "https://github.com/stadia/swift-news"
                        }
                    ]
                }
            }"#,
        )
        .unwrap(),
    );

    // 1. 정적 문서: %{service_name} 치환, overrides, contacts 적용 (Ruby-News 흔적 없음)
    set_url("/about");
    let about: web_sys::HtmlElement = document()
        .create_element("section")
        .unwrap()
        .unchecked_into();
    document().body().unwrap().append_child(&about).unwrap();
    let about_cfg = custom_config.clone();
    let about_handle = leptos::mount::mount_to(about.clone(), move || {
        provide_context(Arc::new(I18n::new(Locale::Ko)));
        provide_context(about_cfg);
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <AppRoutes />
            </leptos_router::components::Router>
        }
    });
    leptos::task::tick().await;
    assert_eq!(texts(&about, "h1"), vec!["Swift-News 소개"]);
    assert_eq!(
        texts(&about, "header p"),
        vec!["Swift 생태계 소식을 매일 전합니다."]
    );
    let github = about
        .query_selector(r#"a[href="https://github.com/stadia/swift-news"]"#)
        .unwrap()
        .unwrap();
    assert_eq!(github.text_content().as_deref(), Some("stadia/swift-news"));
    assert!(
        about
            .query_selector(r#"a[href="https://ruby.social/@news_kr"]"#)
            .unwrap()
            .is_none()
    );
    drop(about_handle);
    about.remove();

    // 2. 홈 화면: home_heading이 h1.sr-only에 반영된다
    let feed: HomeFeed = serde_json::from_str(include_str!("../contract/home.json")).unwrap();
    let home: web_sys::HtmlElement = document()
        .create_element("section")
        .unwrap()
        .unchecked_into();
    document().body().unwrap().append_child(&home).unwrap();
    let home_cfg = custom_config.clone();
    let home_handle = leptos::mount::mount_to(home.clone(), move || {
        provide_context(Arc::new(I18n::new(Locale::Ko)));
        provide_context(home_cfg);
        view! {
            <leptos_router::components::Router>
                <HomeBody feed sidebar=Signal::stored(None) />
            </leptos_router::components::Router>
        }
    });
    assert_eq!(
        text(&home, "h1.sr-only"),
        "Swift 개발자를 위한 한국어 AI 뉴스"
    );
    drop(home_handle);
    home.remove();

    // 3. 검색 화면: google_cse_id=null이면 Google 탭이 숨고 ?source=google도 사이트 검색을 부른다
    let search_log = mock_fetch(&[
        (
            "/api/v1/articles/search?q=swift&page=1",
            include_str!("../contract/articles_search.json").into(),
        ),
        (
            "/api/v1/sidebar",
            include_str!("../contract/sidebar.json").into(),
        ),
    ]);
    set_url("/articles?search=swift&source=google");
    let search: web_sys::HtmlElement = document()
        .create_element("section")
        .unwrap()
        .unchecked_into();
    document().body().unwrap().append_child(&search).unwrap();
    let search_cfg = custom_config;
    let search_handle = leptos::mount::mount_to(search.clone(), move || {
        provide_context(Arc::new(I18n::new(Locale::Ko)));
        provide_context(search_cfg);
        view! {
            <leptos_router::components::Router>
                <FlashMessages />
                <AppRoutes />
            </leptos_router::components::Router>
        }
    });
    wait_until(|| exists(&search, "#articlesList")).await;
    assert!(
        search
            .query_selector(r#"[role="tablist"]"#)
            .unwrap()
            .is_none()
    );
    assert!(
        logged(&search_log)
            .iter()
            .any(|path| path == "/api/v1/articles/search?q=swift&page=1"),
        "{:?}",
        logged(&search_log)
    );
    drop(search_handle);
    search.remove();
}

/// 공용 버튼: 호출부가 준 속성·이벤트를 그대로 넘기고, 누르는 영역과 포커스 링은 DESIGN.md 기준을 지킨다.
#[wasm_bindgen_test]
async fn ui_button_forwards_attributes_and_keeps_touch_target() {
    let disabled = RwSignal::new(false);
    let clicks = RwSignal::new(0);
    let container = render(move || {
        view! {
            <Button class="w-full" size=ButtonSize::Lg attr:r#type="submit" attr:disabled=move || disabled.get()
                on:click=move |_| clicks.update(|n| *n += 1)>"저장"</Button>
            <a href="/back" class=button_class(ButtonVariant::Outline, ButtonSize::Md)>"뒤로"</a>
        }
    });
    let button: web_sys::HtmlElement = container
        .query_selector("button[type=submit]")
        .unwrap()
        .unwrap()
        .unchecked_into();
    assert_eq!(button.text_content().as_deref(), Some("저장"));
    let common = [
        "min-h-11",
        "rounded-md",
        "focus-visible:ring-2",
        "focus-visible:ring-offset-2",
    ];
    assert_classes(&button, &common);
    assert_classes(&button, &["bg-brand-solid", "text-base", "w-full"]);
    button.click();
    assert_eq!(clicks.get_untracked(), 1);

    disabled.set(true);
    wait_until(|| button.has_attribute("disabled")).await;

    let link = container.query_selector("a").unwrap().unwrap();
    assert_classes(&link, &common);
    assert_classes(&link, &["bg-surface", "border", "text-sm"]);
}

/// 공용 입력: 오류 테두리와 `aria-invalid`가 함께 바뀌고, `value` 신호와 양방향으로 묶인다.
#[wasm_bindgen_test]
async fn ui_input_reflects_invalid_state_and_binds_value() {
    let invalid = RwSignal::new(false);
    let value = RwSignal::new("처음".to_string());
    let container = render(move || {
        view! {
            <Label attr:r#for="bound">"이름"</Label>
            <Input invalid=invalid value=value attr:id="bound" attr:r#type="email" />
        }
    });
    assert_eq!(text(&container, "label[for=bound]"), "이름");
    let input = container.query_selector("#bound").unwrap().unwrap();
    assert_eq!(input.get_attribute("type").as_deref(), Some("email"));
    assert_classes(
        &input,
        &[
            "rounded-md",
            "px-3",
            "py-2",
            "min-h-11",
            "border-input",
            "focus-visible:ring-2",
            "focus-visible:ring-offset-2",
        ],
    );
    assert!(!input.has_attribute("aria-invalid"));
    wait_until(|| input_value(&container, "#bound") == "처음").await;

    fill_input(&container, "#bound", "입력");
    assert_eq!(value.get_untracked(), "입력");
    value.set(String::new());
    wait_until(|| input_value(&container, "#bound").is_empty()).await;

    invalid.set(true);
    wait_until(|| input.has_attribute("aria-invalid")).await;
    assert_eq!(input.get_attribute("aria-invalid").as_deref(), Some("true"));
    assert!(has_class(&input, "border-danger-text") && !has_class(&input, "border-input"));
}

/// `value`를 주지 않으면 비제어 입력이다. 처음 값은 속성으로 받고, 오류 상태가 바뀌어도 사용자가 쓴 값이 남는다.
#[wasm_bindgen_test]
async fn ui_input_without_value_signal_keeps_typed_text() {
    let invalid = RwSignal::new(false);
    let container =
        render(move || view! { <Input invalid=invalid attr:id="free" attr:value="기본" /> });
    assert_eq!(input_value(&container, "#free"), "기본");
    fill_input(&container, "#free", "고침");
    invalid.set(true);
    let input = container.query_selector("#free").unwrap().unwrap();
    wait_until(|| input.has_attribute("aria-invalid")).await;
    assert_eq!(input_value(&container, "#free"), "고침");
}

/// `selector`에 맞는 요소가 `count`개이고 모두 `classes`와 공용 기준(터치 영역 44px, 포커스 링 2px + offset)을 갖는지 본다.
fn assert_ui_controls(
    container: &web_sys::HtmlElement,
    selector: &str,
    count: u32,
    classes: &[&str],
) {
    let nodes = container.query_selector_all(selector).unwrap();
    assert_eq!(nodes.length(), count, "{selector}");
    for index in 0..count {
        let element: web_sys::Element = nodes.item(index).unwrap().unchecked_into();
        assert_classes(&element, classes);
        assert_classes(
            &element,
            &[
                "min-h-11",
                "rounded-md",
                "focus-visible:ring-2",
                "focus-visible:ring-offset-2",
            ],
        );
    }
}

const UI_INPUT: &[&str] = &["px-3", "py-2", "bg-app"];
const UI_BUTTON: &[&str] = &["px-4", "py-2", "font-medium"];

/// 가입·비밀번호 변경·계정 편집·기사 등록은 공용 입력과 버튼을 쓴다(#1512).
#[wasm_bindgen_test]
async fn account_and_article_forms_share_ui_controls() {
    let _fetch = mock_fetch_status(&[("/api/v1/account", 200, ACCOUNT_JSON.into())]);
    let (signup, _navigated) = render_login("/account/signup");
    let (password, _navigated) = render_login("/account/password");
    let (edit, _navigated) = render_login("/account/edit");
    let article = render_article_new();
    for (container, inputs, buttons) in [
        (&signup, 5, 1),
        (&password, 3, 2),
        (&edit, 5, 3),
        (&article, 1, 2),
    ] {
        let fields = "form input:not([type=checkbox]), form select";
        wait_until(|| container.query_selector_all(fields).unwrap().length() == inputs).await;
        assert_ui_controls(container, fields, inputs, UI_INPUT);
        let actions = "form button[type=submit], form a, a[href='/articles']";
        assert_ui_controls(container, actions, buttons, UI_BUTTON);
    }
}

/// 로그인·비밀번호 재설정·확인 메일·OAuth 가입도 공용 입력과 버튼을 쓴다(#1513).
#[wasm_bindgen_test]
async fn auth_forms_share_ui_controls() {
    let _meta = HeadMeta::login_shell(OAUTH_META);
    let _fetch = mock_fetch(&[(OAUTH_SIGNUP_ROUTE, oauth_signup_info())]);
    for (path, form, inputs, buttons) in [
        ("/login", LOGIN_FORM, 2, 3),
        ("/passwords/new", "#password_new_form", 1, 1),
        (
            "/passwords/edit?reset_password_token=t",
            "#password_edit_form",
            2,
            1,
        ),
        ("/confirmation/new", "#confirmation_new_form", 1, 1),
        ("/account/oauth-signup", OAUTH_SIGNUP_FORM, 3, 1),
    ] {
        let (container, _navigated) = render_login(path);
        wait_until(|| exists(&container, form)).await;
        let fields = format!("{form} input:not([type=hidden])");
        assert_ui_controls(&container, &fields, inputs, UI_INPUT);
        let actions = format!("{form} button[type=submit], {form} a");
        assert_ui_controls(&container, &actions, buttons, UI_BUTTON);
    }
}
