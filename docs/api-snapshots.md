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

기준 JSON 24개는 PostgreSQL 18(`ghcr.io/stadia/ra-pg:18`)에서 실제 Rails 응답으로
검증·갱신했고, 서로 다른 두 seed로 갱신 없이 재검증했다.
`Gemfile.lock` 변경에 맞춰 `RUBYOPT="-r$PWD/sorbet/tapioca/skip_broken_rbs_rewrite.rb" bin/tapioca gem`으로
새 gem RBI(`rspec`, `rspec-snapshot`, `awesome_print`)를 함께 커밋한다.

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
  Authorization 헤더와 Set-Cookie는 저장하지 않으며, 헤더의 토큰·쿠키 값(쿠키 이름과 무관하게
  모든 비-빈 값)이 본문에 복제되면 거부한다. 해당 토큰 존재/형식/세션 인증은 별도 단언한다.
  예상치 못한 민감 필드, 서명 URL 또는 알려진 토큰의 반복 노출은 거부한다.
  일반 문자열의 임의 비밀을 탐지할 수 있는 완전한 DLP는 아니므로 합성 fixture만 사용하고,
  새 시나리오의 본문을 검토한다.
- 불일치 시 원문 diff를 출력하지 않고 스냅샷 파일명과 불일치 범주(`status`, `headers`,
  `body_kind`, `body`)만 알린다. 로컬에서 명시적으로 갱신 후 파일 diff를 검토한다.
  CI는 `git status --porcelain --untracked-files=all`로 추적/미추적 파일 드리프트를 검사한다.

## HTTP로 띄운 서버와 비교

`bin/api-parity`는 요청 파일을 base URL에 보내고 응답을 스냅샷과 비교한다. Rails를 부팅하지 않으므로
Rails와 Rust 구현에 똑같이 쓸 수 있다. 로컬 테스트 서버에만 쓰고 운영 서버에는 실행하지 않는다.

```sh
bin/api-parity http://127.0.0.1:3000                                   # 요청 파일이 있는 모든 시나리오
bin/api-parity http://127.0.0.1:3000 get_api_v1_articles_slug_detail  # 하나만
```

- 종료 코드: 모두 통과 0, 하나라도 불일치·접속 실패·파일 누락 1, 잘못된 인자 2.
- 비교와 민감정보 규칙은 RSpec과 같은 `ApiSnapshots.verify!`를 쓴다. 불일치 시 범주만 출력하고,
  `UPDATE_SNAPSHOTS`와 무관하게 스냅샷을 쓰지 않는다. 리다이렉트는 따라가지 않는다.
- 서버의 DB는 시나리오와 같은 상태여야 한다. 지금은 `spec/lib/api_parity_spec.rb`가 fixture를 넣은
  Rails를 HTTP로 띄워 검증한다. 별도 서버의 데이터·시각·외부 응답 재현은 #1444에서 다룬다.

### 요청 형식

`spec/fixtures/api_requests/<시나리오>.json`에 스냅샷과 같은 이름으로 둔다. 응답 스냅샷에 합치지 않아
기존 스냅샷을 다시 만들 필요가 없다.

```json
{
  "method": "GET",
  "path": "/api/v1/articles/ruby-3-4-features",
  "headers": {"accept": "application/json"}
}
```

- 세 항목 모두 필수이며 최상위는 JSON 객체여야 한다. 현재 범위에서는 읽기 전용 메서드(`GET`, `HEAD`)와
  `/api/v1/`로 시작하는 경로(인코딩된 쿼리 문자열 포함, 공백·CR/LF 불가), 문자열 헤더만 허용하며,
  네트워크 요청 전에 최종 URI의 scheme·host·port가 지정한 base URL 출처와 일치하는지 확인한다.
  잘못된 요청 파일·알 수 없는 키·잘못된 시나리오명은 원문 없이 고정 오류 범주만 출력하고 남은 시나리오를 계속 검사한다.
- 요청 파일이 있는 시나리오는 `expect_api_snapshot`이 spec의 실제 `method`·`path` 및 계약 헤더
  (`accept`, `content-type`, `accept-language`와 요청 파일에 선언된 헤더)의 누락·추가를 양방향으로 검사한다.
  전송 계층 기본 헤더(`host`, `user-agent` 등)는 비교 범위에서 제외한다.

기존 24개 시나리오를 검토한 결과는 다음과 같다. 필요한 항목은 해당 시나리오를 옮길 때 추가한다.

| 시나리오 | 수 | 요청 형식 |
|---|---|---|
| 비로그인 GET(기사 목록·상세·404·검색 4개, 홈 3개, 없는 경로), HEAD, 비로그인 로그아웃, 사이드바 500 | 14 | 현재 형식으로 충분 (기사 상세 200·404는 적용함) |
| 기사 등록 3개, 좋아요의 잘못된 JSON, 로그인 4개 | 8 | `body` 추가. 깨진 JSON도 보내야 하므로 객체가 아닌 원문 문자열로 둔다 |
| 로그인한 홈 | 1 | 인증 추가 |
| 좋아요 취소의 CSRF 거부 | 1 | 인증(세션 쿠키) 추가. 서버의 CSRF 검사도 켜야 한다 |

- 인증은 토큰이나 쿠키 원문 대신 fixture 사용자를 가리키는 값(예: `"as": "john"`)으로 적고, 도구가 실행할 때
  로그인한다. 기사 등록 3개와 좋아요의 잘못된 JSON에도 필요하다.
- 토큰 로그인은 spec 인자로만 주는 `redact`도 요청 파일에 적어야 한다.
- 검색 후보, 강제 500, 레이트리밋처럼 stub으로 만든 조건은 요청 형식으로 해결되지 않는다(#1444).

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
