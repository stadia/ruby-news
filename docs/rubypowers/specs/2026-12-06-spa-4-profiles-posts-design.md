# SPA 4단계 — 프로필·블로그·글 상세

## 배경과 목표

1~3단계에서 홈과 기사 영역 전체를 SPA(`web/`, Leptos)로 옮기고 대체된 Phlex를 지웠다(#1242·#1245·#1246·#1248~#1251). 이번에는 같은 성격의 공개 읽기 화면을 옮긴다. 프로필 `/@:username`과 그 탭, 블로그 글 `/@:username/blog/:slug`, 짧은 글 `/posts/:id`다. 비로그인 방문자가 검색·링크·원격 인스턴스(마스토돈 등) 미리보기로 들어오는 화면이다.

이 단계가 끝나면 공개 영역(홈·기사·프로필·글) 안의 이동은 모두 클라이언트 라우팅이 된다. 지금은 기사 카드나 헤더에서 프로필·글로 가면 전체 새로고침이 일어난다.

1단계 스펙(`2026-12-01-rails-api-spa-split-design.md`)의 경계(같은 출처, OpenAPI, 쿠키 인증, meta 계약)와 AGENTS.md의 SPA 규칙을 그대로 따른다.

## 목표 / 비목표 / 반목표

**목표**
- 아래 경로를 SPA 셸이 응답하고 SPA가 그린다.
  - `/posts/:id`, `/@:username/blog/:slug` (글 상세 + 스레드 + 답글 작성)
  - `/@:username`, `/@:username/{posts,comments,blog,boosts}` (프로필 공개 탭)
  - `/@:username/{likes,followers,following}` (본인 전용 탭)
- 글 상세의 답글 작성(원글 아래 입력란, 답글 아래 인라인 입력란)을 SPA로 옮긴다(사용자 결정).
- 본인 전용 탭도 이번에 옮긴다(설계 판단: 한 프로필 화면이 두 시스템에 나뉘지 않게 한다).
- 각 묶음마다 대체된 Phlex 뷰·컴포넌트·Stimulus 컨트롤러와 Rails 액션을 지운다.

**비목표**
- 피드 `/feed`, 원격 계정 `/actors/:id`·`/actors/lookup`·`/followings/new`, 블로그 작성·편집(`/account/blog`, `/blog_posts/*`), 인증·계정 화면. 링크는 그대로 Rails로 간다(전체 새로고침).
- 화면 디자인 변경. Phlex 화면의 구성과 순서를 그대로 옮기고, 토큰과 접근성만 DESIGN.md를 따른다.
- 짧은 글 작성(피드의 새 글 쓰기). 이번 답글 API는 `parent_id`가 있는 답글만 받는다.
- ActivityPub 응답. actor·Note JSON은 fedipub 경로가 내고, 이번에는 HTML 화면만 바꾼다.

**반목표 (기술적으로 동작해도 실패로 본다)**
- 원격 인스턴스가 블로그 글 링크로 만드는 미리보기 카드(OG 요약·이미지·article 메타)가 지금보다 빈약해지는 것.
- 남의 본인 전용 탭(좋아요·팔로워·팔로잉) 내용이 API로 새어 나가는 것.
- 남의 초안 글이나 폐기된 글이 스레드 API로 보이는 것.
- 답글 API가 지금보다 느슨해지는 것(로그인 없이 작성, 레이트리밋 빠짐, 멘션 자동 삽입 누락, 발행되지 않은 원글에 답글 허용).

## 지금의 동작 (기준)

### 글 상세 — `PostsController#show`, `BlogsController#show`, `PostViewing`
- `/posts/:id`는 블로그가 아닌 글을 slug로 찾는다. `/@:username/blog/:slug`는 그 사용자의 블로그 글을 `BlogSlug.lookup_key`로 찾고, slug 표기(대소문자·NFD)가 다르면 표준 URL로 301 리다이렉트한다.
- `render_post_show`: 글과 root가 모두 보여도 되는 경우(`kept && published`, 또는 작성자 본인의 초안)가 아니면 404다. `build_thread(root)`가 root와 공개(`visible`) 자손을 너비 우선으로 모아 `[depth, created_at]` 순으로 정렬한다. 초안 자식은 작성자에게도 안 보인다.
- 좋아요·부스트 여부는 로그인 사용자 기준으로 스레드 전체에 대해 한 번에 구한다.
- 블로그 글이면 meta를 채운다: 설명은 `blog_summary`, `og:type=article`, 본문 첫 `<img>`를 절대 URL로 바꾼 OG 이미지, `published_time`·`modified_time`·`tag`.
- 화면(`Views::Posts::Show`)
  - 폭: 블로그면 `max-w-4xl`, 아니면 `max-w-2xl`. 제목: 블로그면 글 제목, 아니면 `posts.show.title`.
  - "피드로 돌아가기" 링크(`/feed`) → root → (root가 발행됐으면) 원글 답글 입력란 → 답글 목록(`created_at` 순, `PostCard`, 답글 배지 없음).
  - root가 블로그면 카드 대신 article 블록: h1 제목, 발행일(`l(…, format: :short)`), 정제된 본문(`BlogBody::SCRUBBER`), 좋아요·부스트, 작성자 본인이면 "편집"(`/blog_posts/:id/edit`)·"삭제"(확인 후 `DELETE /blog_posts/:id`).
  - 비로그인이면 입력란 대신 "로그인하고 답글 달기" 링크.
  - 답글 카드의 "답글" 버튼을 누르면 그 카드 아래 인라인 입력란이 열린다(`thread-reply` Stimulus). 한 번에 하나만 열린다.
- `PostCard`: 작성자 아바타·이름(로컬 회원 또는 원격 actor)·시각(퍼머링크), 답글 배지·부스트 표시, 본문(짧은 글은 정제 HTML, 블로그는 제목·요약·"더 읽기"), 태그, 미디어 첨부, 좋아요·부스트·답글 버튼, 연결된 기사 미리보기.
- 답글 작성 `POST /posts`(`return_to_post` 있음 → `create_detail_reply`)
  - 로그인 필수, 시간당 20건(scope `posts`, 기사 댓글 API와 합산).
  - `post_type=short`, `status=published`, root에 기사가 있으면 기사를 이어받는다.
  - `reply_body_with_mention`: 부모 작성자(로컬이면 그 회원의 actor, 원격이면 actor)의 멘션 링크가 본문에 없으면 넣는다.
  - 성공하면 root 상세로 303, 실패하면 상세를 422로 다시 그리며 입력과 오류를 실패한 위치(원글 또는 해당 답글 아래)의 입력란에 되살린다.
  - 입력은 lexxy 편집기, 1000자 카운터.

### 프로필 — `ProfilesController`
- `set_user`: `username`으로 찾고 없으면 404.
- `/@:username`은 글 탭과 같다. 공개 탭은 글·댓글·블로그·부스트. 좋아요·팔로워·팔로잉은 본인만 보고(`require_own_profile`), 남이면 프로필로 리다이렉트한다. 탭 링크도 본인에게만 보인다.
- 프로필 카드: 아바타, 이름, `@username`, 소개, 팔로워·팔로잉 수 링크(모두에게 보이고, 남이 누르면 프로필로 리다이렉트되며 "본인만 볼 수 있습니다" 알림), 본인이면 "팔로우할 계정 찾기"(`/actors/lookup`)와 설정(`/account/edit`) 링크, 카드 아래 fediverse 배지. actor가 있으면 `<meta name="fediverse:creator">`. (`fediverse_section`은 지금 아무것도 그리지 않는다.)
- 탭 목록: Turbo frame으로 목록만 바꾼다. offset 페이지네이션(`Components::Pagination`).
  - 글·댓글·블로그: `PostCard` 목록, 탭별 빈 문구.
  - 좋아요·부스트: 기사(`Components::Articles::Article`)와 글(`PostCard`)이 섞인 목록(`Profiles::PolymorphicActivity.resolve`). 지금은 폐기·초안 글을 거르지 않고, 부스트 탭은 보는 사람과 상관없이 모든 항목을 `boosted: true`로 그린다.
  - 팔로워·팔로잉: 페이지네이션 없이 전체 목록(`following_followers.to_a`, 정렬 없음). actor 행(아바타, 이름, 주소, `/actors/:id` 링크)과 동작 버튼 — 받은 요청 수락·거절, 보낸 요청 "요청됨" 배지, 팔로잉 "팔로잉" 배지와 "언팔로우".
- 제목: `@username — 이름`, 탭이면 `@username — 탭 이름`.

## 접근 방식 (사용자 결정)

**B. 화면 단위로 끝까지 잘라 스택 PR로 쌓는다.** 각 묶음이 API·SPA 화면·경로 전환·Phlex 삭제를 한 번에 담는다.

1. 글 상세(짧은 글·블로그) + 스레드 API + 답글 작성 API
2. 프로필 공개 탭(개요·글·댓글·블로그·부스트)
3. 프로필 본인 전용 탭(좋아요·팔로워·팔로잉) + 팔로우 동작 API

검토한 대안
- **A. 3단계처럼 층별(API 전부 → 화면 전부 → 삭제).** 화면 세 종류가 한 PR에 몰리고 운영 확인이 마지막에야 가능해서 택하지 않았다.
- **프로필을 먼저.** 프로필 탭이 글 상세로 링크하므로 글 상세가 Rails면 탭의 글을 누를 때마다 전체 새로고침이 된다. 순서가 거꾸로다.

각 묶음은 운영에서 바로 확인하고, 문제가 생기면 그 PR만 되돌린다. 1번이 이후 묶음이 쓰는 공통 조각(글 카드, 글 직렬화)의 모양을 확정한다.

## 설계

### 공통 — 글 직렬화와 글 카드
- 기존 `PostSerializer`를 넓혀 SPA 화면에도 쓴다(직렬화를 둘로 나누지 않는다). iOS 앱은 다시 만들 예정이라 피드 API 응답 모양이 바뀌어도 된다(사용자 확인). 필드는 `PostCard`가 그리는 것을 모두 담는다.
  - 식별: `id`, `slug`, 퍼머링크 경로(짧은 글 `/posts/:slug`, 블로그 `/@user/blog/:slug`)
  - 종류·상태: `post_type`, `status`(본인 초안 미리보기 표시용), `depth`, `parent_id`
  - 작성자: 이름, 아바타 URL, 로컬 회원이면 `username`(프로필 링크), 원격이면 actor 주소와 `/actors/:id` 경로
  - 본문: 짧은 글은 정제된 HTML, 블로그는 `title`과 요약(목록용)·정제 본문(상세 root용)
  - 태그, 미디어 첨부, 연결 기사 요약(slug, 제목), 답글 대상 작성자 이름, 부스트한 사람(목록에서)
  - 반응: `likes_count`, `boosts_count`, `liked`, `boosted`
  - 시각: `created_at`, `published_at`
- 본문 HTML은 지금 화면과 같은 정제 규칙으로 서버에서 만든다(블로그는 `BlogBody::SCRUBBER`, 짧은 글은 `PostCard`가 쓰는 규칙). SPA는 받은 HTML을 그대로 넣는다. 기사 댓글에서 이미 쓰는 방식이다.
- SPA `PostCard` 컴포넌트: Rails `Components::Posts::PostCard`의 구성과 순서를 따른다. 좋아요·부스트는 기존 `like_boost_buttons.rs`를 글(`/api/v1/posts/:id/like|boost`)에 쓴다. 이 API는 이미 있다.
- 작성자 링크: 로컬 회원은 SPA `/@username`, 원격은 Rails `/actors/:id`(전체 이동).

### 묶음 1 — 글 상세

**API**
- `GET /api/v1/posts/:slug` — 짧은 글 스레드. 블로그 글은 404(지금 `/posts/:id`와 같다).
- `GET /api/v1/users/:username/blog/:slug` — 블로그 스레드. slug 표기가 다르면 표준 slug를 응답에 담아 SPA가 주소를 바꾼다(셸은 301을 그대로 낸다).
- 두 경로 모두 `render_post_show`와 같은 규칙을 쓴다. 보기 권한(`viewable?`), `build_thread`, 좋아요·부스트 일괄 조회. 로직은 컨트롤러 concern에서 함수 모듈로 옮겨 HTML 셸·meta·API가 함께 쓴다.
- 응답: `{ "root": Post, "replies": [Post…], "can_reply": bool }`. Post에는 `PostCard`가 쓰는 답글 수(`children_count`)도 담는다. `replies`는 `[created_at, id]` 순이다. `can_reply`는 root가 발행됐는지다(로그인 여부는 SPA가 `/account`로 안다).
- `POST /api/v1/posts` — 답글 작성
  - 요청 `{ "post": { "body": "<p>…</p>", "parent_id": 123 } }`. `parent_id` 필수.
  - 로그인 필수, CSRF는 `Api::V1::BaseController` 규칙. 레이트리밋은 지금과 같은 시간당 20건, scope `posts`(기사 댓글·단문과 합산).
  - 검사는 지금 HTML 경로(`detail_reply_root`)와 같다. 부모와 root가 발행·미폐기여야 하고(아니면 404), 부모가 스레드에 보이는 글이어야 한다(`rendered_in_thread?`). HTML은 보이지 않는 부모면 root로 다시 붙이고 오류를 띄우지만, API는 다시 붙이지 않고 422로 거절한다(입력 위치를 되살릴 화면 상태가 API에는 없다). (설계 판단)
  - 깊이 제한: 일반 글 스레드는 깊이 제한을 두지 않는다. 기사가 연결된 스레드는 `Post`의 `type_article_post_as_comment` 콜백으로 `comment`로 저장되어 기사 댓글 목록에 노출되므로, `Article.kept`와 `CommentThread::MAX_DEPTH`를 함께 강제하고 초과 시 422 `invalid_parent`로 거절한다.
  - 기사 상속과 멘션 자동 삽입(`reply_body_with_mention`)은 지금 로직을 함수로 옮겨 HTML 경로와 같이 쓴다.
  - 응답 `201 { "post": Post }`. 실패는 기존 형식: `422 { error: "validation_failed", messages: [...] }`, `429 { error: "rate_limited", message }`, `401`, `400 parameter_missing`.
- `DELETE /api/v1/posts/:id` — 블로그 글 삭제(본인만). 지금 `BlogPostsController#destroy`처럼 soft delete(`discard`)라 복구 흐름이 그대로다. 남이면 403. HTML `destroy`는 `/account/blog`(Rails) 목록이 계속 쓰므로 남긴다.
- rswag 스펙·swagger·`web/contract/` fixture를 함께 만든다.

**셸·meta**
- `/posts/:id`, `/@:username/blog/:slug`를 SPA 블록으로 옮긴다. 없는 글·볼 수 없는 글은 셸 단계에서 404다(기사 상세 셸과 같다). 블로그 slug 표기 차이는 셸에서 301.
- meta는 지금과 같은 제목과, 블로그면 지금 `assign_blog_meta_tags`와 같은 OG(설명, `article`, 첫 이미지 절대 URL, article 시각·태그)를 낸다. 기존 meta 계약 필드(`og_type`·`og_image`·`og_article`)로 표현된다.
- 블로그 셸에는 `BlogPosting` JSON-LD를 넣는다(제목, 작성자, 발행·수정 시각, 요약, 본문 앞부분 텍스트, 대표 이미지, 표준 URL). 셸 본문에 글 HTML이 없어 크롤러가 본문을 늦게 보거나 못 보는 것을 보완한다. 기사 상세의 `NewsArticle` JSON-LD와 같은 틀(`SpaMeta`의 구조화 데이터 필드, `Views::Spa::Head`)을 쓴다. 클라이언트 이동용 meta API는 JSON-LD를 내지 않는다(크롤러는 셸을 받는다). (사용자 결정)
- 글·프로필 셸은 캐시하지 않는다(`cacheable_page!`를 걸지 않는다). 지금 SpaController는 홈과 검색 목록만 캐시한다. 글을 지우거나 slug가 바뀐 뒤 5분 동안 옛 OG가 나가는 것을 피한다. (설계 판단)

**SPA 화면**
- `Views::Posts::Show`의 구성과 순서를 그대로 옮긴다: 폭, "피드로 돌아가기"(`/feed`, 전체 이동), root(짧은 글이면 `PostCard`, 블로그면 article 블록), 원글 답글 입력란, 답글 목록.
- 답글 입력: 기사 댓글의 `comment_form.rs` 상태 처리(초안 보존, 제출 중 비활성, 401 → 로그인 이동, 429·422 문구, 응답 불확실 문구)를 재사용한다. textarea로 받고 문단 HTML로 바꿔 보낸다(기사 댓글과 같다). 1000자 카운터.
- 인라인 답글: 답글 카드의 "답글" 버튼이 그 카드 아래 입력란을 연다. 한 번에 하나만 열린다. 실패하면 그 위치에 입력과 오류를 남긴다.
- 성공하면 스레드를 다시 불러온다.
- 블로그 본인 컨트롤: "편집"은 Rails 편집 화면으로 전체 이동. "삭제"는 브라우저 확인창 대신 SPA 안의 확인 UI를 쓰고, 성공하면 본인 프로필 블로그 탭으로 이동하며 SPA 클라이언트 `Flash::push`로 삭제 알림을 전달한다(블로그 탭이 SPA로 전환된 뒤 API의 서버 flash 설정은 제거). 지금 HTML은 `/feed`로 보내지만 SPA는 블로그 탭으로 간다. (설계 판단)
- 비로그인이면 "로그인하고 답글 달기"(현재 경로를 return_to로).

**삭제**
- `PostsController#show`, `BlogsController`(전체), `PostViewing`의 화면 렌더링 부분, `Views::Posts::Show`, `thread-reply` Stimulus, 답글 전용 `create_detail_reply` 경로(`return_to_post`)와 그 폼 컴포넌트.
- 남길 것: `PostsController#create`(피드의 새 글), `Components::Posts::PostCard`·`PostForm`(피드·프로필이 쓴다. 묶음 2·3에서 참조를 다시 본다).

### 묶음 2 — 프로필 공개 탭

**API**
- `GET /api/v1/users/:username` — 프로필 카드: 이름, username, 소개, 아바타, 팔로워·팔로잉 수, fediverse 정보(actor 주소, 있으면), `own`(본인 여부).
- `GET /api/v1/users/:username/{posts,comments,blog,boosts}?page=N` — offset 페이지 목록. `{ items, page, pages, count }`. 글 탭은 Post, 부스트 탭은 `{ kind: "article", article } | { kind: "post", post }`로 기사와 글을 섞는다(기사는 기존 `ArticleSerializer`).
- 부스트·좋아요 목록은 볼 수 없는 글(폐기·초안)과 폐기된 기사를 거른다. 지금은 거르지 않아 새 공개 API로 새어 나갈 수 있다. 거른 만큼 한 페이지가 짧아질 수 있고, `count`·`pages`는 거르기 전 기준이다(지금 `resolve`도 빠진 행을 접는다). (설계 판단)
- `liked`·`boosted`는 보는 사람 기준이다. 지금 부스트 탭이 남에게도 모두 "부스트함"으로 보이는 것은 고친다. (설계 판단)
- 지금 컨트롤러와 같은 범위·정렬·페이지 크기를 쓴다.

**셸·meta**
- `/@:username`과 공개 탭 네 개를 SPA 블록으로 옮긴다. 없는 사용자는 404.
- 제목은 지금과 같다. actor가 있으면 `fediverse:creator` meta를 낸다. 지금 meta 계약에 없는 필드라 계약에 하나 추가한다(셸 `<head>`와 `MetaSync` 양쪽).

**SPA 화면**
- `Views::Profiles::Show`의 구성과 순서: 프로필 카드(본인 링크·fediverse 배지 포함) → 탭 → 목록 → 페이지 이동(3단계 `pagination.rs`).
- 팔로워·팔로잉 수 링크는 지금처럼 모두에게 보인다. 남이 누르면 셸이 프로필로 리다이렉트하며 같은 알림을 띄운다(묶음 3 전까지는 Rails가 지금처럼 처리한다).
- 탭 전환은 클라이언트 이동이다. 프로필 카드는 탭을 바꿔도 다시 불러오지 않는다.
- 본인이면 탭 줄에 본인 전용 탭 링크도 보인다. 묶음 3이 머지되기 전까지는 Rails 화면으로 전체 이동한다.

**삭제**
- `ProfilesController`의 공개 탭 액션, `ActivityList`·`BoostList` 등 공개 탭 전용 뷰. `Views::Profiles::Show`와 `Components::Profiles::ActivityTabs`는 본인 전용 탭(Rails)이 아직 쓰므로 묶음 3에서 지운다.

### 묶음 3 — 본인 전용 탭

**API**
- `GET /api/v1/users/:username/likes?page=N`, `GET /api/v1/users/:username/{followers,following}` — 본인만. 남이면 403(내용을 내지 않는다). 좋아요는 부스트 탭과 같은 섞인 목록이다. 팔로워·팔로잉은 지금처럼 페이지 없이 전체 목록을 내고, 정렬은 팔로우가 생긴 시각 역순으로 고정한다(지금은 정렬이 없다). 각 행은 actor와 팔로우 상태(받은 요청·보낸 요청·수락됨)다. (설계 판단)
- 팔로우 동작: 수락·거절·언팔로우. "거절"은 대기 중 팔로우의 `destroy`다. `/api/v1` 아래 새 컨트롤러로 내고(SPA API를 한 네임스페이스에 둔다), 식별자는 지금 HTML과 같은 `Following.find_param`을 쓴다. 동작은 `FollowingsController`의 `accept`·`destroy`와 같다. (설계 판단) fedipub 쪽 동작(Accept/Reject/Undo 전송)은 지금 코드 경로를 그대로 탄다.

**셸**
- 비로그인은 셸 단계에서 로그인으로 리다이렉트, 남의 탭은 지금처럼 그 사용자의 프로필로 리다이렉트한다.

**SPA 화면**
- `LikeList`·`FollowList`의 구성과 순서. 거절·언팔로우는 지금처럼 확인 없이 바로 실행한다(지금 `button_to`에 확인이 없다).

**삭제**
- `ProfilesController` 전체, 남은 프로필 뷰·컴포넌트, `FollowingsController`의 HTML 응답 중 이 화면 전용 부분. `/followings/new`·`/actors/*`가 쓰는 것은 남긴다.

### 라우트·문서
- 각 묶음은 `config/routes.rb` SPA 블록에 경로를 더하고, 대체된 라우트의 헬퍼(`user_profile_*`, `post_path`, `user_profile_blog_post_path`)를 지킨다. Phlex 화면(피드, 원격 계정 등)과 메일러·fedipub `profile_url_method: :user_profile_url`이 이 헬퍼를 쓰므로 이름이 사라지면 안 된다. 3단계처럼 SPA 블록에서 `as:`로 이름을 정의한다.
- AGENTS.md SPA 절의 경로 목록과 롤백 안내를 묶음마다 고친다.

## 테스트·검증
- API: rswag 요청 스펙
  - 블로그 셸 JSON-LD: `BlogPosting` 필드와 초안 미리보기에서는 내지 않는지.
  - 스레드: 보기 권한(공개, 본인 초안, 남의 초안 404, 폐기 404, 초안 자식 숨김), 정렬, 비로그인 liked/boosted, 블로그/짧은 글 경로 교차 404, 블로그 slug 표기 차이.
  - 답글: 성공, 멘션 자동 삽입, 기사 상속, 미발행·폐기 root 404, 비로그인 401, CSRF, 429(기사 댓글과 합산), 빈 본문 422.
  - 프로필: 탭별 범위와 페이지, 없는 사용자 404, 본인 전용 탭 남이면 403, 섞인 목록의 두 종류.
  - 피드 API 스펙과 swagger를 넓어진 `PostSerializer`에 맞춰 갱신한다.
- 계약: fixture를 만들고 `web/tests/contract.rs`에서 역직렬화를 검사한다.
- SPA: wasm 테스트(스레드 마크업, 답글 입력 열기·하나만 열림·실패 시 보존·성공 후 재조회, 블로그 article 블록과 본인 컨트롤, 삭제 확인 UI, 프로필 탭 전환 시 카드 유지, 본인 탭 링크 노출 조건).
- 셸: 각 경로가 셸을 응답하는지, 404·301·리다이렉트, 블로그 OG meta가 지금과 같은지 controller 테스트.
- 브라우저: 개발 서버에서 Rails 화면과 SPA를 나란히 비교한다. 답글 작성은 로컬에서 실제로 해 본다(LLM 작업을 부르지 않는다).
- 완료 전: rspec → rails test → `bin/rake quality`, web은 `wasm-pack test --headless --chrome`.

## 빌더에게 맡기는 것
- `PostSerializer`에 더할 필드의 정확한 이름.
- 스레드·프로필 API의 캐시 헤더(기사 API의 기존 정책을 따른다).
- 블로그 글 삭제 확인 UI의 모양(기존 RubyUI AlertDialog 마크업을 따른다).
- 함수 모듈로 옮길 때의 이름(`app/functions/` 규칙).
- 목록 API의 페이지 크기(지금 컨트롤러 값을 그대로).

## Decisions
- **프로필·블로그·글 상세를 옮긴다(B 묶음).** — 사용자 선택: 공개 읽기 화면을 다음 단계로.
- **답글 작성도 함께 옮긴다.** — 사용자 결정: "같이 옮기자". 답글 기능이 잠시라도 사라지지 않게 하고 상세 화면의 Rails 코드를 한 번에 지운다.
- **화면 단위 스택(B).** — 사용자 결정. 묶음마다 운영에서 확인하고 따로 되돌린다.
- **본인 전용 탭도 이번에 옮긴다.** (설계 판단) — 한 프로필 화면이 두 시스템에 나뉘지 않게 한다. 세션 쿠키로 본인 여부를 안다.
- **`PostSerializer`를 넓혀 SPA에도 쓴다.** — 사용자: "iOS 앱은 다시 만들거기 때문에 신경쓰지 않는다". 직렬화를 하나로 유지한다.
- **답글 입력은 textarea + 문단 HTML.** (설계 판단) — 기사 댓글 SPA와 같다. lexxy 편집기는 옮기지 않는다.
- **블로그 삭제 확인은 SPA 안의 UI로.** (설계 판단) — 브라우저 확인창을 쓰지 않는다.
- **블로그 셸에 `BlogPosting` JSON-LD를 넣는다.** — 사용자 결정: 셸에 구조화 데이터. 본문 HTML을 셸에 넣는 방식은 SPA 재렌더와 겹치는 새 틀이 필요해 택하지 않았다.
- **빌더 점검에서 나온 일곱 가지 판단(답글 검사, 목록 필터·보는 사람 기준 반응, 팔로우 목록 전체·최신순, 셸 캐시 안 함, soft delete와 이동, 문서-코드 정정, 묶음 2 삭제 범위)** — 사용자 승인.
- **피드·원격 계정·블로그 편집은 Rails에 남긴다.** (제안, 사용자가 이의를 제기하지 않음)
