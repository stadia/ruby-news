# ParadeDB 기사 검색 구현 계획 (PR 1·2)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 기사 검색의 매칭과 순위를 `pg_search`(ParadeDB) BM25로 바꾼다.

**Architecture:** `articles`에 ParadeDB 인덱스 하나를 둔다. 새 함수 모듈 `Articles::KeywordSearch`가 개념별 BM25 후보를 만들고, 기존 `Articles::Searchable`의 두 스코프가 이를 단계(전체 → 일부 → 의미 전용)와 점수 순으로 정렬한다. 스코프 이름과 인자는 그대로라 호출부는 바뀌지 않는다.

**Tech Stack:** Rails 8.1, PostgreSQL 18, `pg_search` 0.28.3, `rails-paradedb` 0.23.0, Minitest

**Spec:** `docs/rubypowers/specs/2026-12-22-paradedb-search-design.md`

**범위:** PR 1 = Task 1~2, PR 2 = Task 3~6(PR 1 브랜치 위 스택). PR 3(옛 젬·테이블·확장·mecab 제거)은 PR 2가 운영에서 안정된 뒤 별도 계획으로 쓴다. 그때까지 `pg_search_documents`는 계속 갱신해 되돌릴 수 있게 둔다.

## Global Constraints

- 테스트 DB: `export TEST_DATABASE_URL=postgres://postgres:postgres@localhost:5433/ra-news_test` (Apple `container`의 `ra-pg18-test`, 새 `ra-pg:18`).
- `db/schema.rb`는 `AGENTS.md`의 새 DB 절차로 덤프한다. 개발 DB 덤프를 커밋하지 않는다.
- 젬을 추가한 커밋에 `RUBYOPT="-r$PWD/sorbet/tapioca/skip_broken_rbs_rewrite.rb" bin/tapioca gem` 결과를 함께 넣는다.
- 함수 모듈은 `app/functions/`에 `class << self`로 쓰고, 소스에 `T.must`·`T.let`을 넣지 않는다.
- 검색어는 항상 바인드나 젬의 노드로 넘긴다. SQL 문자열에 끼워 넣지 않는다.
- 테스트는 목록에서 하나씩 Red → Green으로 진행한다(Canon TDD).
- 벡터 검색(`HybridSearch`)의 모델, 차원, HNSW 설정은 바꾸지 않는다.

## 확인된 사실 (2026-12-22, `ra-pg:18` 실험)

- `pdb.lindera('korean','stemmer=english')`: `레일즈에서` → `레일 즈 에서`, `Rails8` → `rail 8`. 구문(`###`) 검색으로 `코드`가 `레코드`에 걸리지 않는다.
- 정규식 토크나이저 `[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)*[+#]*`: `C++의` → `c++`, `4.0.10`과 `node.js`는 한 토큰.
- `ngram(2,2,positions=true)` + 구문 검색은 일본어 부분 문자열(`パフォ`)을 찾는다.
- 중첩 JSONB는 경로를 지정해야 찾아진다. 그래서 요약은 평문 열로 색인한다.
- 커밋 전 트랜잭션에서 넣은 행도 검색된다(트랜잭션 테스트 가능). `UNION ALL` CTE 안에서 `pdb.score`가 동작한다.
- 확장이 `enable_extension "paradedb.pg_search"`로 덤프되면 새 DB에서 로드가 실패한다. `"pg_search"`면 덤프와 로드가 왕복한다.

## Review Focus

1. 따옴표가 안 닫힌 질의, `title:(`, `\`, `*` 같은 문법 문자: 오류 없이 결과나 빈 목록을 낸다. (Task 3)
2. 제외만 있는 질의(`-rails`): 그 단어가 없는 기사를 낸다. (Task 4)
3. `title_ja`나 요약이 `NULL`인 기사: 다른 필드로 찾아진다. (Task 3)
4. 콜백을 건너뛰고 요약을 고친 기사(`PlaceholderLinks.repair_all`): 새 요약으로 찾아진다. (Task 2)
5. 폐기된 기사: 관리 화면 검색에도 나오지 않는다(지금과 같음). (Task 4)

---

### Task 1: 젬과 `pg_search` 확장

**Files:**
- Modify: `Gemfile`, `Gemfile.lock`, `sorbet/rbi/gems/`, `config/initializers/schema_dumper_create_schema.rb`, `config/database.yml`, `db/schema.rb`
- Create: `db/migrate/20261222000000_enable_pg_search.rb`
- Test: `test/initializers/schema_dumper_create_schema_test.rb`(같은 대상의 기존 테스트가 있으면 거기에 추가)

**Interfaces:**
- Produces: `ParadeDB::Model`, `ParadeDB::Tokenizer`, 마이그레이션 헬퍼 `add_paradedb_index`/`remove_paradedb_index`

- [ ] **Step 1: 실패하는 테스트 작성** — `test "pg_search 확장은 스키마 접두사 없이 덤프한다"`: 덤프 문자열이 `enable_extension "pg_search"`를 포함하고 `paradedb.pg_search`를 포함하지 않는다.
- [ ] **Step 2: 젬 추가** — `gem "rails-paradedb", "~> 0.23.0", require: "parade_db"`, `bundle install`, RBI 생성.
- [ ] **Step 3: 마이그레이션** — `up`은 `enable_extension "pg_search"`, `down`은 `disable_extension "pg_search"`. 실행 후 Step 1이 `paradedb.pg_search` 때문에 실패하는지 확인한다.
- [ ] **Step 4: 덤퍼 보강** — `IdempotentCreateSchemaDump`에 private `extensions(stream)`을 추가해 `"paradedb.pg_search"`를 `"pg_search"`로 바꾼다. `schemas`와 같은 방식으로, Rails에서 `extensions`가 없어지면 예외를 낸다.
- [ ] **Step 5: 경고 끄기** — `config/database.yml`의 `default.variables`에 `paradedb.planner_warnings: "off"`를 추가한다(공개 범위 조건을 인덱스 밖에서 거르는 것은 의도다).
- [ ] **Step 6: 새 DB 절차로 `db/schema.rb`를 덤프하고 왕복 확인** — `RAILS_ENV=test bin/rails db:drop:primary db:create:primary db:schema:load:primary db:schema:dump:primary && git diff --exit-code -- db/schema.rb`. Expected: 차이 없음.
- [ ] **Step 7: 테스트, `srb tc`, 커밋** — `feat(search): pg_search 확장과 rails-paradedb 젬을 추가한다`

### Task 2: 요약 평문 열과 검색 인덱스

**Files:**
- Modify: `app/models/article.rb`, `app/functions/articles/placeholder_links.rb`, `db/schema.rb`
- Create: `db/migrate/20261222000001_add_search_texts_to_articles.rb`, `db/migrate/20261222000002_add_paradedb_index_to_articles.rb`
- Test: `test/models/article_test.rb`, `test/functions/articles/placeholder_links_test.rb`

**Interfaces:**
- Consumes: 기존 `Article#search_summary_attributes` → `{ search_key_text:, search_detail_text: }`
- Produces: `articles.search_key_text`, `articles.search_detail_text`(text), 인덱스 `articles_search_idx`. 필드는 `title`, `title_ko`, `title_ja`, `search_key_text`, `search_detail_text`, `body`이고, 각 필드는 기본(한국어)과 별칭 `<필드>_code`, `<필드>_gram`을 가진다.

- [ ] **Step 1: 테스트(하나씩)**
  - `"저장하면 요약 평문 열을 채운다"`: `summary_key: ["캐시 적용"]`으로 저장하면 `search_key_text == "캐시 적용"`
  - `"without_toast는 검색 평문 열을 읽지 않는다"`: `Article.without_toast.first.has_attribute?(:search_detail_text)`가 `false`
  - `"repair_all은 검색 평문도 갱신한다"`: 고친 뒤 `article.reload.search_detail_text`에 옛 URL이 없다
- [ ] **Step 2: 열 추가 마이그레이션** — `disable_ddl_transaction!`, `ADD COLUMN IF NOT EXISTS` 두 개, 백필. 백필 식은 `20261219140000_add_article_summaries_to_pg_search_documents.rb`의 `SET` 절을 그대로 쓰되 대상만 `articles`로 바꾼다. `down`은 두 열 제거.
- [ ] **Step 3: 모델** — `before_save { assign_attributes(search_summary_attributes) }`, `without_toast` 제외 목록에 두 열 추가, `include ParadeDB::Model`. `repair_all`의 `update_columns`에는 고친 값으로 계산한 `search_summary_attributes`를 합친다.
- [ ] **Step 4: 인덱스 마이그레이션** — `add_paradedb_index :articles, name: "articles_search_idx", fields: { id: {}, ... }`. 필드마다 아래 세 토크나이저를 둔다. 마이그레이션 안에 상수로 고정하고 앱 코드를 참조하지 않는다.

```ruby
T = ParadeDB::Tokenizer
CODE = '[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)*[+#]*'
{ tokenizers: [
  T.lindera("korean", options: { stemmer: "english" }),
  T.regex_pattern(CODE, options: { alias: "#{field}_code" }),
  T.ngram(2, 2, options: { alias: "#{field}_gram", positions: true })
] }
```

- [ ] **Step 5: 새 DB 덤프, 왕복 확인, 전체 테스트** — Task 1 Step 6과 같은 명령, 이어서 `bin/rails test`와 `bundle exec rspec`. Expected: 모두 통과(검색 동작은 아직 그대로).
- [ ] **Step 6: 커밋 후 PR 1** — 본문에 운영 순서를 적는다: `shared_preload_libraries` 확인 → 마이그레이션 직접 실행 → 앱 교체 → 교체 전 구버전이 저장한 기사용으로 백필 `UPDATE` 한 번 더.

### Task 3: `Articles::KeywordSearch` 개념 매칭

**Files:**
- Create: `app/functions/articles/keyword_search.rb`, `test/functions/articles/keyword_search_test.rb`

**Interfaces:**
- Consumes: `articles_search_idx`, `Articles::SearchAliases.match_names(names)`
- Produces:
  - `WEIGHTS = { title: 5, title_ko: 5, title_ja: 5, search_key_text: 3, search_detail_text: 2, body: 1 }`(초기값, Task 6에서 조정)
  - `VERSION = /\A[0-9]+(?:\.[0-9]+)*\z/`
  - `match(articles, names) -> ActiveRecord::Relation`: 이름과 필드를 모두 OR로 묶은 기사 관계. 필드 가중치는 `ParadeDB.boost`로 준다
  - `stopword?(word) -> bool`

단어 종류별 검색 방법(위에서부터 먼저 맞는 것):

| 단어 | 필드 별칭 | 연산 |
|---|---|---|
| `VERSION` | `_code` | `regex("#{Regexp.escape(word)}(\\.[0-9]+)*")` |
| 별칭 `js` | `_code` | `near(ParadeDB.prox_not("js", "node", pre_distance: 1))` |
| `c`, `java`, 또는 `+` `#` `_` `.`을 포함한 ASCII 단어 | `_code` | `term(word.downcase)` |
| 가나·한자를 포함한 2자 이상 | `_gram` | `phrase(word)` |
| 그 밖 | 기본 | `phrase(word)` |

`stopword?`는 기존 `korean` 사전이 버리던 것 중 영어는 `numnode(websearch_to_tsquery('english', ?)) = 0`으로, 한국어는 상수 `%w[그리고 또는 및 에서]`로 판정한다.

- [ ] **Step 1: 테스트(하나씩 Red → Green)** — 기사는 `update_columns(title:, body:, ...)`로 준비한다.
  - `성능`은 `성능을`이 든 본문과 맞고, `코드`는 `레코드`와 맞지 않는다
  - `test`는 `testing`과 맞고, `rspec`은 `perspective`와 맞지 않는다
  - `C`·`C++`·`C#`·`Java`·`JavaScript`는 각각 자기 기사만 찾는다
  - `4.0`은 `4.0.10`과 맞고 `3.4.0`·`4.05`와는 맞지 않는다
  - `パフォ`는 `パフォーマンス`와 맞는다
  - `rails` 별칭 그룹은 `레일즈`만 있는 기사도 찾는다
  - `JS`는 `JS와 도구`와 맞고 `Node JS`·`JSON`·`Node.js`와는 맞지 않는다
  - 같은 단어라면 제목에 있는 기사의 `pdb.score`가 본문에만 있는 기사보다 높다
  - `title_ja`와 요약이 `NULL`이어도 본문으로 찾는다
  - `title:(`, `a\\`, `*`, `'; --`, `"ruby`는 예외를 내지 않는다
  - `stopword?`: `on`, `to`, `그리고`는 참, `rails`, `성능`은 거짓
- [ ] **Step 2: `srb tc`, rubocop, 커밋** — `feat(search): BM25 개념 매칭 함수를 추가한다`

### Task 4: 엄격한 검색 전환 (`full_text_search_for`)

**Files:**
- Modify: `app/functions/articles/keyword_search.rb`, `app/models/concerns/articles/searchable.rb`
- Test: `test/models/concerns/articles/searchable_test.rb`, `test/functions/articles/keyword_search_test.rb`, `test/controllers/madmin/articles_controller_test.rb`, `test/functions/articles/hybrid_search_test.rb`

**Interfaces:**
- Produces:
  - `KeywordSearch.match_all(articles, concepts) -> ActiveRecord::Relation`: 개념별 `match`를 `and`로 묶는다
  - `KeywordSearch.explicit(articles, term) -> ActiveRecord::Relation`
  - `KeywordSearch.tag_hits(names, articles = nil)`, `KeywordSearch.query_tag_names(normalized_term)`: `SearchMatcher`에서 그대로 옮긴다

`explicit` 규칙: `/-?"[^"]*"|\S+/`로 토큰을 나누고 괄호는 버린다. 단독 `or`(대소문자 무관)는 앞뒤 AND 묶음을 나눈다. `-`로 시작하는 토큰은 `where.not(id: match(...).select(:id))`로 뺀다. 별칭은 확장하지 않는다. 제외만 있는 묶음은 점수 0으로 둔다.

- [ ] **Step 1: 기존 테스트의 준비 코드 교체** — `index_article`이 `PgSearch::Document` 대신 `articles`의 `title`·`title_ko`·`title_ja`·`search_*_text`를 비우고 `body`에 문구를 넣게 한다. `to_tsvector` 갱신문은 지운다. 실행해 실패하는 테스트를 목록으로 남긴다.
- [ ] **Step 2: 추가 테스트** — `"-performance"`는 그 단어가 없는 기사를 낸다. 폐기된 기사는 관리 화면 검색에 나오지 않는다. 생성된 SQL에 `to_tsquery`와 `pg_search_documents`가 없다.
- [ ] **Step 3: 스코프 구현** — `deleted_at IS NULL`을 항상 건다. 문서 후보는 `pdb.score`, 태그 후보는 0점. 정렬은 점수 → `created_at` → `id` 내림차순으로 지금과 같다. 불용어 판정은 `KeywordSearch.stopword?`로 바꾼다.
- [ ] **Step 4: Step 1의 목록이 빌 때까지 통과시키고 커밋** — 단독 `레일스` 질의가 문장 속 `레일스`를 찾게 된 것처럼 나아진 결과는 기대값을 고치고 이유를 커밋에 적는다. 정답이 빠지는 쪽으로는 기대값을 고치지 않는다.

### Task 5: 단계별 검색 전환 (`tiered_search_for`)

**Files:**
- Modify: `app/functions/articles/keyword_search.rb`, `app/models/concerns/articles/searchable.rb`
- Delete: `app/functions/articles/search_matcher.rb`, `app/functions/articles/search_ranking.rb`, `test/functions/articles/search_ranking_test.rb`
- Create: `test/functions/articles/tiered_search_test.rb`
- Test: `test/functions/articles/query_test.rb`, `test/functions/articles/search_test.rb`, `test/controllers/spa_controller_test.rb`

**Interfaces:**
- Produces:
  - `KeywordSearch.sources(concepts, normalized_term, articles:) -> Array[ActiveRecord::Relation]`, 열은 `article_id, score, concept`
  - `KeywordSearch.concept_idf(articles)`, `KeywordSearch.tier_hits(size, numeric: [])`: 기존 식에서 `grade`·`tagged`·`titled`를 뺀 것
  - `TAG_SCORE = 10`(초기값, Task 6에서 조정)

`sources`의 개념 0은 전체 일치 근거다. 질의 전체 태그(`TAG_SCORE × 개념 수`)와 세 제목 필드의 `phrase(normalized_term)`가 여기에 든다. 기본 토크나이저가 `Rails8`을 `rail 8`로 나누므로 `Rails 8` 구문으로 찾는다. 일부 일치 조건(IDF 절반 이상, `MIN_INFORMATION` = ln 5, 숫자만 맞은 기사 제외)은 그대로 둔다.

정렬: 단계 → 점수 합(BM25) → 의미 전용은 `semantic_ids` 순 → 동점은 `vector_ids` 순 → `published_at` → `id`.

- [ ] **Step 1: 테스트(하나씩)** — `search_ranking_test.rb`에서 유지하는 규칙만 옮긴다.
  - 전체 일치가 점수가 더 높은 일부 일치보다 앞선다
  - 같은 단계에서 제목 일치가 본문 일치보다 앞서고, 희귀한 단어가 맞은 기사가 흔한 단어만 맞은 기사보다 앞선다
  - `Rails 8`은 제목이 `Rails8`인 기사를 전체 일치로 본다
  - 질의 전체 태그는 밑줄 저장 표기(`claude_code`, `ruby_4_0`)도 찾는다
  - 숫자·버전만 맞은 기사는 일부 일치가 아니다
  - 삭제·미확정 기사의 태그는 IDF를 바꾸지 않는다
  - 의미 전용 기사는 `semantic_ids` 순서를 지키고 기사는 한 번씩만 나온다
  - 10단어를 넘으면 의미 전용만 남는다
- [ ] **Step 2: 구현 후 두 옛 모듈과 테스트 삭제** — `JAPANESE_KANA_REGEX`는 `Searchable`로 옮긴다. `git grep -nE 'SearchMatcher|SearchRanking' -- app lib test script`가 비어야 한다.
- [ ] **Step 3: 전체 검증** — `bundle exec rspec`, `bin/rails test`, `srb tc`, `rubocop`, `bin/packwerk check`, `bin/rake quality`
- [ ] **Step 4: 커밋** — `feat(search): 기사 검색 순위를 BM25로 바꾼다`

### Task 6: 품질 평가와 문서

**Files:**
- Modify: `test/support/article_search_quality.rb`, `docs/quality/article-search-baseline.md`, `docs/quality/article-search-production-eval.md`, `app/functions/articles/SPEC.md`, `script/article_search_benchmark.rb`, `script/article_search_benchmark_support.rb`, `lib/tasks/search_benchmark.rake`, `config/database.yml`(주석)

- [ ] **Step 1: 고정 평가 세트** — 준비 코드를 `articles` 저장으로 바꾸고 `bin/rails test test/functions/articles/search_quality_test.rb`를 돌린다. 모든 질의에서 정답이 결과에 남고 NDCG@10이 이전 값 이상이어야 한다. 아니면 `WEIGHTS`·`TAG_SCORE`를 조정한다. 통과한 뒤에만 `ARTICLE_SEARCH_BASELINE_WRITE=1`로 다시 만든다.
- [ ] **Step 2: 운영 질의 58개 비교** — **사용자 준비 필요:** 운영 DB 복제본(PostgreSQL 18, `pg_search` 포함). 복제본에 PR 1 마이그레이션을 적용하고 `article-search-production-eval.md` 절차로 main과 이 브랜치를 비교한다.
- [ ] **Step 3: 판정** — 상위 10 제목 적중 합계가 전환 전 이상이고 첫 페이지 p95가 전환 전 이하면 통과. 실패하면 가중치를 조정해 다시 재고, 그래도 실패하면 PR 2를 머지하지 않고 결과를 사용자에게 알린다.
- [ ] **Step 4: 문서와 측정 스크립트 갱신** — `SPEC.md` 검색 계약을 새 규칙으로 고치고, 벤치마크가 `pg_search_documents` 대신 `articles`에 데이터를 넣게 한다.
- [ ] **Step 5: 커밋 후 PR 2** — 본문에 평가 표와 롤백 방법(PR 2 revert, 문서 테이블은 계속 갱신 중)을 적는다.
