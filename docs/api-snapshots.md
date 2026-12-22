# API 응답 스냅샷 (#1410)

Rust 포팅 시 HTTP 상태, 계약 헤더와 **응답 값**을 비교하는 기준이다.
기존 Swagger/rswag(스키마), `web/contract/`(SPA 키/타입) 및 기존 Request Spec의
DB·Job·권한·성능 단언을 보존한다. 운영 API나 프로덕션 DB를 호출하지 않는다.

## 검증 / 갱신

PostgreSQL 테스트 DB(`ghcr.io/stadia/ra-pg:18`)와 현재 프로젝트의 테스트 환경을 사용한다.
기본 검증에서 누락/불일치는 실패하며 파일을 생성·덮어쓰지 않는다.
`CI` 또는 `GITHUB_ACTIONS`가 설정된 환경에서는 갱신을 허용하지 않는다.
`UPDATE_SNAPSHOTS=false`, `1` 등은 검증 모드다.

```sh
bundle exec rspec spec/lib/api_snapshots_spec.rb
bundle exec rspec spec/requests/api/v1/{articles,home,error_envelope}_spec.rb spec/requests/api/v1/auth/sessions_spec.rb
bundle exec rspec spec/requests/api/v1/{articles,home,error_envelope}_spec.rb spec/requests/api/v1/auth/sessions_spec.rb --seed 1410

# 로컬에서 의도한 변경만 갱신하고 diff를 검토한다.
UPDATE_SNAPSHOTS=true bundle exec rspec spec/requests/api/v1/articles_spec.rb
git status --short --untracked-files=all -- spec/fixtures/api_snapshots
git diff -- spec/fixtures/api_snapshots
# 새 파일도 내용 검토 후 Git에 추가

bundle exec rspec
bin/rails test
bin/rake quality
bundle exec tapioca gem --verify
```

`rspec-snapshot` 2.0.3을 고정했다. 2.1/2.2는 기존 amazing_print 3.0과
의존성 요구가 충돌한다. 기본 Ruby 출력과 파일 I/O를 사용하지 않고
해당 버전의 MatchSnapshot serializer/file 프로토콜에 JSON 및 엄격한 파일 어댑터를 전달한다.
기존 젬의 글로벌 matcher hook이나 ENV 변경은 하지 않는다.

최초 패치의 기준 JSON은 기존 SPA 계약 fixture와 고정한 Request Spec 데이터에서
구성한 검토용 초기값이다. 실제 Rails/PostgreSQL 응답으로 아직 검증되지 않았으므로,
정식 기준선으로 채택하기 전에 위 갱신 명령을 네 Request Spec에 실행한 뒤
diff를 검토하고, 다른 seed로 갱신 없이 두 번 실행해야 한다.
Gemfile.lock의 추가 의존성 또한 Bundler로 해석 결과를 확인한 후
`RUBYOPT="-r$PWD/sorbet/tapioca/skip_broken_rbs_rewrite.rb" bin/tapioca gem`을 실행해
새 gem RBI를 함께 커밋해야 한다.

패치 작성 환경에서는 Ruby 4.0.5로 변경 Ruby 파일의 문법을 검사하고,
RSpec 3.13/rspec-snapshot 2.0.3을 사용한 공통 헬퍼의 독립 테스트
(seed 1410 및 20261222: 각각 11 examples, 0 failures)를 실행했다.
독립 실행은 프로젝트 SimpleCov/Rails 부팅 없이 수행했다.
전체 프로젝트 번들·PostgreSQL ra-pg 테스트 DB는 준비하지 못했으므로 RSpec Request Spec,
Minitest, quality 및 Tapioca 검증은 미실행 상태이다.

## 형식 및 시나리오 추가

`spec/fixtures/api_snapshots/<method>_api_v1_<endpoint>_<scenario>.json`의 예:

```json
{
  "body": {"error": "not_found"},
  "body_kind": "json",
  "headers": {"content-type": "application/json; charset=utf-8"},
  "status": 404
}
```

- JSON 객체의 키만 재귀적으로 정렬한다. 배열 순서·값·건수·null·누락·JSON 자료형을 구분한다.
- 빈 HTTP 본문은 `body_kind: empty`, JSON null은 `body_kind: json`과 null,
  Markdown 등 비JSON 응답은 `body_kind: text`와 원문이다.
- 헤더는 소문자 이름의 Content-Type, Cache-Control, Retry-After만 저장한다. 누락과 값을 비교한다.
- 기존 테스트의 fixture·외부 서비스 stub을 사용하고, 기존 단언 이후
  `expect_api_snapshot(response, 'get_api_v1_example_success')`를 호출한다.
- fixture ERB의 상대 시각과 자동 timestamps는 캐싱될 수 있으므로 스냅샷 예제의
  트랜잭션에서 실제 값으로 고정한다. 필요한 범위에서만 시간을 고정하며 Asia/Seoul과
  한국어 기본 locale을 유지한다. 동적 ID가 필요한 홈 댓글은 테스트 전용 고정 ID를 사용한다.
- 검색 2페이지는 실제 20개 후보의 순서·건수와 1페이지 연속성을 단언한다. keyset
  cursor 값의 계약은 아직 스냅샷화하지 않고 실제 다음 페이지 요청으로 검증한다.
- 비밀 필드 원문은 저장하지 않는다. 승인한 경로만 `redact: [ [ 'refresh_token' ] ]`로
  비어 있지 않은 문자열을 [REDACTED]로 치환한다. null·누락·타입 변화는 숨기지 않는다.
  Authorization 헤더와 Set-Cookie는 저장하지 않는다. 해당 토큰 존재/형식/세션 인증은
  별도 단언한다. 예상치 못한 민감 필드, 서명 URL 또는 알려진 토큰의 반복 노출은 거부한다.
  일반 문자열의 임의 비밀을 탐지할 수 있는 완전한 DLP는 아니므로 합성 fixture만 사용하고,
  새 시나리오의 본문을 검토한다.
- 불일치 시 원문 diff를 출력하지 않는다. 로컬에서 명시적으로 갱신 후 파일 diff를
  검토한다. CI는 `git status --porcelain --untracked-files=all`로 추적/미추적 파일 드리프트를 검사한다.

## 도입 범위 및 후속 작업

초기 적용: 기사 목록·상세·미존재·등록 201/200/422·검색 순위 및 2페이지/범위 밖,
홈 비로그인·로그인·댓글·빈 목록, 로그인 토큰/세션·실패·레이트리밋·로그아웃,
Rack/Rails 오류(잘못된 JSON·CSRF·404·500·HEAD).

다음 목록은 현재 Swagger에 있는 모든 API v1 operation과 문서화된 상태/인증을 기록한
인벤토리다. 일부 대표 시나리오만 적용했으며, 나머지는 모두 후속 작업 대상이다.
Swagger에 없는 Rack 오류 경로와 HEAD도 위 초기 대상에 포함한다.

| Method / endpoint | Swagger 상태 | 인증 옵션 | 적용 범위 |
|---|---|---|---|
| `GET /api/v1/account` | 200, 401 | cookie_auth / bearer_auth | 미적용 |
| `PATCH /api/v1/account` | 200, 422, 401, 429 | cookie_auth / bearer_auth | 미적용 |
| `PUT /api/v1/account/password` | 200, 422, 401, 429 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/articles` | 200 | cookie_auth / bearer_auth / anonymous | 200 첫 목록 (cursor 연속성은 별도 단언) |
| `POST /api/v1/articles` | 201, 200, 422, 400, 401, 429 | cookie_auth / bearer_auth | 201/200/422 대표 |
| `GET /api/v1/articles/others` | 200 | cookie_auth / bearer_auth / anonymous | 미적용 |
| `GET /api/v1/articles/search` | 200, 400 | cookie_auth / bearer_auth / anonymous | 200 순위/2페이지/범위 밖 |
| `GET /api/v1/articles/tag/{keyword}` | 200 | cookie_auth / bearer_auth / anonymous | 미적용 |
| `POST /api/v1/articles/{article_id}/boost` | 201, 401 | cookie_auth / bearer_auth | 미적용 |
| `DELETE /api/v1/articles/{article_id}/boost` | 200, 401 | cookie_auth / bearer_auth | 미적용 |
| `POST /api/v1/articles/{article_id}/like` | 201, 401 | cookie_auth / bearer_auth | 미적용 |
| `DELETE /api/v1/articles/{article_id}/like` | 200, 401 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/articles/{slug}` | 200, 404 | cookie_auth / bearer_auth / anonymous | 200/404 대표 |
| `GET /api/v1/articles/{slug}/markdown` | 200, 404 | cookie_auth / bearer_auth / anonymous | 미적용 |
| `POST /api/v1/articles/{slug}/posts` | 201, 422, 400, 429, 401, 404 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/articles/{slug}/posts` | 200, 404 | cookie_auth / bearer_auth / anonymous | 미적용 |
| `DELETE /api/v1/articles/{slug}/posts/{id}` | 200, 404, 403, 401 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/articles/{slug}/similar` | 200, 404 | cookie_auth / bearer_auth / anonymous | 미적용 |
| `POST /api/v1/auth/confirmation` | 200, 429 | anonymous | 미적용 |
| `POST /api/v1/auth/login` | 200, 401, 429 | anonymous | 200(토큰/세션)/401/429 |
| `DELETE /api/v1/auth/logout` | 204 | bearer_auth / anonymous | 204(비로그인) |
| `GET /api/v1/auth/oauth_signup` | 200, 404 | anonymous | 미적용 |
| `POST /api/v1/auth/oauth_signup` | 201, 422, 404 | anonymous | 미적용 |
| `POST /api/v1/auth/password` | 200, 429 | anonymous | 미적용 |
| `PUT /api/v1/auth/password` | 200, 422, 429 | anonymous | 미적용 |
| `POST /api/v1/auth/refresh` | 200, 401 | anonymous | 미적용 |
| `POST /api/v1/auth/signup` | 201, 422, 429 | anonymous | 미적용 |
| `POST /api/v1/blog_drafts` | 201, 503, 401 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/blog_drafts/{key}` | 200, 404, 401 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/blog_posts` | 200, 401 | cookie_auth / bearer_auth | 미적용 |
| `POST /api/v1/blog_posts` | 201, 422, 400, 401 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/blog_posts/{slug}` | 200, 403, 404, 401 | cookie_auth / bearer_auth | 미적용 |
| `PATCH /api/v1/blog_posts/{slug}` | 200, 422, 403, 404, 400 | cookie_auth / bearer_auth | 미적용 |
| `DELETE /api/v1/blog_posts/{slug}` | 200, 403, 404, 401 | cookie_auth / bearer_auth | 미적용 |
| `DELETE /api/v1/blog_posts/{slug}/permanent` | 200, 403, 404 | cookie_auth / bearer_auth | 미적용 |
| `PATCH /api/v1/blog_posts/{slug}/publish` | 200, 422, 403, 404, 400 | cookie_auth / bearer_auth | 미적용 |
| `PATCH /api/v1/blog_posts/{slug}/undiscard` | 200, 403, 404 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/feed` | 200, 401 | cookie_auth / bearer_auth | 미적용 |
| `DELETE /api/v1/followings/{id}` | 204, 401, 403, 404 | cookie_auth / bearer_auth | 미적용 |
| `PUT /api/v1/followings/{id}/accept` | 200, 401, 403, 404, 422 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/home` | 200 | cookie_auth / bearer_auth / anonymous | 200 대표 4개 |
| `GET /api/v1/meta` | 200, 400, 404 | cookie_auth / bearer_auth / anonymous | 미적용 |
| `POST /api/v1/posts` | 201, 401, 400, 422, 404, 429 | cookie_auth / bearer_auth | 미적용 |
| `POST /api/v1/posts/{post_id}/boost` | 201, 401 | cookie_auth / bearer_auth | 미적용 |
| `DELETE /api/v1/posts/{post_id}/boost` | 200, 401 | cookie_auth / bearer_auth | 미적용 |
| `POST /api/v1/posts/{post_id}/like` | 201, 401 | cookie_auth / bearer_auth | 미적용 |
| `DELETE /api/v1/posts/{post_id}/like` | 200, 401 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/posts/{slug}` | 200, 404 | cookie_auth / bearer_auth / anonymous | 미적용 |
| `DELETE /api/v1/posts/{slug}` | 200, 403, 404, 401 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/sidebar` | 200 | anonymous | 미적용 |
| `GET /api/v1/users/{username}` | 200, 404 | cookie_auth / bearer_auth / anonymous | 미적용 |
| `GET /api/v1/users/{username}/blog/{slug}` | 200, 404 | cookie_auth / bearer_auth / anonymous | 미적용 |
| `GET /api/v1/users/{username}/followers` | 200, 401, 403, 404 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/users/{username}/following` | 200, 401, 403, 404 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/users/{username}/likes` | 200, 401, 403, 404 | cookie_auth / bearer_auth | 미적용 |
| `GET /api/v1/users/{username}/{tab}` | 200, 404 | cookie_auth / bearer_auth / anonymous | 미적용 |
