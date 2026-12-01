# SPA 1단계-A: 백엔드 API·계약 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use rubypowers:subagent-driven-development (recommended) or rubypowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

> **작성 시점 초안이다.** 아래 코드 블록은 구현 전에 쓴 것으로, 최종 코드(PR #1206)와 이름·검증 로직이 다르다. 정본은 저장소 코드다.

**Goal:** Leptos SPA가 기사 목록·태그·상세 화면을 그릴 수 있게 Rails API와 계약을 갖춘다. 계약은 기사 상세·유사 기사·댓글 API, meta 계약, 쿠키 인증 선언이다. 화면과 라우트는 아직 바꾸지 않는다.

**Architecture:**
- 중복을 없애려고 HTML 화면이 쓰던 로직을 공용 단위로 꺼내 HTML과 API가 함께 쓰게 한다.
  - `Articles::Similar`, `CommentThread`: 함수 모듈
  - `SpaMeta`: 컨트롤러 concern
- API는 기존 `Api::V1::BaseController`(세션 쿠키 + JWT 겸용)에 붙인다.
- 계약 문서는 rswag spec이 원본이다. `swagger/v1/swagger.yaml`은 재생성해 커밋한다.

**Tech Stack:** Rails 8, Alba serializer, rswag(RSpec request spec), Minitest(fixtures), pgvector(neighbor), meta-tags, schema_dot_org

**Spec:** `docs/rubypowers/specs/2026-12-01-rails-api-spa-split-design.md` (API 확장, meta 계약, 인증 계약)

**이 계획에서 하지 않는 것(1단계-B·C):** Leptos 앱(`web/`), `SpaController` 셸 서빙, 라우트 전환, `GET /articles/:slug/posts/new`, 댓글 작성 링크 `comment_url`, Docker·CI.

**스펙과 다르게 정한 점 (계획 단계 판단):**
1. 스펙은 meta 생성을 `app/functions/spa_meta.rb` 함수 모듈로 적었다. 이 계획은 **컨트롤러 concern `SpaMeta`**로 만든다.
   - meta 생성에는 `request.base_url`, `root_url`·`article_url`·`rails_blob_url`, `t`, `HomeController.publisher_schema(…request.host)`가 필요하다. 모두 컨트롤러 맥락이다. 함수 모듈로 빼면 이 값들을 전부 인자로 넘겨야 한다.
   - 반환값은 스펙대로 `Data.define` 값 객체(`SpaMeta::Page`)다.
2. meta 계약의 "없는 기사는 `status: 404`"는 **HTTP 404 + `{error: "not_found"}`**로 표현한다. 성공 응답 본문에는 `status` 필드를 두지 않는다. 기존 API 오류 형식과 같고, 셸 서빙 쪽은 HTTP 상태를 그대로 쓰면 된다.
3. `reply_url`은 같은 출처 상대 경로(`/posts/:slug`)다. 스펙의 "링크는 API 응답 필드로 받는다"를 만족한다. HTML처럼 답글을 달 수 있는 루트 댓글에만 준다(리뷰 반영).
4. 쿠키 CSRF는 스펙의 `X-CSRF-Token`·`403` 대신 기존 `Api::V1::BaseController` 동작(JSON Content-Type 면제, 그 밖은 `422`)을 계약으로 채택했다. 스펙 문서도 이에 맞췄다(리뷰 반영).
5. 공개 읽기 엔드포인트는 `security: []`가 아니라 `[cookie_auth, bearer_auth, {}]`(인증 선택)다. 로그인 상태면 liked/boosted를 채우기 때문이다.

**환경:** 모든 테스트 명령 앞에 `export TEST_DATABASE_URL=postgres://postgres:postgres@localhost:5433/ra-news_test`. 로컬 기본 DB(Postgres.app 15)에서는 fixture가 깨진다. 컨테이너가 꺼져 있으면 `container start ra-pg18-test`. Sorbet은 `bundle exec srb tc --ignore=.delta/`.

---

## File Structure

| 파일 | 변경 | 책임 |
|---|---|---|
| `app/functions/articles/similar.rb` | Create | 임베딩 코사인 유사 기사 조회 |
| `test/functions/articles/similar_test.rb` | Create | |
| `app/controllers/articles_controller.rb` | Modify | `similar_articles`와 meta 로직을 공용 단위 호출로 교체 |
| `app/functions/comment_thread.rb` | Create | 댓글 트리 구성(루트 최신순·답글 오래된순)과 depth 평탄화 |
| `test/functions/comment_thread_test.rb` | Create | |
| `app/components/comments/comments.rb` | Modify | 트리 구성을 `CommentThread.tree`로 교체 |
| `sorbet/rbi/shims/data_definitions.rbi` | Modify | `CommentThread::Entry`, `SpaMeta::Page` 멤버 타입 |
| `app/serializers/article_detail_serializer.rb` | Create | 상세 전용 속성 |
| `app/serializers/comment_serializer.rb` | Create | 댓글 + depth + reply_url |
| `app/controllers/api/v1/articles_controller.rb` | Modify | `show`, `similar`, `posts` 액션 |
| `app/controllers/concerns/spa_meta.rb` | Create | 경로 → `SpaMeta::Page` (기사 목록·태그·others·상세) |
| `app/controllers/api/v1/meta_controller.rb` | Create | `GET /api/v1/meta?path=` |
| `config/routes.rb` | Modify | API 라우트 4개 |
| `spec/requests/api/v1/articles_spec.rb` | Modify | 상세·유사·댓글 rswag |
| `spec/requests/api/v1/meta_spec.rb` | Create | meta rswag |
| `spec/swagger_helper.rb` | Modify | `cookie_auth` securityScheme |
| `swagger/v1/swagger.yaml` | Regenerate | |

---

### Task 1: `Articles::Similar` 함수 모듈

**Files:**
- Create: `app/functions/articles/similar.rb`
- Create: `test/functions/articles/similar_test.rb`
- Modify: `app/controllers/articles_controller.rb` (`similar_articles` private 메서드, 187~193행 부근)

- [ ] **Step 1: 실패하는 테스트**

`test/functions/articles/similar_test.rb`:

```ruby
# frozen_string_literal: true

require "test_helper"

class Articles::SimilarTest < ActiveSupport::TestCase
  DIMENSIONS = 3072 # articles.embedding halfvec(3072)

  def unit_vector(index)
    Array.new(DIMENSIONS, 0.0).tap { |v| v[index] = 1.0 }
  end

  test "임베딩이 없으면 빈 결과를 돌려준다" do
    article = articles(:ruby_article)
    article.update_column(:embedding, nil)

    assert_empty Articles::Similar.for(article)
  end

  test "자기 자신과 삭제·미확인 기사를 빼고 가까운 순으로 돌려준다" do
    source = articles(:ruby_article)
    near = articles(:youtube_ruby_talk)
    deleted = articles(:deleted_article)
    source.update_column(:embedding, unit_vector(0))
    near.update_columns(embedding: unit_vector(0), title_ko: "가까운 기사")
    deleted.update_column(:embedding, unit_vector(0))

    result = Articles::Similar.for(source)

    assert_equal near, result.first
    refute_includes result, source
    refute_includes result, deleted
  end

  test "limit 개수까지만 돌려준다" do
    source = articles(:ruby_article)
    source.update_column(:embedding, unit_vector(0))
    Article.kept.where.not(id: source.id).find_each do |a|
      a.update_columns(embedding: unit_vector(1), title_ko: a.title_ko || "확인됨")
    end

    assert_operator Articles::Similar.for(source, limit: 1).size, :<=, 1
  end
end
```

- [ ] **Step 2: 실패 확인**

Run: `bin/rails test test/functions/articles/similar_test.rb`
Expected: `NameError: uninitialized constant Articles::Similar`

- [ ] **Step 3: 구현**

`app/functions/articles/similar.rb`:

```ruby
# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  # 임베딩 코사인 거리로 가까운 기사를 찾는다. 기사 상세 HTML과 API가 함께 쓴다.
  module Similar
    class << self
      #: (Article article, ?limit: Integer) -> ActiveRecord::Relation
      def for(article, limit: 4)
        return Article.none if article.embedding.blank?

        Article.kept.confirmed.where.not(id: article.id)
               .nearest_neighbors(:embedding, article.embedding, distance: "cosine")
               .limit(limit)
      end
    end
  end
end
```

- [ ] **Step 4: 통과 확인**

Run: `bin/rails test test/functions/articles/similar_test.rb`
Expected: `3 runs, 0 failures, 0 errors`

- [ ] **Step 5: 컨트롤러가 함수를 쓰도록 교체**

`app/controllers/articles_controller.rb`에서 private `similar_articles` 메서드 전체를 삭제한다. `show`의 `@similar_articles = similar_articles`를 `@similar_articles = Articles::Similar.for(@article)`로 바꾼다. `similar_articles` 호출처가 더 없는지 `grep -rn "similar_articles" app/controllers`로 확인한다. 뷰 인자 이름 `similar_articles:`는 그대로 둔다.

- [ ] **Step 6: 기존 상세 테스트 회귀 확인**

Run: `bin/rails test test/controllers/articles_controller_test.rb && bundle exec rspec spec/requests/articles_show_schema_spec.rb spec/requests/articles_show_noindex_spec.rb`
Expected: 모두 0 failures

- [ ] **Step 7: RuboCop·Sorbet 후 Commit**

Run: `bin/rubocop app/functions/articles/similar.rb test/functions/articles/similar_test.rb app/controllers/articles_controller.rb && bundle exec srb tc --ignore=.delta/`
Expected: no offenses, `No errors!`

```bash
git add app/functions/articles/similar.rb test/functions/articles/similar_test.rb app/controllers/articles_controller.rb
git commit -m "refactor(articles): 유사 기사 조회를 Articles::Similar 함수 모듈로 추출

기사 상세 HTML과 곧 추가할 API가 같은 조회를 쓰도록 컨트롤러 private
메서드를 app/functions로 옮긴다. 동작 변화 없음.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: `CommentThread` 함수 모듈

**Files:**
- Create: `app/functions/comment_thread.rb`
- Create: `test/functions/comment_thread_test.rb`
- Modify: `app/components/comments/comments.rb`
- Modify: `sorbet/rbi/shims/data_definitions.rbi`

- [ ] **Step 1: 실패하는 테스트**

`test/functions/comment_thread_test.rb`:

```ruby
# frozen_string_literal: true

require "test_helper"

class CommentThreadTest < ActiveSupport::TestCase
  # Post 레코드 없이 트리 규칙만 검증한다(parent_id, created_at만 쓴다).
  Node = Struct.new(:id, :parent_id, :created_at)

  def node(id, parent_id, minutes_ago)
    Node.new(id, parent_id, minutes_ago.minutes.ago)
  end

  test "루트는 최신순, 답글은 오래된 순으로 depth와 함께 평탄화한다" do
    old_root = node(1, nil, 30)
    new_root = node(2, nil, 10)
    reply_late = node(3, 1, 5)
    reply_early = node(4, 1, 20)
    nested = node(5, 4, 1)

    entries = CommentThread.flatten([ old_root, new_root, reply_late, reply_early, nested ])

    assert_equal [ 2, 1, 4, 5, 3 ], entries.map { |e| e.comment.id }
    assert_equal [ 0, 0, 1, 2, 1 ], entries.map(&:depth)
  end

  test "부모가 목록에 없는 답글은 표시하지 않는다" do
    orphan = node(9, 999, 1)

    assert_empty CommentThread.flatten([ orphan ])
  end

  test "tree는 댓글 → 자식 트리 Hash를 돌려준다" do
    root = node(1, nil, 10)
    child = node(2, 1, 5)

    assert_equal({ root => { child => {} } }, CommentThread.tree([ root, child ]))
  end
end
```

- [ ] **Step 2: 실패 확인**

Run: `bin/rails test test/functions/comment_thread_test.rb`
Expected: `NameError: uninitialized constant CommentThread`

- [ ] **Step 3: 구현**

`app/functions/comment_thread.rb`:

```ruby
# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 댓글 트리 규칙: 루트는 최신순, 답글은 오래된 순.
# HTML 댓글 목록(Components::Comments::Comments)과 댓글 API가 같은 순서를 쓴다.
module CommentThread
  Entry = Data.define(:comment, :depth)

  class << self
    #: (Array[untyped] comments) -> Hash[untyped, untyped]
    def tree(comments)
      subtree(comments.group_by(&:parent_id), nil)
    end

    #: (Array[untyped] comments) -> Array[CommentThread::Entry]
    def flatten(comments)
      walk(tree(comments), 0)
    end

    private

    #: (Hash[untyped, Array[untyped]] grouped, untyped parent_id) -> Hash[untyped, untyped]
    def subtree(grouped, parent_id)
      nodes = (grouped[parent_id] || []).sort_by(&:created_at)
      nodes.reverse! if parent_id.nil?
      nodes.each_with_object({}) { |comment, tree| tree[comment] = subtree(grouped, comment.id) }
    end

    #: (Hash[untyped, untyped] tree, Integer depth) -> Array[CommentThread::Entry]
    def walk(tree, depth)
      tree.flat_map { |comment, children| [ Entry.new(comment:, depth:) ] + walk(children, depth + 1) }
    end
  end
end
```

`sorbet/rbi/shims/data_definitions.rbi` 끝에 추가한다.

```ruby
module CommentThread
  class Entry
    sig { returns(T.untyped) }
    def comment; end

    sig { returns(Integer) }
    def depth; end
  end
end
```

- [ ] **Step 4: 통과 확인**

Run: `bin/rails test test/functions/comment_thread_test.rb`
Expected: `3 runs, 0 failures, 0 errors`

- [ ] **Step 5: 컴포넌트가 함수를 쓰도록 교체**

`app/components/comments/comments.rb`에서 다음을 바꾼다.
- `@comments_tree = build_tree(@comments)` → `@comments_tree = CommentThread.tree(@comments)`
- private `build_tree`, `build_subtree` 두 메서드를 삭제한다.

- [ ] **Step 6: 댓글 화면 회귀 확인**

Run: `bin/rails test test/components test/controllers/articles_controller_test.rb test/controllers/posts_controller_test.rb`
Expected: 0 failures. 디렉터리나 파일이 없으면 `grep -rln "Comments::Comments\|comments_list" test spec`로 관련 테스트를 찾아 돌린다.

- [ ] **Step 7: RuboCop·Sorbet 후 Commit**

Run: `bin/rubocop app/functions/comment_thread.rb test/functions/comment_thread_test.rb app/components/comments/comments.rb && bundle exec srb tc --ignore=.delta/`

```bash
git add app/functions/comment_thread.rb test/functions/comment_thread_test.rb app/components/comments/comments.rb sorbet/rbi/shims/data_definitions.rbi
git commit -m "refactor(comments): 댓글 트리 규칙을 CommentThread 함수 모듈로 추출

루트 최신순·답글 오래된순 규칙을 HTML 컴포넌트와 곧 추가할 댓글 API가
함께 쓰도록 옮기고, depth 평탄화(flatten)를 추가한다.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: `GET /api/v1/articles/:slug` (기사 상세)

**Files:**
- Create: `app/serializers/article_detail_serializer.rb`
- Modify: `app/controllers/api/v1/articles_controller.rb`
- Modify: `config/routes.rb` (`namespace :api` → `resources :articles, only: %i[index]` 블록)
- Modify: `spec/requests/api/v1/articles_spec.rb`

- [ ] **Step 1: 실패하는 rswag spec**

`spec/requests/api/v1/articles_spec.rb`의 `self.pagination_schema` 정의 다음에 클래스 메서드를 추가한다.

```ruby
  def self.article_detail_schema
    base = article_schema
    {
      type: :object,
      properties: base[:properties].merge(
        display_title: { type: :string },
        introduction: { type: :string, nullable: true },
        body_html: { type: :string, nullable: true, description: '서버에서 sanitize한 본문 HTML' },
        conclusion: { type: :string, nullable: true },
        thumbnail_url: { type: :string, nullable: true }
      ),
      required: base[:required] + %w[display_title]
    }
  end
```

파일 끝 `end` 직전에 path를 추가한다.

```ruby
  path '/api/v1/articles/{slug}' do
    get '기사 상세 조회' do
      tags 'Articles'
      description 'AI 요약(핵심 항목·서론·본문 HTML·결론)을 포함한 기사 상세를 반환합니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '기사 slug'

      response '200', '기사 상세 반환 성공' do
        schema type: :object,
               properties: { article: article_detail_schema },
               required: %w[article]

        let(:slug) { articles(:ruby_article).slug }
        run_test! do |response|
          article = JSON.parse(response.body)['article']
          expect(article['slug']).to eq('ruby-3-4-features')
          expect(article['introduction']).to eq('Ruby 3.4가 출시되었습니다.')
          expect(article['body_html']).to include('성능 향상')
          expect(article['liked']).to be(false)
        end
      end

      response '404', '없거나 삭제된 기사' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:slug) { articles(:deleted_article).slug }
        run_test!
      end
    end
  end
```

`spec/swagger_helper.rb`에 `cookie_auth`가 아직 없으면 rswag가 정의되지 않은 scheme을 참조하게 된다. 그래서 이 Task의 Step 1에서 함께 추가한다. `components: { securitySchemes: { … } }`에 다음 항목을 넣는다.

```ruby
          cookie_auth: {
            type: :apiKey,
            in: :cookie,
            name: '_ruby_news_session',
            description: '같은 출처 SPA용 HttpOnly 세션 쿠키(Devise). SPA는 토큰을 다루지 않는다.'
          },
```

쿠키 이름은 `grep -rn "key:" config/initializers/session_store.rb`로 확인한다. 파일이 없으면 Rails 기본값 `_<app_name>_session`이다(`Rails.application.class.module_parent_name.underscore`). 확인한 실제 이름을 쓴다.

- [ ] **Step 2: 실패 확인**

Run: `bundle exec rspec spec/requests/api/v1/articles_spec.rb`
Expected: 새 예제 2개 실패(라우트 없음 `ActionController::RoutingError` 또는 404/HTML 응답)

- [ ] **Step 3: 라우트**

`config/routes.rb`의 `namespace :api do namespace :v1 do` 안 `resources :articles, only: %i[index] do`를 `only: %i[index show]`로 바꾼다. 그리고 블록 안 `collection do` 다음에 member 라우트 두 개를 추가한다(Task 4·5에서 쓴다).

```ruby
        member do
          get :similar
          get :posts, action: :comments
        end
```

- [ ] **Step 4: 상세 serializer**

`app/serializers/article_detail_serializer.rb`:

```ruby
# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 상세 API. 목록 속성(ArticleSerializer)에 AI 요약 상세를 더한다.
# 본문 마크다운은 HTML 화면과 같은 규칙(Inkmark trusted + sanitize)으로 서버에서 렌더링한다.
class ArticleDetailSerializer < ArticleSerializer
  attribute :display_title, &:display_title

  attribute :introduction do |article|
    ArticleShowPresenter.new(article).introduction
  end

  attribute :body_html do |article|
    body = ArticleShowPresenter.new(article).summary_body
    ActionController::Base.helpers.sanitize(Inkmark.to_html(body, options: { preset: :trusted })) if body
  end

  attribute :conclusion do |article|
    ArticleShowPresenter.new(article).conclusion
  end

  attribute :thumbnail_url do |article|
    next unless article.thumbnail.attached?

    Rails.application.routes.url_helpers.rails_blob_path(article.thumbnail, disposition: "inline", only_path: true)
  end
end
```

- [ ] **Step 5: 컨트롤러 액션**

`app/controllers/api/v1/articles_controller.rb`:
- `skip_before_action :authenticate_user!, only: %i[index others tag]` → `only: %i[index others tag show similar comments]`
- `tag` 액션 다음에 추가한다.

```ruby
  def show
    article = Article.kept.friendly.find(params[:id])
    render json: {
      article: ArticleDetailSerializer.new(article, params: {
        liked_ids: liked_article_ids([ article ]),
        boosted_ids: boosted_article_ids([ article ])
      }).serializable_hash
    }
  end
```

- [ ] **Step 6: 통과 확인**

Run: `bundle exec rspec spec/requests/api/v1/articles_spec.rb`
Expected: 0 failures

- [ ] **Step 7: RuboCop·Sorbet 후 Commit**

```bash
git add app/serializers/article_detail_serializer.rb app/controllers/api/v1/articles_controller.rb config/routes.rb spec/requests/api/v1/articles_spec.rb spec/swagger_helper.rb
git commit -m "feat(api): 기사 상세 API(GET /api/v1/articles/:slug)와 cookie_auth 계약 추가

SPA 기사 상세 화면용. 본문은 HTML 화면과 같은 규칙으로 서버에서 sanitize한
HTML을 내려준다. 같은 출처 SPA의 세션 쿠키 인증을 OpenAPI에 cookie_auth로
선언한다(기존 bearer_auth 유지).

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: `GET /api/v1/articles/:slug/similar`

**Files:**
- Modify: `app/controllers/api/v1/articles_controller.rb`
- Modify: `spec/requests/api/v1/articles_spec.rb`

- [ ] **Step 1: 실패하는 rswag spec** (articles_spec.rb 끝 `end` 직전)

```ruby
  path '/api/v1/articles/{slug}/similar' do
    get '유사 기사 조회' do
      tags 'Articles'
      description '임베딩 코사인 거리로 가까운 기사를 최대 4건 반환합니다. 임베딩이 없으면 빈 배열입니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '기사 slug'

      response '200', '유사 기사 반환 성공' do
        schema type: :object,
               properties: { articles: { type: :array, items: article_schema } },
               required: %w[articles]

        let(:slug) { articles(:ruby_article).slug }
        before do
          vector = Array.new(3072, 0.0).tap { |v| v[0] = 1.0 }
          articles(:ruby_article).update_column(:embedding, vector)
          articles(:youtube_ruby_talk).update_columns(embedding: vector, title_ko: '유사 기사')
        end

        run_test! do |response|
          slugs = JSON.parse(response.body)['articles'].map { |a| a['slug'] }
          expect(slugs).to include(articles(:youtube_ruby_talk).slug)
          expect(slugs).not_to include('ruby-3-4-features')
        end
      end

      response '404', '없는 기사' do
        let(:slug) { 'no-such-article' }
        run_test!
      end
    end
  end
```

- [ ] **Step 2: 실패 확인**

Run: `bundle exec rspec spec/requests/api/v1/articles_spec.rb -e '유사 기사'`
Expected: `AbstractController::ActionNotFound` 등으로 실패

- [ ] **Step 3: 구현** (`show` 다음)

```ruby
  def similar
    article = Article.kept.friendly.find(params[:id])
    articles = Articles::Similar.for(article).to_a
    render json: {
      articles: ArticleSerializer.new(articles, params: {
        liked_ids: liked_article_ids(articles),
        boosted_ids: boosted_article_ids(articles)
      }).serializable_hash
    }
  end
```

- [ ] **Step 4: 통과 확인**

Run: `bundle exec rspec spec/requests/api/v1/articles_spec.rb`
Expected: 0 failures

- [ ] **Step 5: Commit**

```bash
git add app/controllers/api/v1/articles_controller.rb spec/requests/api/v1/articles_spec.rb
git commit -m "feat(api): 유사 기사 API(GET /api/v1/articles/:slug/similar) 추가

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: `GET /api/v1/articles/:slug/posts` (댓글 읽기)

**Files:**
- Create: `app/serializers/comment_serializer.rb`
- Modify: `app/controllers/api/v1/articles_controller.rb`
- Modify: `spec/requests/api/v1/articles_spec.rb`

- [ ] **Step 1: 실패하는 rswag spec** (articles_spec.rb 끝 `end` 직전)

```ruby
  path '/api/v1/articles/{slug}/posts' do
    get '기사 댓글 조회' do
      tags 'Articles'
      description <<~DESC
        기사 댓글을 화면 표시 순서(루트 최신순, 답글 오래된순)로 평탄화해 반환합니다.
        depth는 들여쓰기 단계, reply_url은 답글 작성 화면(같은 출처 상대 경로)입니다.
      DESC
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '기사 slug'

      response '200', '댓글 반환 성공' do
        schema type: :object,
               properties: {
                 posts: {
                   type: :array,
                   items: {
                     type: :object,
                     properties: {
                       id: { type: :integer },
                       slug: { type: :string, nullable: true },
                       body: { type: :string },
                       created_at: { type: :string, format: 'date-time' },
                       likes_count: { type: :integer },
                       liked: { type: :boolean },
                       author_name: { type: :string, nullable: true },
                       author_avatar_url: { type: :string, nullable: true },
                       depth: { type: :integer },
                       reply_url: { type: :string, nullable: true }
                     },
                     required: %w[id body created_at depth liked likes_count]
                   }
                 }
               },
               required: %w[posts]

        let(:slug) { articles(:ruby_article).slug }
        run_test! do |response|
          posts = JSON.parse(response.body)['posts']
          comment = posts.find { |p| p['id'] == posts(:comment_post).id }
          expect(comment['depth']).to eq(0)
          expect(comment['reply_url']).to start_with('/posts/')
        end
      end

      response '404', '없는 기사' do
        let(:slug) { 'no-such-article' }
        run_test!
      end
    end
  end
```

spec 상단 `fixtures :articles, :users, :sites, :fedipub_actors`에 `:posts`를 추가한다.

- [ ] **Step 2: 실패 확인**

Run: `bundle exec rspec spec/requests/api/v1/articles_spec.rb -e '기사 댓글'`
Expected: 실패

- [ ] **Step 3: serializer**

`app/serializers/comment_serializer.rb`:

```ruby
# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 댓글 API. PostSerializer 속성에 표시용 depth와 답글 작성 경로를 더한다.
# depth는 params[:depths](post.id → Integer)로 받는다.
class CommentSerializer < PostSerializer
  attribute :depth do |post|
    params.fetch(:depths).fetch(post.id)
  end

  attribute :reply_url do |post|
    Rails.application.routes.url_helpers.post_path(post) if post.slug.present?
  end
end
```

- [ ] **Step 4: 컨트롤러 액션** (`similar` 다음)

```ruby
  # 라우트 이름은 posts(스펙 경로), 액션은 comments다(PostsController와 혼동 방지).
  def comments
    article = Article.kept.friendly.find(params[:id])
    entries = CommentThread.flatten(article.posts.comments.kept.includes(:user, :fedipub_actor).to_a)
    posts = entries.map(&:comment)
    render json: {
      posts: CommentSerializer.new(posts, params: {
        depths: entries.to_h { |e| [ e.comment.id, e.depth ] },
        liked_ids: Like.liked_ids_for(liker: current_user, likeable_type: "Post", likeable_ids: posts.map(&:id)),
        boosted_ids: Boost.boosted_ids_for(booster: current_user, boostable_type: "Post", boostable_ids: posts.map(&:id))
      }).serializable_hash
    }
  end
```

`includes(:user, :fedipub_actor)`: `PostSerializer#author_avatar_url`이 `post.fedipub_actor`를 읽기 때문이다. N+1 감지(Prosopite)가 테스트에서 경고하면 serializer가 읽는 연관을 추가한다. `article`, `parent`, `media_attachments`가 후보다.

- [ ] **Step 5: 통과 확인**

Run: `bundle exec rspec spec/requests/api/v1/articles_spec.rb`
Expected: 0 failures

- [ ] **Step 6: Commit**

```bash
git add app/serializers/comment_serializer.rb app/controllers/api/v1/articles_controller.rb spec/requests/api/v1/articles_spec.rb
git commit -m "feat(api): 기사 댓글 읽기 API(GET /api/v1/articles/:slug/posts) 추가

CommentThread 순서로 평탄화해 depth와 reply_url(같은 출처 상대 경로)을
함께 내려준다. 작성은 이번 범위가 아니며 기존 Phlex 화면이 맡는다.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: `SpaMeta` concern (경로 → meta 값 객체)과 ArticlesController 정리

**Files:**
- Create: `app/controllers/concerns/spa_meta.rb`
- Modify: `app/controllers/articles_controller.rb` (`prepare_article_metadata`, `build_news_article`, `article_speakable` 이동)
- Modify: `sorbet/rbi/shims/data_definitions.rbi`

기사 상세 HTML의 `<head>`를 검증하는 기존 회귀 테스트는 `spec/requests/articles_show_schema_spec.rb`와 `spec/requests/articles_show_noindex_spec.rb`다. 이 Task는 동작을 바꾸지 않는 이동이므로 이 두 spec이 그대로 통과해야 한다.

- [ ] **Step 1: 기준선**

Run: `bundle exec rspec spec/requests/articles_show_schema_spec.rb spec/requests/articles_show_noindex_spec.rb && bin/rails test test/controllers/articles_controller_test.rb`
Expected: 0 failures. 예제 수를 기록한다.

- [ ] **Step 2: concern 작성**

`app/controllers/concerns/spa_meta.rb`:

```ruby
# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

require "schema_dot_org/news_article"
require "schema_dot_org/breadcrumb_list"
require "schema_dot_org/creative_work"

# SPA가 대체하는 경로의 <head> 메타데이터를 값 객체로 만든다.
# - 기사 상세 HTML(ArticlesController#show)은 ivar로 옮겨 기존 Layout::MetaTags /
#   Layout::StructuredData가 렌더링한다.
# - meta 계약 API(Api::V1::MetaController)는 JSON으로 직렬화한다.
# request·url helper·I18n이 필요해 함수 모듈이 아닌 컨트롤러 concern이다.
module SpaMeta
  extend ActiveSupport::Concern

  Page = Data.define(
    :title, :description, :keywords, :robots_noindex,
    :og_type, :og_image, :og_article, :news_article, :breadcrumbs
  )

  private

  # SPA 경로 하나에 대한 Page. 해당 없는 경로면 nil.
  # 기사 상세에서 기사가 없으면 ActiveRecord::RecordNotFound를 그대로 올린다.
  #: (String path) -> SpaMeta::Page?
  def spa_meta_for(path)
    route = Rails.application.routes.recognize_path(path, method: :get)
    return unless route[:controller] == "articles"

    case route[:action]
    when "show" then article_meta(Article.kept.friendly.find(route[:id]))
    when "index" then listing_meta(t("articles.index.title"))
    when "others" then listing_meta(t("articles.others.title"))
    when "tag" then listing_meta(t("articles.tagged.title", tag: route[:keyword]))
    end
  rescue ActionController::RoutingError
    nil
  end

  #: (SpaMeta::Page page) -> void
  def assign_spa_meta(page)
    @robots_noindex = page.robots_noindex
    @page_title = page.title
    @page_description = page.description
    @page_keywords = page.keywords
    @og_type = page.og_type
    @og_image = page.og_image
    @og_article = page.og_article
    @news_article = page.news_article
    @breadcrumbs = page.breadcrumbs
  end

  #: (String title) -> SpaMeta::Page
  def listing_meta(title)
    Page.new(
      title:, description: t("layout.default_description"), keywords: nil, robots_noindex: false,
      og_type: "website", og_image: nil, og_article: nil, news_article: nil, breadcrumbs: nil
    )
  end

  #: (Article article) -> SpaMeta::Page
  def article_meta(article)
    title = article.display_title
    description = article.summary_key_preview
    tags = article.tags.map(&:name)
    og_image = rails_blob_url(article.thumbnail, disposition: "inline") if article.thumbnail.attached?
    og_article = {
      published_time: article.published_at&.iso8601,
      modified_time: article.updated_at.iso8601,
      tag: tags.presence
    }.compact

    Page.new(
      title:,
      description:,
      keywords: (tags.join(",") if tags.any?),
      # 현재 로케일(.jp=ja) 번역이 없으면 한국어 원문으로 폴백된 상태이므로,
      # 검색/AI에 "한국어를 일본어로" 노출하지 않도록 noindex 처리한다.
      robots_noindex: !article.available_in?(I18n.locale),
      og_type: "article",
      og_image:,
      og_article:,
      news_article: (news_article_schema(article, title:, description:, og_image:, og_article:) if title.present?),
      breadcrumbs: SchemaDotOrg.make_breadcrumbs([
        { name: t("layout.nav.home"), url: root_url },
        { name: t("articles.index.heading"), url: articles_url },
        { name: title }
      ])
    )
  end

  def news_article_schema(article, title:, description:, og_image:, og_article:)
    # publisher(발행 주체)는 쿠키·사용자 로케일이 아니라 실제 요청 호스트로
    # 결정한다. in_language는 실제 렌더 콘텐츠 언어이므로 I18n.locale을 쓴다.
    publisher = HomeController.publisher_schema(Hosts.locale_for_host(request.host))
    attrs = {
      headline: title,
      description:,
      url: article_url(article),
      date_published: og_article[:published_time],
      date_modified: og_article[:modified_time],
      in_language: I18n.locale == :ja ? "ja-JP" : "ko-KR",
      is_based_on: article.url,
      translation_of_work: SchemaDotOrg::CreativeWork.new(url: article.url),
      speakable: SchemaDotOrg::SpeakableSpecification.new(css_selector: [ "h1", "#article-detail-body" ]),
      author: publisher,
      publisher: publisher
    }
    attrs[:image] = og_image if og_image
    SchemaDotOrg::NewsArticle.new(**attrs)
  end
end
```

`sorbet/rbi/shims/data_definitions.rbi` 끝에 추가한다.

```ruby
module SpaMeta
  class Page
    sig { returns(String) }
    def title; end

    sig { returns(T.nilable(String)) }
    def description; end

    sig { returns(T.nilable(String)) }
    def keywords; end

    sig { returns(T::Boolean) }
    def robots_noindex; end

    sig { returns(String) }
    def og_type; end

    sig { returns(T.nilable(String)) }
    def og_image; end

    sig { returns(T.nilable(T::Hash[Symbol, T.untyped])) }
    def og_article; end

    sig { returns(T.untyped) }
    def news_article; end

    sig { returns(T.untyped) }
    def breadcrumbs; end
  end
end
```

- [ ] **Step 3: ArticlesController를 concern으로 교체**

`app/controllers/articles_controller.rb`:
1. `include RateLimiting` 다음 줄에 `include SpaMeta`를 추가한다.
2. `show`의 `prepare_article_metadata`를 `assign_spa_meta(article_meta(@article))`로 바꾼다.
3. private `prepare_article_metadata`, `build_news_article`, `article_speakable` 세 메서드를 삭제한다.
4. 파일 상단 `require "schema_dot_org/…"` 3줄은 다른 곳에서 쓰지 않으면 삭제한다(concern이 require한다). 확인: `grep -n "SchemaDotOrg" app/controllers/articles_controller.rb`.

- [ ] **Step 4: 회귀 확인**

Run: Step 1과 같은 명령
Expected: Step 1과 같은 예제 수, 0 failures

- [ ] **Step 5: RuboCop·Sorbet·Packwerk 후 Commit**

Run: `bin/rubocop app/controllers/concerns/spa_meta.rb app/controllers/articles_controller.rb && bundle exec srb tc --ignore=.delta/ && bin/packwerk check`

```bash
git add app/controllers/concerns/spa_meta.rb app/controllers/articles_controller.rb sorbet/rbi/shims/data_definitions.rbi
git commit -m "refactor(articles): 기사 메타데이터 생성을 SpaMeta concern 값 객체로 추출

기사 상세 HTML과 곧 추가할 meta 계약 API가 같은 값을 쓰도록 컨트롤러
private 메서드를 SpaMeta::Page(Data.define)로 옮긴다. 기사 목록·태그·
others 경로의 meta도 같은 concern이 만든다. HTML head 출력은 동일하다.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: `GET /api/v1/meta?path=` (meta 계약)

**Files:**
- Create: `app/controllers/api/v1/meta_controller.rb`
- Create: `spec/requests/api/v1/meta_spec.rb`
- Modify: `config/routes.rb`

- [ ] **Step 1: 실패하는 rswag spec**

`spec/requests/api/v1/meta_spec.rb`:

```ruby
# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'API V1 Meta', type: :request do
  fixtures :articles, :users, :sites, :fedipub_actors, :tags, :taggings

  path '/api/v1/meta' do
    get 'SPA 경로 메타데이터' do
      tags 'Meta'
      description <<~DESC
        SPA 셸 HTML의 <head>에 넣을 경로별 메타데이터(meta 계약)입니다.
        셸 서빙 쪽은 이 값을 title, description, robots, canonical, OG 태그, JSON-LD script로 렌더링합니다.
        지원하는 경로: /articles, /others, /tag/{keyword}, /articles/{slug}. 그 밖의 경로나 없는 기사는 404입니다.
      DESC
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :path, in: :query, type: :string, required: true, description: 'SPA 경로 (예: /articles/ruby-3-4-features)'

      response '200', '메타데이터 반환 성공' do
        schema type: :object,
               properties: {
                 lang: { type: :string, description: '<html lang> 값' },
                 title: { type: :string },
                 description: { type: :string, nullable: true },
                 keywords: { type: :string, nullable: true },
                 robots: { type: :string, enum: [ 'index, follow', 'noindex, follow' ] },
                 canonical: { type: :string },
                 og: {
                   type: :object,
                   properties: {
                     type: { type: :string },
                     image: { type: :string, nullable: true },
                     published_time: { type: :string, nullable: true },
                     modified_time: { type: :string, nullable: true },
                     tag: { type: :array, items: { type: :string }, nullable: true }
                   },
                   required: %w[type]
                 },
                 json_ld: { type: :array, items: { type: :object } }
               },
               required: %w[lang title robots canonical og json_ld]

        let(:path) { '/articles/ruby-3-4-features' }
        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['title']).to eq(articles(:ruby_article).display_title)
          expect(body['og']['type']).to eq('article')
          expect(body['canonical']).to end_with('/articles/ruby-3-4-features')
          expect(body['json_ld'].map { |j| j['@type'] }).to include('NewsArticle', 'BreadcrumbList')
        end
      end

      response '200', '목록 경로' do
        let(:path) { '/articles' }
        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['og']['type']).to eq('website')
          expect(body['json_ld']).to eq([])
        end
      end

      response '404', 'SPA 경로가 아니거나 없는 기사' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]
        let(:path) { '/articles/no-such-article' }
        run_test!
      end
    end
  end
end
```

`fixtures`의 `:tags, :taggings`는 `test/fixtures`에 해당 파일이 있을 때만 남긴다(`ls test/fixtures | grep -i tag`). 없으면 지운다.

- [ ] **Step 2: 실패 확인**

Run: `bundle exec rspec spec/requests/api/v1/meta_spec.rb`
Expected: 라우팅 실패

- [ ] **Step 3: 라우트**

`config/routes.rb`의 `namespace :api do namespace :v1 do` 안, `get "feed", …` 다음 줄에 추가한다.

```ruby
      get "meta", to: "meta#show", as: :meta
```

- [ ] **Step 4: 컨트롤러**

`app/controllers/api/v1/meta_controller.rb`:

```ruby
# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# meta 계약: SPA 셸 <head>용 경로별 메타데이터.
class Api::V1::MetaController < Api::V1::BaseController
  include SpaMeta

  skip_before_action :authenticate_user!

  def show
    path = params.require(:path).to_s
    page = spa_meta_for(path)
    return render(json: { error: "not_found" }, status: :not_found) unless page

    render json: {
      lang: I18n.locale.to_s,
      title: page.title,
      description: page.description,
      keywords: page.keywords,
      robots: page.robots_noindex ? "noindex, follow" : "index, follow",
      canonical: "#{request.base_url}#{path}",
      og: { type: page.og_type, image: page.og_image }.merge(page.og_article || {}),
      json_ld: [ page.news_article, page.breadcrumbs ].compact.map(&:to_json_struct)
    }
  end
end
```

`Api::V1::BaseController`가 `ActiveRecord::RecordNotFound`를 `{error: "not_found"}` 404로 바꾼다. 그래서 없는 기사는 `spa_meta_for`에서 올라오는 예외로 처리된다.

`path`에 쿼리스트링이나 프래그먼트가 붙어 오면 `recognize_path`가 처리하지 못할 수 있다. Step 5가 통과하면 그대로 둔다.

- [ ] **Step 5: 통과 확인**

Run: `bundle exec rspec spec/requests/api/v1/meta_spec.rb`
Expected: 0 failures. `json_ld`의 `@type` 검사가 실패하면 원인은 `to_json_struct` 출력 키 형식이다. `bin/rails runner 'puts SchemaDotOrg::CreativeWork.new(url: "x").to_json_struct.inspect'`로 키를 확인하고, 기대값을 실제 키(`"@type"`)에 맞춘다.

- [ ] **Step 6: RuboCop·Sorbet·Packwerk 후 Commit**

```bash
git add app/controllers/api/v1/meta_controller.rb spec/requests/api/v1/meta_spec.rb config/routes.rb
git commit -m "feat(api): meta 계약 API(GET /api/v1/meta?path=) 추가

SPA 셸 서빙 쪽이 경로별 title·description·robots·canonical·OG·JSON-LD를
렌더링할 수 있도록 SpaMeta 값을 JSON으로 내려준다. SPA 경로가 아니거나
없는 기사는 404 {error: not_found}.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 8: 계약 문서 재생성과 전체 검증

**Files:**
- Modify: `spec/swagger_helper.rb` (info description 인증 절)
- Regenerate: `swagger/v1/swagger.yaml`

- [ ] **Step 1: 인증 설명 갱신**

`spec/swagger_helper.rb`의 `info.description`에서 `## Authentication` 절을 다음으로 바꾼다.

```ruby
          ## Authentication
          - **cookie_auth**: 같은 출처 SPA는 HttpOnly 세션 쿠키로 인증한다. 토큰을 다루지 않는다.
            `GET /api/v1/account`가 401이면 로그인 화면으로 보낸다.
          - **bearer_auth**: 그 밖의 클라이언트는 JWT Bearer 토큰을 `Authorization: Bearer <access_token>` 헤더로 보낸다.
```

- [ ] **Step 2: 재생성**

Run: `RAILS_ENV=test bundle exec rake rswag:specs:swaggerize`
Expected: 오류 없이 끝나고, `git diff --stat swagger/v1/swagger.yaml`에 변경이 있다. diff에 다음이 들어 있는지 확인한다.
- `cookie_auth`
- `/api/v1/articles/{slug}`, `/api/v1/articles/{slug}/similar`, `/api/v1/articles/{slug}/posts`, `/api/v1/meta`

- [ ] **Step 3: 전체 검증**

Run: `bundle exec rspec && bin/rails test && bin/rake quality && bundle exec srb tc --ignore=.delta/ && bin/packwerk check && bin/rubocop`
Expected: 모두 통과. 품질 게이트 수치를 기록한다. 기준선은 Line 82.17% / Branch 64.47% / Flog class max 287.75(기준 289)다. Flog class max가 289를 넘으면 원인 클래스를 확인한다. `Api::V1::ArticlesController`가 커졌다면 `similar`·`comments` 직렬화 부분을 private 메서드로 나눈다.

- [ ] **Step 4: Commit**

```bash
git add spec/swagger_helper.rb swagger/v1/swagger.yaml
git commit -m "docs(api): swagger.yaml 재생성 — 상세·유사·댓글·meta API와 cookie_auth

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

- [ ] **Step 5: graphify 갱신**

Run: `graphify update .`
