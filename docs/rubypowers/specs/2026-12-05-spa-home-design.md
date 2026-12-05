# SPA 2단계 — 홈(`/`) 전환

## 배경과 목표

1단계(`2026-12-01-rails-api-spa-split-design.md`)에서 기사 목록·태그·others·상세를 SPA(`web/`, Leptos)로 옮겼고, 대체된 Phlex 화면을 지웠다(#1241~#1244). 홈(`/`)은 아직 Rails(`HomeController#index` + `Views::Home::Index`)가 그린다. 그래서 첫 화면에서 기사로 들어갈 때마다 페이지 전체를 새로 불러온다.

2단계 첫 화면으로 홈을 SPA로 옮긴다. 목표는 두 가지다.

- 사용자가 처음 보는 화면이 SPA가 되고, 홈 → 목록 → 상세 이동이 새로고침 없이 이어진다.
- 1단계와 같은 방식으로 점진 전환한다. 전환 PR을 먼저 내고, 운영에서 안정된 것을 확인한 뒤 대체된 Phlex 홈을 지운다.

1단계 스펙의 경계(SPA ↔ 백엔드 계약: 같은 출처, OpenAPI, 쿠키 인증, meta 계약)와 AGENTS.md의 SPA 규칙을 그대로 따른다.

## 목표 / 비목표 / 반목표

**목표**
- `/`를 SPA 셸이 응답하고, SPA가 홈 화면을 그린다.
- 화면 구성과 순서는 지금 Phlex 홈과 같다(대표 기사 → 모바일 활동 사이드바 → 최신 뉴스 → 더 보기 링크 / 데스크톱 사이드바). 토큰·접근성만 DESIGN.md를 따른다.
- 대표·최신 기사를 고르는 규칙은 지금과 같다.
- `/` 경로의 SEO(meta, 구조화 데이터)가 지금보다 나빠지지 않는다.

**비목표**
- 홈 화면 디자인 변경. 새 레이아웃을 만들지 않는다.
- `/about`·`/terms`·`/privacy-policy`·`/rss`·`/llms.txt`·`/robots.txt` 전환. 이번에는 `/`만 옮긴다.
- 최근 댓글·블로그를 실시간으로 갱신하거나 무한 스크롤로 바꾸는 것.
- 이 PR에서 Phlex 홈 삭제(후속 PR).

**반목표 (기술적으로 동작해도 실패로 본다)**
- 대표·최신 기사 선정 규칙이 Rails 화면과 SPA에서 달라지는 것.
- 홈 규칙(48시간·24시간·9개 등)이 범용 기사 API 파라미터로 새어 나가는 것.
- 목록 화면들이 홈 때문에 추가 쿼리(최근 댓글 등)를 치르는 것.
- 대표 히어로 이미지의 LCP가 지금보다 나빠지는 것(반응형 srcset, eager 로딩, fetchpriority 유지).

## 지금 홈의 동작 (기준)

`HomeController#index`:

- **대표 기사(featured)**: `kept.confirmed.related.without_toast`, 최근 48시간. 먼저 `likers_count > 0 OR posts_count > 0 OR boosters_count > 0`인 기사를 좋아요·댓글·부스트·생성 시각 내림차순으로 3개 고른다. 모자라면 같은 48시간 범위에서 나머지를 `published_at`·`created_at` 내림차순으로 채운다. 마지막에 `[-likers, -boosters, -posts, -published_at, -created_at]`으로 정렬한다.
- **최신 기사(articles)**: 대표 기사를 뺀 같은 기본 범위. 최근 24시간 기사가 9개 미만이면 최신 9개(`created_at desc`), 9개 이상이면 24시간 전체. 마지막에 `published_at` 내림차순 정렬. 개수는 `without_toast` 없이 세고, 조회할 때만 `without_toast`를 붙인다(이 비대칭도 그대로 옮긴다). `without_toast`는 SELECT 컬럼(body, summary_body, embedding)만 줄이고 행은 거르지 않는다.
- liked/boosted id는 로그인 사용자 기준으로 대표+최신 기사 전체에 대해 한 번씩 조회한다.
- **최근 댓글**: `Post.comments.kept`, 기사가 삭제되지 않은 것, 최신 10개. 작성자 아바타·이름·호스트, 본문 앞 80자(태그 제거), 상대 시각, 기사 링크.
- **최근 블로그 글**: `Post.recent_published_blogs`. **태그**: `Tag.for_sidebar`.
- `cacheable_page!`(비로그인이면 `public, max-age=5m`).
- 발행 주체 `NewsMediaOrganization` JSON-LD를 단독으로 낸다(`@news_media_organization`). SPA 셸은 지금 이 값을 설정하지 않는다(기사 상세 `NewsArticle` 안에 중첩될 때만 쓴다).

`Views::Home::Index` 구성:

1. `h1.sr-only` (`home.index.heading`)
2. 대표 기사 섹션(`Components::Home::Feature`, 기사가 있을 때만): 제목 `home.feature.heading`. 히어로 카드 1개(lg 2/3 폭) + 작은 카드 최대 2개.
   - 히어로: 썸네일(`:hero`, 16:9, eager, `fetchpriority=high`, `srcset="card 600w, hero 1200w"`, `sizes="(min-width: 1024px) 66vw, 100vw"`), 표시 제목(큰 글씨)과 원제, 출처 배지, 핵심 항목 최대 3개(배열) 또는 3줄(문자열), 구분선, 작성자·좋아요·부스트·댓글 수.
   - 작은 카드: 썸네일(`:card`, lazy), 표시 제목(작은 글씨), 출처 배지, 구분선과 메타. 요약 없음.
   - 썸네일이 없는 기사는 이미지 없이 그린다.
3. 모바일 전용(`lg:hidden`): 최근 블로그 글 1개, 최근 댓글 1개.
4. 최신 뉴스 섹션: 제목 `home.index.latest_news`, `md:2열 lg:3열` 그리드의 `Components::Home::Article` 카드. 이 카드는 목록 카드(`Components::Articles::Article`)와 구성은 같고 여백·글자 크기가 다르다(본문 `p-6`, 제목 `text-xl font-bold`, 원제 `text-lg font-medium`, 요약 `text-base mb-6`, 메타 `text-sm text-content-secondary`).
5. 기사가 있으면 "지난 글 더 보기 →"(`home.index.more_articles`) 버튼 링크(`/articles`).
6. 데스크톱 전용 사이드바(`w-72`): 최근 블로그 글, 최근 댓글, 태그.
7. 구조화 데이터: `ItemList`(`home.index.item_list_name`, 대표+최신 기사).

## 접근 방식

검토한 안:

- **A. 홈 전용 API `GET /api/v1/home` (채택)**: `{ featured, articles, recent_comments }`를 한 번에 돌려준다. 태그·블로그는 기존 `GET /api/v1/sidebar`를 그대로 쓴다. SPA는 두 요청을 병렬로 보낸다.
  - 선정 규칙을 함수 모듈 하나에 모아 Rails 화면(삭제 전까지)과 API가 같이 쓴다.
  - 홈 규칙이 다른 API로 새지 않고, 목록 화면 비용이 늘지 않는다.
- **B. 기존 API 확장**: `articles?section=featured|home` 파라미터와 sidebar 응답의 `recent_comments`.
  - 엔드포인트는 안 늘지만 홈 전용 규칙이 범용 API에 섞이고, 목록 화면도 최근 댓글 쿼리를 치른다. 반목표와 충돌해 기각.
- **C. 대표·최신·댓글을 각각 엔드포인트로**: 요청 수만 늘고 이점이 없어 기각.

사용자가 A를 골랐다.

## 설계

### 백엔드

**선정 규칙 모듈** — `app/functions/home_feed.rb` (`module HomeFeed`, `class << self`)
- `HomeController`의 `article_scope`, `build_featured_articles`, `primary_featured_articles`, `fallback_featured_articles`, `build_recent_articles`, `recent_comments`를 옮긴다. 선정 규칙·정렬은 바꾸지 않는다. 쿼리는 하나만 바꾼다: `ArticleSerializer`가 `tags`를 직렬화하므로 기본 범위에 tags preload를 더해 N+1을 막는다.
- 진입점은 도메인 이름으로 둔다(예: `HomeFeed.featured`, `HomeFeed.latest(excluding:)`, `HomeFeed.recent_comments`). 결과 묶음이 필요하면 `Data.define`을 쓰고 멤버 타입은 `sorbet/rbi/shims/data_definitions.rbi`에 둔다.
- `HomeController#index`는 삭제 전까지 이 모듈을 호출하도록 바꾼다. 화면 동작은 그대로다.
- 모듈 단위 테스트(48시간 경계, 반응 없는 기사로 채우기, 9개 미만/이상 분기와 개수 비대칭, 대표 기사 제외, 삭제된 기사의 댓글 제외)를 새로 둔다.

**API** — `GET /api/v1/home` (`Api::V1::HomeController#show`)
- 공개 엔드포인트. 로그인 상태면 liked/boosted를 사용자 기준으로 채운다. rswag security는 기사 목록과 같이 `[{ cookie_auth: [] }, { bearer_auth: [] }, {}]`.
- 응답:
  ```json
  {
    "featured": [ /* Article + thumbnail */ ],
    "articles": [ /* Article */ ],
    "recent_comments": [ /* RecentComment */ ]
  }
  ```
  - `articles`의 항목은 기존 목록 API와 같은 기사 모양(`ArticleSerializer`, liked/boosted 포함)이다.
  - `featured` 항목은 같은 기사 모양에 `thumbnail_url`(`:hero`)과 `thumbnail_card_url`(`:card`)을 더한다. 썸네일이 없으면 둘 다 `null`. URL 생성은 `ArticleDetailSerializer`와 같은 `Thumbnails.variant_url`을 쓴다.
  - `recent_comments` 항목: `id`, `excerpt`(태그 제거·공백 정리한 본문 앞 80자, 서버에서 자름), `created_at`, `author_name`, `author_host`, `author_avatar_url`, `article_url`(기사 상세 상대 경로, 기사가 없으면 `null`). 링크는 백엔드 고유 경로라 계약 필드로 준다(sidebar API의 `url`과 같은 원칙).
  - liked/boosted id는 대표+최신 기사 전체에 대해 한 번씩만 조회한다(지금과 같은 쿼리 수).
- rswag spec이 계약의 원천이다. `swagger/v1/swagger.yaml`을 재생성해 커밋하고, `web/contract/home.json` fixture를 `spa_contract_fixtures_spec`에 추가한다.
- HTTP 캐시 헤더를 붙이지 않는다(기존 기사 API와 같다). `cacheable_page!`를 API에 쓰면 비로그인 때 받은 `liked=false` 응답이 로그인 뒤에도 브라우저 캐시에서 나올 수 있어서다. (설계자 판단)

**라우트**
- `root "home#index"`를 SPA 블록 안의 `root "spa#show", defaults: { spa_page: "home" }`(이름 `root` 유지)로 바꾼다. `root_path`·`root_url` 호출부가 그대로 동작해야 한다.
- `/`의 비-HTML 요청(`Accept: application/json` 등)은 지금처럼 406이다(`SpaController`의 `WebOnlyFormats`).
- `HomeController#index` 액션과 `Views::Home::Index`는 이 PR에서 남겨 두되 라우트에서 빠진다. `root`를 `home#index`로 되돌리면 직접 진입만 Phlex로 돌아가는 부분 롤백이며(이미 열린 SPA 내부 링크는 홈 `Route` 유지), 전체 롤백은 PR revert로 한다. 후속 PR에서 지운다.

**meta (`SpaMeta`)**
- `spa_page_action`이 `"home"`을 돌려주고, `spa_meta_for`에 `when "home"` 분기를 추가한다. 제목은 `home.index.title`, 설명은 `layout.default_description`, `og_type: "website"`.
- 발행 주체 스키마: `SpaMeta::Page`에 `news_media_organization` 필드를 더하고, 홈에서만 `HomeController.publisher_schema(locale)`로 채운다. 셸은 기존 `Layout::StructuredData`가 그리도록 ivar로 옮기고, meta API의 `json_ld`에도 넣는다. 다른 경로는 `nil`. (설계자 판단: 지금 `/`에 있는 스키마를 잃지 않기 위해)
- `ItemList` 구조화 데이터와 히어로 preload: 아래 "셸의 홈 조회" 참고.
- `GET /api/v1/meta?path=/`도 같은 값을 돌려준다.

### SPA (`web/`)

- **라우트**: `<Route path=path!("/") view=Home />`. `is_spa_path`에 `/`를 추가한다. 이 함수는 끝 `/`를 자른 뒤 split하므로 `/`는 `[""]` 갈래로 쓴다. 헤더의 `/` 링크 두 개(`site_header.rs`의 로고와 홈 메뉴)에 하드코딩된 `rel="external"`을 지우고 `<A>`로 바꿔야 클라이언트 라우팅이 된다.
- **페이지** `web/src/pages/home.rs`: `/api/v1/home`과 `/api/v1/sidebar`를 병렬로 요청한다. 위 "지금 홈의 동작"의 구성·순서를 그대로 옮긴다.
  - 로딩 중·오류 처리는 기존 목록 페이지(`article_list.rs`)의 방식을 따른다. sidebar 요청이 실패하면 본문은 그리고 사이드바만 비운다.
  - 대표 기사가 없으면 섹션을 그리지 않는다. 최신 기사가 없으면 더 보기 링크를 그리지 않는다.
- **컴포넌트**
  - `FeaturedArticles`(히어로·작은 카드): 썸네일 속성(eager/lazy, fetchpriority, srcset·sizes, alt=표시 제목, 16:9 `object-cover`)을 Phlex와 같게 둔다. 썸네일은 상세 링크로 감싼다.
  - 최신 뉴스 카드: 기존 `ArticleCard`에 홈 크기 변형(prop)을 더해 재사용한다. 새 카드 컴포넌트를 복제하지 않는다.
  - `RecentCommentsSidebar`: 아바타(없으면 이름 첫 글자 폴백), 이름·호스트, 본문 2줄 clamp, 시계 아이콘과 상대 시각(`I18n::time_ago`), 기사 링크(`recent_comments_sidebar.view_article`). 기사 링크는 SPA 경로라 클라이언트 라우팅된다.
  - 블로그·태그 사이드바는 기존 `RecentBlogPostsSidebar`·`TagsSidebar`를 쓴다. 모바일 블록은 첫 1개만 넘긴다.
- **문구**: `home.feature.heading`, `home.index.heading`·`latest_news`·`more_articles`, `recent_comments_sidebar.heading`·`view_article`을 `web/locales/{ko,ja}.json`에 추가한다(값은 Rails locale과 같게).
- **타입**: `types.rs`에 `HomeFeed`, `FeaturedArticle`(기사 + 썸네일 두 개), `RecentComment`를 추가한다. contract fixture 역직렬화 테스트를 추가한다.
- 접근성: 링크·버튼 터치 영역 44px(DESIGN.md §8), 대비(§9, `bg-surface-muted` 위 `text-content-muted` 금지), 카드 전체 링크(`after:absolute after:inset-0`) 위의 반응 버튼은 `relative z-10`으로 클릭 가능하게 둔다.

### 테스트

- **Rails**
  - `HomeFeed` 단위 테스트(위 규칙 목록).
  - `GET /api/v1/home` rswag request spec: 응답 스키마, 비로그인 liked=false, 로그인 liked/boosted, 썸네일 유무, 대표 기사가 최신 목록에서 빠짐, 삭제된 기사의 댓글 제외, 발췌 80자.
  - `spa_controller_test`: `/`가 셸을 응답하고 `<title>`이 홈 제목, `/` JSON 요청 406.
  - `meta_spec`: `path=/`.
  - `test/controllers/home_controller_test.rb`의 홈 렌더링 테스트(`get root_path`로 Phlex 홈을 검증하는 13개)는 라우트가 셸로 바뀌어 그대로 둘 수 없다. 규칙·쿼리 수를 지키던 것은 `HomeFeed` 테스트와 `/api/v1/home` request spec으로 옮기고, Phlex 마크업만 보던 것은 지운다. `about`·`rss` 등 다른 액션 테스트는 남긴다. (설계자 판단)
  - `web_only_formats_test`의 `/` 라벨을 `spa#show (home)`으로 고친다.
- **SPA**: `cargo test`(타입·fixture), `wasm-pack test --headless --chrome`(대표 섹션 유무, 히어로 이미지 속성, 최근 댓글 카드, 더 보기 링크 유무).
- 브라우저로 `/`를 열어 Phlex 홈과 나란히 비교한다(데스크톱·모바일 폭).

### 정리 (후속 PR)

운영에서 안정된 것을 확인한 뒤 지운다: `HomeController#index`와 홈 전용 private 메서드, `Views::Home::Index`, `Components::Home::{Feature,Article}`, `Components::RecentCommentsSidebar`(다른 사용처가 없으면), 관련 locale 키(`home.feature`, `home.index.*` 중 meta가 쓰지 않는 것), 관련 테스트. `home#about` 등 다른 액션은 남는다.

### 셸의 홈 조회 (사용자 결정: "1")

지금 홈은 SSR이라 히어로 `<img>`가 첫 HTML에 들어 있다. CSR 셸에서는 wasm 부팅과 `/api/v1/home` 응답 뒤에야 이미지 URL이 생겨 모바일 LCP가 나빠진다. 그래서 `/` 셸은 응답할 때 홈 기사를 조회한다.

- `SpaMeta`의 홈 분기가 `HomeFeed`로 대표·최신 기사를 조회한다(셸과 meta API가 같은 값을 쓴다).
- **히어로 preload**: 대표 기사 첫 번째에 썸네일이 있으면 셸 `<head>`에 `<link rel="preload" as="image" imagesrcset="<card> 600w, <hero> 1200w" imagesizes="(min-width: 1024px) 66vw, 100vw" fetchpriority="high">`를 넣는다. SPA의 히어로 `<img>`는 같은 srcset·sizes를 써서 preload를 재사용한다. 썸네일이 없으면 넣지 않는다. `SpaMeta::Page`에 preload 필드를 더한다(다른 경로는 `nil`). meta 계약에도 넣어 다른 백엔드가 같은 셸을 만들 수 있게 한다.
- **`ItemList`**: 대표+최신 기사로 지금과 같은 `ItemList` JSON-LD(`home.index.item_list_name`)를 셸 head에 넣는다. 기존 `Components::StructuredData::ItemList`를 재사용하거나 같은 출력을 내는 값을 `Page`에 담는다(빌더 판단). meta API의 `json_ld`에도 넣는다. 1단계 목록 화면은 그대로 `ItemList`를 내지 않는다.
- **셸 캐시**: `/` 셸은 지금 홈처럼 `cacheable_page!`(비로그인 `public, max-age=5m`)를 붙인다. head 내용은 사용자와 무관하다. 다른 SPA 경로의 셸 캐시는 이번 범위가 아니다.
- 대가: 캐시되지 않은 요청에서는 셸과 `/api/v1/home`이 같은 조회를 한 번씩 한다. 받아들인다.
- 테스트: `spa_controller_test`에서 `/` 셸에 preload 링크(썸네일 있을 때만)·`ItemList`·`NewsMediaOrganization`이 있고, 비로그인 응답이 `public` 캐시 헤더를 갖는지 확인한다. `meta_spec`에서 `path=/` 응답에 같은 값이 있는지 확인한다.

## 빌더에게 맡기는 것

- `HomeFeed`의 메서드 이름과 반환 묶음 모양.
- 홈 API 응답의 HTTP 캐시 구체 구현(기존 기사 API 방식을 따른다는 전제 안에서).
- `ArticleCard` 크기 변형 prop의 이름과 모양.
- SPA 페이지·컴포넌트 파일 분할.
