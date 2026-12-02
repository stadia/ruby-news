# SPA 1단계-C: 셸 서빙·경로 전환·댓글 작성·헤더·배포 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use rubypowers:subagent-driven-development (recommended) or rubypowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 검색어 없는 `/articles`, `/others`, `/tag/:keyword`, `/articles/:slug`를 Rails가 Leptos SPA 셸로 서빙한다. 셸의 `<head>`는 기존 레이아웃과 같은 meta·JSON-LD로 채운다. 그 밖에 다음을 갖춘다.

- 댓글 작성 경로(`comment_url`·`posts/new`)
- SPA 헤더의 로그인 상태 항목
- 배포 설정(`config/spa`)과 서비스 토큰 override 대비 검증
- Docker 빌드

**Architecture:**
- 새 `SpaController#show`가 셸을 만든다.
  - 빌드된 `public/spa-assets/index.html`을 읽는다.
  - `<!--HEAD-->` 자리에 `Views::Spa::Head`를 렌더링해 넣는다. 이 뷰는 기존 `Components::Layout::MetaTags`와 `StructuredData`를 재사용한다.
  - `<html lang>`을 `I18n.locale`로 바꾼다.
- meta 값은 1단계-A의 `SpaMeta` concern에서 가져온다. HTML 기사 상세와 meta API가 쓰는 것과 같은 값이다.
- SPA 경로는 `config/routes.rb`의 한 블록에 모은다. 그 블록을 지우면 기존 Phlex 화면이 그대로 돌아온다(롤백).
- 백엔드 고유 경로는 API 필드로만 SPA에 넘긴다. 댓글 작성은 `comment_url`, 헤더 링크는 `/account`의 `links`다. SPA는 이 경로를 하드코딩하지 않는다(스펙 "하나의 SPA, 여러 백엔드").

**Tech Stack:** Rails 8, Phlex, rswag, Minitest, Leptos 0.9 CSR, Trunk, Docker

**Spec:** `docs/rubypowers/specs/2026-12-01-rails-api-spa-split-design.md` — 이 Rails 앱의 구현, 셸 서빙, 서비스 설정, 댓글 작성 경로, CI·배포, 롤백과 정리, Decisions(1단계-C 검색·헤더)

**결정 (스펙 Decisions):**
- 검색은 Rails 화면 유지. 검색어가 있는 `/articles?search=…`는 기존 Phlex가 맡는다.
- SPA 헤더의 로그인 상태 항목을 이번에 포함한다.

**스펙과 다르게 정한 점 (계획 단계 판단):**
1. **셸에 `csrf_meta_tags`를 넣지 않는다.**
   - 스펙은 "요청별 CSRF 토큰 주입 + `Cache-Control: private, no-store`"라고 적었다.
   - 하지만 1단계-A 계약에서 SPA 쓰기 요청은 `Content-Type: application/json`으로 CSRF 검사를 면제받는다. 로그아웃은 Devise `sign_out_via = :get`이다.
   - SPA가 토큰을 읽는 곳이 없으므로 넣지 않는다. 그 대신 셸 응답에 토큰이 없어 캐시 제약도 필요 없다.
2. **헤더 링크는 `GET /api/v1/account` 응답의 `links`(피드·글 등록·프로필·설정·로그아웃)로 받는다.**
   - 스펙의 "링크는 API 응답 필드로 받는다"(댓글 작성 경로 절)를 헤더에도 적용한다.
3. **`theme-color` meta는 셸에 넣지 않는다.**
   - Rails 레이아웃은 `AssetPreloads`의 `theme_color` 섹션과 테마 init script로 이를 관리한다. SPA pre-paint script는 `theme-color`를 갱신하지 않는다.
   - shortcut: 모바일 브라우저 상단 색이 OS 테마를 따른다. SPA 테마 토글과 맞추려면 후속으로 pre-paint script에 `theme-color` 갱신을 추가한다.

**이 계획에서 하지 않는 것:**
- 검색 SPA화
- Phlex 기사 화면(`Views::Articles::Index/Others/Tagged/Show`) 삭제. 운영 안정화 뒤 후속 PR에서 한다(스펙 롤백 절).
- 서비스별 `config/spa/tokens.css` 파일 자체(이 서비스는 기본 토큰이 브랜드다). 검증 장치만 만든다.

**환경:**
- 테스트 DB: `export TEST_DATABASE_URL=postgres://postgres:postgres@localhost:5433/ra-news_test`
  - 컨테이너가 꺼져 있으면 `container system start && container start ra-pg18-test`를 실행한다.
  - 새 DB면 `RAILS_ENV=test bin/rails db:schema:load:primary`를 실행한다.
- 새 워크트리는 `RAILS_ENV=test bin/rails tailwindcss:build`를 한 번 실행한다.
- Sorbet: `bundle exec srb tc --ignore=.delta/`
- 웹: `cd web && cargo fmt && cargo clippy --all-targets -- -D warnings && cargo clippy --target wasm32-unknown-unknown --all-targets -- -D warnings && cargo test && wasm-pack test --headless --chrome --test web`
- API 응답 모양을 바꾸면 같은 커밋에서 다음 둘을 재생성한다(AGENTS.md).
  - `RAILS_ENV=test bundle exec rake rswag:specs:swaggerize`
  - `SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb`

---

## File Structure

| 파일 | 변경 | 책임 |
|---|---|---|
| `app/controllers/spa_controller.rb` | Create | 셸 HTML 응답 (head 주입, lang 치환, 셸 캐시) |
| `app/views/spa/head.rb` | Create | 셸 `<head>` 조각: title + MetaTags + StructuredData |
| `app/components/layout/meta_tags.rb` | Modify | `viewport:` 키워드 (셸은 index.html의 viewport를 쓴다) |
| `config/routes.rb` | Modify | SPA 경로 블록, `posts/new` |
| `test/controllers/spa_controller_test.rb` | Create | 경로별 셸·head·lang·404·검색 분기·`.md`·`articles/new` 보존 |
| `test/fixtures/files/spa_index.html` | Create | 테스트용 셸 (CI Rails job에는 web 빌드 산출물이 없다) |
| `web/index.html` | Modify | 빈 description 제거 |
| `web/src/meta.rs` | Modify | description meta가 없으면 만든다 |
| `app/controllers/posts_controller.rb` | Modify | `new` 액션, HTML 성공 redirect에 `#comments` |
| `app/views/posts/new_comment.rb` | Create | 최상위 댓글 작성 화면 |
| `app/serializers/article_detail_serializer.rb` | Modify | `comment_url` |
| `app/controllers/api/v1/account_controller.rb` | Modify | `links` |
| `spec/requests/api/v1/articles_spec.rb`, `account_spec.rb` | Modify | 계약 |
| `swagger/v1/swagger.yaml`, `web/contract/*` | Regenerate | |
| `web/src/types.rs`, `web/src/pages/article_show.rs` | Modify | `comment_url` 링크 |
| `web/src/components/site_header.rs`, `web/locales/{ko,ja}.json` | Modify | 로그인 상태 항목 |
| `config/spa/config.json` | Create | 배포 설정 |
| `test/support/oklch_contrast.rb`, `test/assets/brand_contrast_test.rb` | Modify | override 토큰 대비 검증 |
| `Dockerfile`, `.dockerignore`, `web/README.md` | Modify | web 빌드 stage, 배포 안내 |

---

### Task 1: 셸 서빙과 경로 전환

**Files:** Create `app/controllers/spa_controller.rb`, `app/views/spa/head.rb`, `test/controllers/spa_controller_test.rb`, `test/fixtures/files/spa_index.html`; Modify `app/components/layout/meta_tags.rb`, `config/routes.rb`

- [ ] **Step 1: 테스트용 셸 fixture**

`test/fixtures/files/spa_index.html`. 실제 `web/index.html`에서 trunk 링크만 단순화한 모양이다.

```html
<!doctype html>
<html lang="ko">
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <!--HEAD-->
    <link rel="stylesheet" href="/spa-assets/app-test.css" />
  </head>
  <body><script type="module" src="/spa-assets/news-spa-test.js"></script></body>
</html>
```

- [ ] **Step 2: 실패하는 컨트롤러 테스트**

`test/controllers/spa_controller_test.rb`:

```ruby
# frozen_string_literal: true

require "test_helper"

class SpaControllerTest < ActionDispatch::IntegrationTest
  FIXTURE_SHELL = Rails.root.join("test/fixtures/files/spa_index.html")

  setup { SpaController.shell_path = FIXTURE_SHELL }
  teardown { SpaController.shell_path = nil }

  test "기사 상세는 SPA 셸에 기사 meta와 JSON-LD를 주입한다" do
    get "/articles/#{articles(:ruby_article).slug}"

    assert_response :success
    assert_includes response.body, %(src="/spa-assets/news-spa-test.js")
    assert_select "title", articles(:ruby_article).display_title
    assert_select %(meta[property="og:type"][content="article"])
    assert_includes response.body, %("@type":"NewsArticle")
    refute_includes response.body, "<!--HEAD-->"
  end

  test "셸의 viewport는 하나만 남는다" do
    get "/articles"

    assert_select %(meta[name="viewport"]), count: 1
  end

  test "html lang을 요청 locale로 바꾼다" do
    host! "ruby-news.jp"
    get "/articles"

    assert_includes response.body, %(<html lang="ja">)
  end

  test "목록·others·태그 경로를 셸로 응답한다" do
    [ "/articles", "/others", "/tag/ruby" ].each do |path|
      get path

      assert_response :success, path
      assert_includes response.body, "news-spa-test.js", path
    end
  end

  test "검색어가 있는 목록은 기존 Rails 화면이 맡는다" do
    get "/articles", params: { search: "ruby" }

    assert_response :success
    refute_includes response.body, "news-spa-test.js"
  end

  test "기사 등록 화면과 마크다운 응답은 기존 경로를 유지한다" do
    sign_in users(:john)
    get "/articles/new"
    assert_response :success
    refute_includes response.body, "news-spa-test.js"

    get "/articles/#{articles(:ruby_article).slug}.md"
    assert_response :success
    assert_equal "text/markdown", response.media_type
  end

  test "없는 기사는 404" do
    get "/articles/no-such-article"

    assert_response :not_found
  end
end
```

다음 두 가지를 먼저 확인한다.
- `sign_in` 헬퍼와 fixture 사용자 이름: `test/controllers/articles_controller_test.rb`에서 쓰는 방식을 따른다.
- `.md` 응답의 media type: 기존 `ArticlesController` 테스트에서 확인한다.

모양이 다르면 테스트를 그쪽에 맞춘다.

- [ ] **Step 3: 실패 확인**

Run: `bin/rails test test/controllers/spa_controller_test.rb`
Expected: `NameError: uninitialized constant SpaController` 등으로 실패한다.

- [ ] **Step 4: `MetaTags`에 viewport 옵션 추가**

`app/components/layout/meta_tags.rb`의 `render_meta_tags`에서 viewport 줄을 조건부로 바꾸고 initializer를 추가한다.

```ruby
  # 셸 서빙(SpaController)은 SPA index.html의 viewport를 쓰므로 끈다.
  def initialize(viewport: true)
    @viewport = viewport
  end
```

```ruby
    meta(name: "viewport", content: "width=device-width,initial-scale=1,viewport-fit=cover") if @viewport
```

`Components::Base`나 상위 클래스에 이미 `initialize`가 있으면 `super()`를 호출한다. 기존 호출부(`Components::Layout`)는 인자 없이 그대로 동작한다.

- [ ] **Step 5: head 뷰**

`app/views/spa/head.rb`:

```ruby
# typed: true
# frozen_string_literal: true

# SPA 셸의 <!--HEAD--> 조각. 기존 레이아웃과 같은 meta·JSON-LD를 렌더링한다.
# 컨트롤러가 assign_spa_meta로 채운 ivar를 MetaTags·StructuredData가 읽는다.
class Views::Spa::Head < Views::Base
  include Phlex::Rails::Helpers::ContentFor

  def initialize(title:)
    @title = title
  end

  def view_template
    content_for :title, @title
    render Components::Layout::MetaTags.new(viewport: false)
    render Components::Layout::StructuredData.new
  end
end
```

- [ ] **Step 6: 컨트롤러**

`app/controllers/spa_controller.rb`:

```ruby
# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA로 대체된 기사 경로에 Leptos 셸을 응답한다.
# 셸은 trunk 빌드 산출물(public/spa-assets/index.html)이고, <head>만 서버가 채운다.
class SpaController < ApplicationController
  include SpaMeta

  skip_before_action :authenticate_user!

  class << self
    # 테스트는 fixture 셸을 지정한다(CI Rails job에는 web 빌드 산출물이 없다).
    attr_writer :shell_path

    #: () -> Pathname
    def shell_path
      @shell_path || Rails.public_path.join("spa-assets/index.html")
    end

    #: () -> String
    def shell
      return shell_path.read unless Rails.env.production?

      # 배포 중에는 셸이 바뀌지 않으므로 프로세스당 한 번만 읽는다.
      @shell ||= shell_path.read
    end
  end

  def show
    page = spa_meta_for(request.path)
    raise ActionController::RoutingError, request.path unless page

    assign_spa_meta(page)
    head_html = render_to_string(Views::Spa::Head.new(title: page.title), layout: false)
    html = self.class.shell
      .sub("<!--HEAD-->", head_html)
      .sub(/<html lang="[^"]*"/, %(<html lang="#{I18n.locale}"))
    render html: html.html_safe, layout: false # rubocop:disable Rails/OutputSafety -- 빌드 산출물 + 서버 렌더링 조각
  end
end
```

`spa_meta_for`가 `ActiveRecord::RecordNotFound`를 올리면 Rails 기본 404가 된다. `render_to_string`이 Phlex 뷰를 레이아웃 없이 문자열로 돌려주는지 Step 8에서 확인한다. 기존 컨트롤러가 Phlex를 `render Views::…`로 렌더링하니 같은 경로다. `Views::Spa` 네임스페이스는 Zeitwerk가 `app/views/spa/head.rb`로 해석한다(`Views::Articles::New`와 같다).

- [ ] **Step 7: 라우트 블록**

`config/routes.rb`에서 HTML 기사 라우트(`resources :articles, only: %i[index show new create] do`) **바로 위**에 추가한다.

```ruby
  # SPA 셸(1단계-C). 이 블록만 지우면 기존 Phlex 화면과 마크다운 응답으로 돌아간다.
  # - 검색어가 있는 목록은 기존 Rails 화면이 맡는다(스펙 Decisions).
  # - /articles/new는 SPA 상세보다 먼저 매칭되도록 명시하고, .md는 slug에서 점을 빼 기존 show로 보낸다.
  get "articles/new", to: "articles#new", as: nil
  constraints(->(request) { request.query_parameters["search"].blank? }) do
    get "articles", to: "spa#show", format: false, defaults: { spa_page: "index" }, as: nil
  end
  constraints(->(request) { request.format != Mime[:md] }) do
    get "articles/:id", to: "spa#show", format: false, constraints: { id: /[^\/.]+/ }, defaults: { spa_page: "show" }, as: nil
  end
  get "others", to: "spa#show", format: false, defaults: { spa_page: "others" }, as: nil
  get "tag/:keyword", to: "spa#show", format: false, constraints: { keyword: /[^\/]+/ }, defaults: { spa_page: "tag" }, as: nil
```

확인: `bin/rails routes -g "spa|articles#new|articles#show"`에서 SPA 줄이 기존 `articles#index/show`, `others`, `tag`보다 위에 있어야 한다.

- [ ] **Step 8: 통과 확인**

Run: `bin/rails test test/controllers/spa_controller_test.rb test/controllers/articles_controller_test.rb`

Expected: 0 failures.

`articles_controller_test.rb`에서 `get articles_path`, `get "/others"` 같은 HTML 경로 테스트가 이제 SPA로 가서 깨질 수 있다. 깨지면 다음처럼 처리한다.
- 검색 경로(search 파라미터): 그대로 둔다.
- 그 밖의 index/others/tag/show HTML 렌더 테스트: `ArticlesController#index/others/tag/show`는 롤백 대비로 남아 있다. 그래서 테스트를 지우지 않고, 해당 요청을 SPA 블록이 막는다는 사실만 확인한다.
  - 해당 테스트는 `SpaControllerTest`로 옮기거나 SPA 셸 응답 단언으로 바꾼다.
  - 바꾼 테스트 목록을 커밋 메시지에 적는다.
- 판단이 어려우면 BLOCKED로 보고한다.

`spec/requests/articles_show_schema_spec.rb`, `articles_show_noindex_spec.rb`도 실행한다. 이 spec은 HTML 상세 head를 검사하는데, 이제 같은 head가 셸에서 나와야 하므로 통과해야 정상이다. 셸 fixture 지정이 필요하면 spec에 `before { SpaController.shell_path = … }`를 추가한다.

- [ ] **Step 9: 품질 검사 후 Commit**

Run: `bin/rubocop app/controllers/spa_controller.rb app/views/spa/head.rb app/components/layout/meta_tags.rb test/controllers/spa_controller_test.rb && bundle exec srb tc --ignore=.delta/ && bin/packwerk check`

```bash
git add app/controllers/spa_controller.rb app/views/spa/head.rb app/components/layout/meta_tags.rb config/routes.rb test/controllers/spa_controller_test.rb test/fixtures/files/spa_index.html <바꾼 기존 테스트>
git commit -m "feat(spa): 기사 목록·태그·others·상세를 SPA 셸로 서빙

SpaController가 public/spa-assets/index.html의 <!--HEAD-->에 기존 레이아웃과
같은 meta·JSON-LD(SpaMeta)를 넣고 html lang을 요청 locale로 바꾼다. SPA 경로는
routes.rb 한 블록에 모았다(블록 삭제로 롤백). 검색어가 있는 목록, /articles/new,
/articles/:slug.md는 기존 경로를 유지한다.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: 셸 description 중복 제거

**Files:** Modify `web/index.html`, `web/src/meta.rs`

- [ ] **Step 1: index.html의 빈 description을 지운다**

`web/index.html`에서 `<meta name="description" content="" />` 줄을 삭제한다. 남겨 두면 셸 서빙 결과에 description이 두 개 나간다. 그중 먼저 나오는 것이 빈 값이라 검색엔진에 불리하다.

- [ ] **Step 2: `meta.rs`가 태그가 없으면 만들게 한다**

`set_document_meta`의 description 부분을 다음으로 바꾼다. Rails가 서빙하면 head에 태그가 있다. `trunk serve` 개발 서버에서는 태그가 없다.

```rust
    let tag = match document.query_selector(r#"meta[name="description"]"#) {
        Ok(Some(tag)) => Some(tag),
        _ => document.create_element("meta").ok().inspect(|tag| {
            let _ = tag.set_attribute("name", "description");
            if let Some(head) = document.head() {
                let _ = head.append_child(tag);
            }
        }),
    };
    if let Some(tag) = tag {
        let _ = tag.set_attribute("content", description);
    }
```

`web-sys` feature에 `Element`, `HtmlHeadElement`는 이미 있다(Cargo.toml). `inspect` 대신 명시적 블록이 더 읽기 쉬우면 그렇게 쓴다.

- [ ] **Step 3: 브라우저 테스트**

`web/tests/web.rs`에 추가한다.

```rust
#[wasm_bindgen_test]
fn meta_apply_creates_description_when_missing() {
    let document = web_sys::window().unwrap().document().unwrap();
    if let Ok(Some(existing)) = document.query_selector(r#"meta[name="description"]"#) {
        existing.remove();
    }
    news_spa::meta::apply(&news_spa::types::Meta {
        // types.rs의 Meta 필드에 맞춰 채운다(title, description 외 필드는 기본값).
        ..serde_json::from_str(r#"{"lang":"ko","title":"T","description":"설명","robots":"index, follow","canonical":"/","og":{"type":"website"},"json_ld":[]}"#).unwrap()
    });
    let tag = document.query_selector(r#"meta[name="description"]"#).unwrap().expect("description meta");
    assert_eq!(tag.get_attribute("content").as_deref(), Some("설명"));
}
```

`Meta` 타입 경로·필드와 `serde_json`이 dev-dependency로 쓸 수 있는지 확인하고 맞춘다. `serde_json`은 일반 의존성이다. 구조체 업데이트 문법이 불필요하면 `serde_json::from_str` 결과를 바로 넘긴다.

- [ ] **Step 4: 웹 검증 후 Commit**

Run: 환경 절의 웹 명령 전체

```bash
git add web/index.html web/src/meta.rs web/tests/web.rs
git commit -m "fix(web): 셸 description 중복 제거 — 서버 주입 태그를 쓰고 없으면 만든다

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: 최상위 댓글 작성 경로 (`posts/new`, `comment_url`)

**Files:** Modify `config/routes.rb`, `app/controllers/posts_controller.rb`, `app/serializers/article_detail_serializer.rb`, `spec/requests/api/v1/articles_spec.rb`, `web/src/types.rs`, `web/src/pages/article_show.rs`, `web/locales/{ko,ja}.json`; Create `app/views/posts/new_comment.rb`, 테스트; Regenerate swagger·contract

- [ ] **Step 1: 실패하는 테스트**

`test/controllers/posts_controller_test.rb`에 추가한다. 파일의 기존 setup·sign_in 방식을 따른다.

```ruby
  test "기사 댓글 작성 화면은 로그인이 필요하다" do
    get new_article_post_path(articles(:ruby_article))

    assert_redirected_to new_user_session_path
  end

  test "기사 댓글 작성 화면은 댓글 폼을 렌더링한다" do
    sign_in users(:john)
    get new_article_post_path(articles(:ruby_article))

    assert_response :success
    assert_select "form[action=?]", article_posts_path(articles(:ruby_article))
  end

  test "기사 댓글 HTML 작성에 성공하면 기사 댓글 영역으로 돌아간다" do
    sign_in users(:john)
    post article_posts_path(articles(:ruby_article)), params: { post: { body: "SPA에서 온 댓글" } }

    assert_redirected_to article_path(articles(:ruby_article), anchor: "comments")
  end
```

댓글 파라미터 키는 `Components::Comments::CommentForm`의 `form_with(model: [@article, @comment])`가 보내는 이름(`post[body]`)을 확인해 맞춘다.

`spec/requests/api/v1/articles_spec.rb`의 `article_detail_schema` properties에 `comment_url: { type: :string, nullable: true, description: '최상위 댓글 작성 화면(같은 출처 상대 경로)' }`을 추가한다. 상세 200 예제에는 `expect(article['comment_url']).to eq("/articles/ruby-3-4-features/posts/new")`를 추가한다.

- [ ] **Step 2: 실패 확인**

Run: `bin/rails test test/controllers/posts_controller_test.rb && bundle exec rspec spec/requests/api/v1/articles_spec.rb`

- [ ] **Step 3: 라우트·컨트롤러·뷰**

`config/routes.rb` HTML 블록의 `resources :posts, only: %i[create destroy]`(기사 아래 중첩)를 `only: %i[new create destroy]`로 바꾼다.

`app/controllers/posts_controller.rb`:
- `before_action :authenticate_user!, only: [:create, :destroy]`에 `:new`를 추가한다.
- `set_article`이 `new`에서도 동작하는지 확인한다(`article_id`가 있을 때 실행).
- 액션을 추가한다.

```ruby
  # SPA 기사 화면의 "댓글 쓰기"가 오는 화면(comment_url). 작성은 기존 create가 처리한다.
  def new
    render Views::Posts::NewComment.new(article: @article, comment: Post.new)
  end
```

- `create_article_comment`의 HTML 성공·실패 redirect 두 곳(`redirect_to @article, …`)을 `redirect_to article_path(@article, anchor: "comments"), …`로 바꾼다. turbo_stream 분기는 그대로 둔다.

`app/views/posts/new_comment.rb`:

```ruby
# typed: true
# frozen_string_literal: true

# 최상위 댓글 작성 화면. 기사 상세가 SPA로 옮겨 간 뒤 댓글 폼만 서버 화면에 남긴다.
class Views::Posts::NewComment < Views::Base
  include Phlex::Rails::Helpers::ContentFor

  def initialize(article:, comment:)
    @article = article
    @comment = comment
  end

  def view_template
    content_for :title, t("posts.new_comment.title", title: @article.display_title)

    section(class: "max-w-2xl mx-auto py-12 px-4 sm:px-6") do
      render RubyUI::Heading.new(level: 1, class: "mb-6 text-2xl font-bold text-content") { @article.display_title }
      render RubyUI::Card.new(class: "bg-surface border-border-strong p-4 md:p-6") do
        render Components::Comments::CommentForm.new(article: @article, comment: @comment)
      end
      p(class: "mt-4 text-sm") do
        a(href: article_path(@article, anchor: "comments"), class: "text-link hover:text-link-hover") { t("posts.new_comment.back") }
      end
    end
  end
end
```

`config/locales/ko.yml`의 `posts:` 아래에 `new_comment: { title: "%{title} — 댓글 쓰기", back: "기사로 돌아가기" }`를 추가한다. 키가 없으면 만든다. 일본어 로케일 파일(`config/locales/ja.yml`)이 있으면 같은 키를 추가한다.

`CommentForm`이 `local: false`(Turbo)로 제출하면 성공 시 turbo_stream 응답이 돌아온다. 이 화면에는 그 응답이 갱신할 대상(`comments_list` 등)이 없다. 그러니 이 화면에서는 HTML 제출이 되도록 해야 한다.
- 우선 확인: 브라우저에서 제출해 `/articles/:slug#comments`로 돌아오는지 본다.
- 안 되면 둘 중 하나로 고친다.
  - `CommentForm`에 `local:` 키워드(기본 `false`)를 추가하고 이 화면에서 `local: true`로 넘긴다.
  - 또는 뷰에서 `data-turbo="false"`인 래퍼로 감싼다.
- 공용 컴포넌트를 고치는 경우 AGENTS.md의 "RubyUI 수정 최소화" 규칙은 RubyUI에만 해당한다. 이 컴포넌트는 앱 컴포넌트라 키워드 추가가 허용된다.

- [ ] **Step 4: `comment_url` 직렬화**

`app/serializers/article_detail_serializer.rb`에 추가한다.

```ruby
  # SPA는 이 경로로 최상위 댓글 작성 화면을 연다(백엔드 고유 경로를 하드코딩하지 않는다).
  attribute :comment_url do |article|
    Rails.application.routes.url_helpers.new_article_post_path(article)
  end
```

- [ ] **Step 5: Rails 통과 확인과 계약 재생성**

Run:
```bash
bin/rails test test/controllers/posts_controller_test.rb
bundle exec rspec spec/requests/api/v1/articles_spec.rb
RAILS_ENV=test bundle exec rake rswag:specs:swaggerize
SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb
bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb
```
Expected: 0 failures. `git diff --stat web/contract swagger`에 `comment_url`이 보인다.

- [ ] **Step 6: SPA 링크**

`web/src/types.rs`의 기사 상세 타입(`ArticleDetail`)에 `#[serde(default)] pub comment_url: Option<String>,`을 추가한다.

`web/src/pages/article_show.rs`의 댓글 섹션에서 `// 작성 폼은 아직 기존 서버 화면이 맡는다(1단계-C).` 주석 자리에 다음을 넣는다.
- `comment_url`이 있으면 "댓글 쓰기" 링크를 보여 준다: `<a href=url rel="external" class="inline-flex min-h-11 items-center text-link hover:text-link-hover">`
- 없으면 숨긴다(스펙).
- `CommentsSection`이 `comment_url`을 받도록 `ArticleView`에서 넘긴다.

`web/locales/ko.json`·`ja.json`에 `"comments.write": "댓글 쓰기"`, `"comments.write": "コメントを書く"`를 추가한다(두 파일의 키는 같아야 한다).

`web/tests/web.rs`에 테스트를 추가한다. 기존 기사 상세 렌더 테스트 패턴(`ArticleHeader` 등)을 참고한다. `comment_url`이 있으면 `a[href="/articles/x/posts/new"]`가 렌더링되고, 없으면 없는지 확인한다. 계약 fixture(`web/contract/article_show.json`)를 쓰는 기존 테스트가 있으면 그 값으로 확인한다.

- [ ] **Step 7: 검증 후 Commit**

Run: 위 Rails 명령 + 환경 절의 웹 명령 전체 + rubocop/srb tc/packwerk

```bash
git add config/routes.rb config/locales app/controllers/posts_controller.rb app/views/posts/new_comment.rb app/serializers/article_detail_serializer.rb test/controllers/posts_controller_test.rb spec/requests/api/v1/articles_spec.rb swagger web
git commit -m "feat(spa): 최상위 댓글 작성 경로 — comment_url과 GET /articles/:slug/posts/new

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: SPA 헤더 로그인 상태 항목 (`/account`의 `links`)

**Files:** Modify `app/controllers/api/v1/account_controller.rb`, `spec/requests/api/v1/account_spec.rb`, `web/src/types.rs`, `web/src/components/site_header.rs`, `web/locales/{ko,ja}.json`, `web/tests/web.rs`; Regenerate swagger·contract

Rails `Components::Layout::NavBar`(`app/components/layout/nav_bar.rb:54-100`)가 기준이다.
- 로그인 시 메뉴: 피드(`feed_path`), 글 등록(`new_article_path`)
- 검색창 뒤: 사용자 메뉴. 항목은 프로필(`/@:username`), 설정(`edit_user_registration_path`), 로그아웃(`destroy_user_session_path`, GET `/logout`)
- 익명: 로그인 링크

- [ ] **Step 1: 실패하는 계약 spec**

`spec/requests/api/v1/account_spec.rb`의 200 스키마에 `links`를 추가한다(required). 각 값은 같은 출처 상대 경로 string이다.

```ruby
links: {
  type: :object,
  description: '헤더에 보여 줄 계정 링크(같은 출처 상대 경로). SPA는 이 경로를 하드코딩하지 않는다.',
  properties: {
    feed: { type: :string }, new_article: { type: :string },
    profile: { type: :string }, settings: { type: :string }, logout: { type: :string }
  },
  required: %w[feed new_article profile settings logout]
}
```

200 예제에서 `links.logout`이 `/logout`인지, `links.profile`이 `/@<username>`인지 확인한다.

- [ ] **Step 2: 실패 확인**

Run: `bundle exec rspec spec/requests/api/v1/account_spec.rb`

- [ ] **Step 3: 구현**

`app/controllers/api/v1/account_controller.rb`:

```ruby
  def show
    response.headers["Cache-Control"] = "no-store"
    render json: { user: UserSerializer.new(current_user).serializable_hash, links: account_links }
  end

  private

  # SPA 헤더용 링크. 백엔드 고유 경로라 계약 필드로 넘긴다.
  #: () -> Hash[Symbol, String]
  def account_links
    {
      feed: feed_path,
      new_article: new_article_path,
      profile: user_profile_path(current_user),
      settings: edit_user_registration_path,
      logout: destroy_user_session_path
    }
  end
```

`user_profile_path(current_user)` 헬퍼 이름과 인자는 `nav_bar.rb`가 쓰는 방식을 그대로 따른다.

- [ ] **Step 4: 계약 재생성**

Run: `bundle exec rspec spec/requests/api/v1/account_spec.rb && RAILS_ENV=test bundle exec rake rswag:specs:swaggerize && SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb`

계약 fixture spec이 `/account`를 기록하지 않으면 다음 둘 중 하나를 한다.
- `spa_contract_fixtures_spec.rb`에 `account` 기록을 추가한다(로그인 상태). 그 spec의 기존 기록 방식을 따른다.
- 또는 SPA 테스트에서 직접 만든 JSON을 쓴다.

어느 쪽을 골랐는지 보고한다.

- [ ] **Step 5: SPA 헤더**

`web/src/types.rs`에 다음 타입을 추가한다.

```rust
#[derive(Clone, Debug, Deserialize, PartialEq)]
pub struct AccountLinks { pub feed: String, pub new_article: String, pub profile: String, pub settings: String, pub logout: String }

#[derive(Clone, Debug, Deserialize, PartialEq)]
pub struct AccountUser { pub username: String, #[serde(default)] pub name: Option<String>, #[serde(default)] pub avatar_url: Option<String> }

#[derive(Clone, Debug, Deserialize, PartialEq)]
pub struct Account { pub user: AccountUser, pub links: AccountLinks }
```

`web/src/components/site_header.rs`:
- `LocalResource`로 `api::get::<Account>(&config.api_base, "/account")`를 한 번 불러온다. `api::get`은 401을 `Unauthorized`로 돌려줄 뿐 로그인 화면으로 이동시키지 않는다(`web/src/api.rs`).
- 결과별 렌더:
  - `Ok(account)`
    - 메뉴의 검색 폼 `<li>` 앞에 피드·글 등록 링크를 둔다.
    - 검색 폼 뒤에 사용자 메뉴를 둔다(username 또는 name 표시, 프로필·설정·로그아웃 링크).
  - `Err(Unauthorized)`: 검색 폼 뒤에 로그인 링크를 둔다. 링크는 `api::login_redirect_url`처럼 `config.login_url` + `return_to`(현재 경로)를 쓴다. 기존 함수를 재사용한다.
  - 로딩 중이나 그 밖의 오류: 계정 항목을 렌더링하지 않는다.
- 모든 계정 링크는 서버 화면이므로 `rel="external"`(전체 페이지 이동)이다.
- 사용자 메뉴는 기존 모바일 햄버거 구조(`#site-menu`) 안에 단순한 링크 목록으로 넣는다.
  - 드롭다운이 필요하면 `<details>`/`<summary>`로 만든다. 키보드 접근이 되고 JS가 필요 없다.
  - 터치 영역은 `min-h-11`이다. 색은 시맨틱 토큰만 쓴다(DESIGN.md).
- 컴포넌트 상단 doc의 "1단계-C에서 `/account`로 붙인다" 문구를 현재 동작 설명으로 바꾼다.

`web/locales/ko.json`·`ja.json`에 다음 키를 추가한다(두 파일 동일 키).
- `nav.feed`: "피드" / "フィード"
- `nav.new_article`: "글 등록" / "記事を登録"
- `nav.profile`: "프로필" / "プロフィール"
- `nav.settings`: "설정" / "設定"
- `nav.logout`: "로그아웃" / "ログアウト"
- `nav.login`: "로그인" / "ログイン"
- `nav.user_menu`: "사용자 메뉴" / "ユーザーメニュー"

Rails `config/locales/ko.yml`의 해당 문구(NavBar가 쓰는 키)와 문구를 맞춘다.

- [ ] **Step 6: 브라우저 테스트**

`web/tests/web.rs`에 테스트를 추가한다. `SiteHeader`가 계정 상태를 prop이나 context로 받을 수 있게 렌더 부분을 분리한다. 예를 들어 `AccountMenu { account: Option<Account> }` 컴포넌트를 순수 렌더로 두고, `SiteHeader`가 리소스 결과를 넘긴다. 확인할 것은 두 가지다.
- 로그인: 피드(`a[href="/feed"]`)·로그아웃(`a[href="/logout"]`) 링크가 있고, 로그인 링크는 없다.
- 익명: 로그인 링크만 있다.

- [ ] **Step 7: 검증 후 Commit**

Run: Rails(account_spec, contract spec) + 웹 명령 전체 + rubocop/srb tc

```bash
git add app/controllers/api/v1/account_controller.rb spec swagger web
git commit -m "feat(spa): 헤더에 로그인 상태 항목 — /account links(피드·글 등록·프로필·설정·로그아웃)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: 배포 설정과 서비스 토큰 override 검증

**Files:** Create `config/spa/config.json`; Modify `test/support/oklch_contrast.rb`, `test/assets/brand_contrast_test.rb`

- [ ] **Step 1: 배포 설정**

`config/spa/config.json`. `login_url`은 같은 출처 상대 경로다. `return_to`는 SPA가 붙인다(`web/src/api.rs`).

```json
{
  "service_name": "Ruby-News",
  "logo_url": null,
  "login_url": "/login",
  "api_base": "/api/v1",
  "service_subtitle": {
    "ko": "루비 AI 뉴스",
    "ja": "Ruby AIニュース"
  }
}
```

`tokens_css`는 넣지 않는다. 이 서비스는 기본 토큰이 브랜드다. `web/config.json`(개발용)의 키 집합과 같은지 확인하고, 다른 키가 있으면 맞춘다.

- [ ] **Step 2: 실패하는 테스트 — override를 합쳐 검증한다**

`test/assets/brand_contrast_test.rb`에 추가한다.

```ruby
  OVERRIDE_PATH = Rails.root.join("config/spa/tokens.css")

  # 서비스가 config/spa/tokens.css로 브랜드 primitive를 덮어쓰면 같은 쌍을 다시 검증한다.
  %i[dark light].each do |theme|
    PAIRS.each do |label, foreground, background, minimum|
      test "#{theme}: override 적용 후 #{label} 대비 #{minimum}:1 이상" do
        skip "config/spa/tokens.css 없음(기본 토큰이 브랜드)" unless OVERRIDE_PATH.exist?

        values = theme_tokens(theme).merge(brand_overrides(OVERRIDE_PATH.read))
        fg = foreground == :white ? srgb(WHITE) : srgb(oklch_token(values, foreground))
        ratio = contrast(fg, srgb(oklch_token(values, background)))

        assert_operator ratio, :>=, minimum, "override #{theme} #{label}: #{ratio.round(2)}"
      end
    end
  end

  test "대비가 낮은 브랜드 override는 검증에서 걸린다" do
    values = theme_tokens(:light).merge(brand_overrides(":root { --brand-primary-dark: oklch(0.800 0.137 150); }"))

    assert_operator contrast(srgb(WHITE), srgb(oklch_token(values, "--semantic-brand-solid"))), :<, 4.5
  end
```

- [ ] **Step 3: 실패 확인**

Run: `bin/rails test test/assets/brand_contrast_test.rb`

Expected: `brand_overrides` undefined method로 실패한다. override 테스트는 파일이 없어 skip된다.

- [ ] **Step 4: 헬퍼 구현**

`test/support/oklch_contrast.rb`에 public 메서드를 추가한다.

```ruby
  BRAND_PRIMITIVE = /\A--brand-primary(?:-(?:hover|light|dark|deep))?\z/

  # 서비스 override CSS에서 브랜드 primitive 5종만 읽는다(DESIGN.md §11 계약: 그 밖의 토큰은 고정).
  #: (String css) -> Hash[String, String]
  def brand_overrides(css)
    css.scan(/(--[\w-]+):\s*([^;]+);/).to_h.select { |name, _| name.match?(BRAND_PRIMITIVE) }
  end
```

semantic 토큰은 `var(--brand-primary-*)`를 참조한다. 그래서 primitive만 바꿔도 `oklch_token`이 var를 따라가 새 값을 쓴다.

- [ ] **Step 5: 통과 확인 후 Commit**

Run: `bin/rails test test/assets/brand_contrast_test.rb`

Expected: 기존 16건이 통과하고, override 16건은 skip, 새 검출 테스트 1건이 통과한다.

```bash
git add config/spa/config.json test/support/oklch_contrast.rb test/assets/brand_contrast_test.rb
git commit -m "feat(spa): 배포 설정 config/spa/config.json과 서비스 토큰 override 대비 검증

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: Docker 빌드에 SPA 포함

**Files:** Modify `Dockerfile`, `.dockerignore`, `web/README.md`

- [ ] **Step 1: web 빌드 stage**

`Dockerfile`에서 `build` stage보다 앞에 다음 stage를 추가한다. 도구 버전은 CI `web` job과 같다(toolchain 1.100.1, trunk 0.22.2). tailwind는 `web/Trunk.toml`의 `[tools]`대로 trunk가 받는다.

```dockerfile
# SPA(web/) 빌드. 결과 dist는 최종 이미지의 public/spa-assets로 들어간다.
FROM rust:1.100.1-slim AS web
RUN apt-get update -qq && apt-get install --no-install-recommends -y curl ca-certificates && \
    rustup target add wasm32-unknown-unknown && \
    curl -fsSL https://github.com/trunk-rs/trunk/releases/download/v0.22.2/trunk-$(uname -m)-unknown-linux-gnu.tar.gz | tar -xz -C /usr/local/bin && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives
WORKDIR /web
COPY web/ ./
RUN trunk build --release
```

trunk 릴리스 자산 이름은 `https://github.com/trunk-rs/trunk/releases/tag/v0.22.2`에서 확인한다. 아키텍처 이름(`x86_64`/`aarch64`)과 압축 형식이 다르면 맞춘다. `rust-toolchain.toml`이 rustup에게 1.100.1을 요구하는데, 베이스 이미지 버전과 같아 추가 설치가 없다.

`build` stage의 `assets:precompile` 다음에 추가한다.

```dockerfile
COPY --from=web /web/dist /rails/public/spa-assets
COPY config/spa/ /rails/public/spa-assets/
```

`config/spa/config.json`이 개발용 `web/config.json`(dist에 trunk copy-file로 들어간다)을 덮어쓴다.

- [ ] **Step 2: `.dockerignore`**

`/web/target`, `/web/dist` 줄이 있는지 확인한다(이미 있다). `/public/spa-assets`도 추가한다. 로컬 빌드 산출물이 이미지에 섞이지 않게 하려는 것이다. 같은 이유로 `.gitignore`에도 `/public/spa-assets`가 있는지 확인하고 없으면 추가한다.

- [ ] **Step 3: 로컬 이미지 빌드 확인**

Run(Apple container): `container build -t ra-news-spa-check -f Dockerfile .`
- Docker 데몬을 쓸 수 있으면 `docker build`로 해도 된다.
- 빌드가 수십 분 걸리면 `--target build`까지만 확인해도 된다.

이미지에 `public/spa-assets/index.html`과 `config.json`이 있는지 다음으로 확인한다.
`container run --rm ra-news-spa-check ls public/spa-assets`
- `index.html`, `config.json`, 해시가 붙은 js·wasm·css가 보여야 한다.
- `config.json`의 `login_url`은 `/login`이어야 한다.

빌드 환경이 없어 확인하지 못하면 그 사실을 보고한다. 이 경우 CI 이미지 빌드(배포 파이프라인)에서 확인해야 한다.

- [ ] **Step 4: README 배포 안내**

`web/README.md`의 "배포용 `config/spa/config.json`은 1단계-C에서 추가한다" 줄을 다음 내용으로 바꾼다.
- 배포는 Dockerfile `web` stage가 `trunk build --release`를 실행하고 `public/spa-assets`에 넣는다.
- `config/spa/*`가 `config.json`을 덮어쓴다.
- 다른 서비스는 자기 백엔드에서 같은 경로(`/spa-assets/`)로 dist와 설정을 서빙하고, 셸 `<!--HEAD-->`는 meta 계약(`GET /api/v1/meta`)으로 채운다.

- [ ] **Step 5: Commit**

```bash
git add Dockerfile .dockerignore .gitignore web/README.md
git commit -m "build(docker): SPA web stage 추가 — trunk 빌드 결과와 config/spa를 public/spa-assets로

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: 수동 점검, 전체 검증, 문서

- [ ] **Step 1: 로컬 통합 확인**

다음을 차례로 실행한다.

```bash
cd web && trunk build --release && cd ..
rm -rf public/spa-assets && cp -R web/dist public/spa-assets && cp config/spa/config.json public/spa-assets/
bin/dev
```

브라우저에서 다음을 확인한다. 화면은 라이트·다크 둘 다 본다.
- `/articles`, `/others`, `/tag/ruby`, `/articles/<slug>`
  - 셸이 뜨고 화면이 그려진다.
  - 페이지 소스(`view-source:`)의 `<title>`, OG, JSON-LD가 기사별로 맞다.
  - viewport와 description이 하나씩만 있다.
- `/articles?search=ruby`: 기존 Rails 검색 화면이 뜬다.
- 로그인 전 헤더에 로그인 링크가 있다. 로그인 후에는 피드·글 등록·사용자 메뉴가 있고, 로그아웃이 동작한다.
- 기사 상세의 "댓글 쓰기"로 `/articles/<slug>/posts/new`가 열린다. 작성하면 기사 `#comments`로 돌아와 새 댓글이 보인다.
- 답글 링크가 `/posts/<slug>`로 간다.

끝나면 `public/spa-assets`를 지운다. `.gitignore` 대상이다.

- [ ] **Step 2: 전체 검증**

Run:
```bash
bundle exec rspec && bin/rails test && bin/rake quality
bundle exec srb tc --ignore=.delta/ && bin/packwerk check && bin/rubocop
(cd web && cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo clippy --target wasm32-unknown-unknown --all-targets -- -D warnings && cargo test && wasm-pack test --headless --chrome --test web && trunk build --release)
```

Expected: 모두 통과한다. 품질 게이트 수치를 PR 설명에 적는다. Flog class max 기준선은 287.75(한도 289)다.

- [ ] **Step 3: 스펙 문서 정정**

`docs/rubypowers/specs/2026-12-01-rails-api-spa-split-design.md`를 고친다.
- "셸 서빙" 절의 CSRF 문장을 구현에 맞춘다. 셸에 CSRF 토큰을 넣지 않는다. SPA 쓰기는 JSON Content-Type 규칙을 따른다.
- 헤더 링크가 `/account`의 `links`로 온다는 점을 "경계: SPA ↔ 백엔드 계약"에 추가한다.

- [ ] **Step 4: graphify 갱신과 Commit**

```bash
graphify update .
git add docs/rubypowers/specs/2026-12-01-rails-api-spa-split-design.md
git commit -m "docs(spec): 1단계-C 구현에 맞춰 셸 CSRF·계정 링크 계약 정정

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```
