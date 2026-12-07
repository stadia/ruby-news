# SPA 8단계 — 계정·인증 화면 설계

상태: 빌더 점검 반영(실패 사유 A 결정), 승인 대기

## 의도
Phlex 화면 전부 제거 목표의 한 단계(정적 #1274 → 블로그 관리 #1284·#1290 → **계정·인증**). 연합 화면은 Rails에 남긴다(사용자 결정 2026-12-07, fedipub 프론트 분리 시 재검토).
`web/`은 독립 프로젝트이며 Rails가 아닌 백엔드에도 붙어야 한다(사용자 결정). 백엔드와는 swagger API 계약, 셸 meta, 같은 출처 세션 쿠키로만 연결한다.

## 대상
| 경로 | 지금(Phlex) | 내용 |
|---|---|---|
| `/login` | `Views::Sessions::New` | 이메일·비밀번호·remember me, OAuth 버튼(Google·Apple·GitHub, 설정된 것만), `?return_to=` |
| `/signup` | `Views::Users::New` | username·email·name(선택)·password·확인·locale |
| `/account/oauth-signup` | `Views::Users::OauthSignup` | OAuth 첫 진입 사용자의 가입 마무리(세션의 oauth_signup 데이터) |
| `/passwords/new` | `Views::Passwords::New` | 재설정 메일 요청 |
| `/passwords/edit?reset_password_token=` | `Views::Passwords::Edit` | 새 비밀번호 |
| `/confirmation/new` | `Views::Confirmations::New` | 확인 메일 재전송 |
| `/account/edit` | `Views::Users::Edit` (+ `Components::Users::Form`) | 아바타 업로드·삭제, 이름, 이메일(재확인), locale, 비밀번호 변경·블로그 관리 링크 |
| `/account/password` | `Views::Users::Password` (+ `PwdForm`) | 현재 비밀번호 + 새 비밀번호 |
| `/:provider/result` | `Views::Oauth::Result` | Slack·Discord 봇 설치 결과(사용자 인증 아님) |

## 목표 / 비목표 / 반목표
- 목표: 위 화면을 SPA로 옮기고 해당 Phlex 뷰·컴포넌트(`Components::Users::*`, `Components::OauthButton::*` 중 쓰이지 않게 되는 것)·테스트·locale 키를 지운다. 사용자가 보는 동작(성공·실패 문구, 이동처, 로그인 유지, 돌아가기)은 지금과 같다.
- 비목표: 새 인증 수단, 계정 화면 기능 추가, 메일 템플릿 변경(`devise/mailer` Phlex는 Rails에 남는다), 연합 화면.
- 반목표:
  - 인증 보안 후퇴: 세션 고정, open redirect(`return_to`), 계정 존재 여부 노출이 지금보다 늘어나는 것, CSRF 보호가 약해지는 것.
  - 모바일(JWT) 계약이 바뀌는 것.
  - 브라우저 JS가 장기 자격 증명(리프레시 토큰)을 받는 것.

## 접근
1. **기존 `/api/v1/auth/login`을 SPA도 쓴다(사용자 승인).** 이미 Devise 세션을 저장하므로 쿠키 로그인이 된다. 요청에 `session_only: true`가 있으면 리프레시 토큰·JWT를 발급하지 않고 세션 쿠키와 사용자만 돌려준다. 없으면 지금 그대로(모바일 계약 불변).
2. 검토 후 버린 것: SPA 전용 로그인 API를 따로 만들기(중복), 기존 엔드포인트를 그대로 쓰기(브라우저에 리프레시 토큰 노출 + 웹 로그인마다 토큰 레코드 누적 + 로그아웃이 모바일 토큰까지 폐기).

## 결정된 것
### API (`/api/v1/auth/*`, swagger·rswag·`web/contract/` 갱신)
- `POST /api/v1/auth/login` — 기존. `session_only: true`면 토큰 없이 `{ user, redirect_to }`. 실패는 401 `{error:"unauthorized", reason}` — **`reason`은 모든 JSON 인증 실패에 더한다(사용자 결정 A, 기존 필드 유지·추가만이라 모바일 호환)**: `invalid`(자격 불일치·없는 계정 구분 없음), `unconfirmed`, `timeout`(세션 만료) 등 Devise 실패 사유. `app/lib/json_failure_app.rb`에서 붙인다.
- `DELETE /api/v1/auth/logout` — 리프레시 토큰 폐기는 Bearer 로그아웃일 때만. 쿠키 로그아웃은 세션만 끝낸다(지금 웹 `/logout`과 같은 범위).
- 새로: 가입(`POST /api/v1/auth/signup`), 재설정 메일 요청, 새 비밀번호 설정(토큰), 확인 메일 재전송, OAuth 가입 마무리(세션의 oauth_signup 조회·완료), 계정 조회·수정(아바타 multipart 포함)·비밀번호 변경. 정확한 경로·이름은 빌더 몫이되 `/api/v1/auth/`(비로그인 흐름)와 `/api/v1/account`(로그인 후, 기존 `resource :account` 확장) 아래에 둔다.
- 응답 문구는 지금 Devise flash와 같은 키(`devise.*`, `users.*`)를 서버가 번역해 돌려주거나, SPA가 같은 문구를 가진다 — 재설정·확인 메일 요청 문구는 아래 paranoid 결정을 따른다.

### 보안 강화(사용자 결정 2026-12-07 — 동작은 같게 두되 이 셋은 바꾼다)
1. **횟수 제한**: 로그인·가입·재설정 메일 요청·확인 메일 재전송 API에 Rails 8 `rate_limit`(기존 `Api::V1::ArticlesController` 방식). IP와 이메일(정규화) 기준, 넘으면 429 `{error:"rate_limited", message}`. 구체 수치는 빌더 제안(로그인은 정상 재시도를 막지 않을 만큼). 지금은 lockable도 제한도 없다.
2. **paranoid**: `config.paranoid = true`. 재설정·확인 메일 요청이 이메일 존재 여부와 관계없이 같은 응답·문구를 낸다(Devise `send_paranoid_instructions` 문구). 이 문구 변경은 의도된 것이다.
3. **GET 로그아웃 차단**: `config.sign_out_via = :delete`. SPA는 `DELETE /api/v1/auth/logout`을 쓴다. 남은 `/logout` GET 링크(메일·Rails 화면·madmin 등)를 찾아 없앤다.

### 서버를 거치는 흐름(그대로 Rails)
- OAuth 로그인: 버튼은 `/auth/:provider`로 **CSRF 토큰을 실은 POST**(omniauth-rails_csrf_protection). SPA는 셸 meta로 받은 provider 목록·action URL·CSRF 토큰으로 일반 `<form method=post>`를 그린다(전체 페이지 이동). 콜백·실패 처리는 지금 컨트롤러 그대로이고, 리다이렉트 대상이 SPA 화면(`/`, `/login`, `/account/oauth-signup`)이 되며 결과 문구는 기존 flash → 셸 `spa-flash` meta 경로로 보인다.
- 이메일 링크: 확인 링크(`/confirmation?confirmation_token=`)는 Rails가 처리 후 리다이렉트 + flash(지금 그대로). 재설정 링크(`/passwords/edit?reset_password_token=`)는 SPA 화면이 토큰을 받아 API로 제출.
- `return_to`: `/login?return_to=`는 지금 `remember_return_to`와 같은 검증(`/`로 시작, `//`·제어문자·역슬래시 거부)을 거쳐 로그인 성공 후 그곳으로. 로그인 필요 페이지가 보내는 `user_return_to`(세션)도 지금처럼 존중.
- 로그인한 사용자가 `/login`·`/signup`에 오면 `/`로(지금과 같음).

### 셸
- 비로그인 화면(`/login`, `/signup`, `/passwords/*`, `/confirmation/new`, `/account/oauth-signup`)은 SPA 셸, 공개 캐시 안 함(CSRF·flash가 실린다). 로그인 후 화면(`/account/edit`, `/account/password`)은 로그인 전용 셸.
- `/:provider/result`는 공개 셸(쿼리의 success·error로 그린다).
- `config.login_url`은 계속 `/login`(SPA 화면이 된다).

### PR 나누기(스택)
1. 로그인·로그아웃(엔드포인트 `session_only`, 로그아웃 범위, `/login` 화면, OAuth 버튼 meta, 로그인 횟수 제한, `sign_out_via = :delete`)
2. 가입·확인 메일 재전송·비밀번호 재설정(각 횟수 제한, `paranoid`)
3. 계정 편집·비밀번호 변경
4. OAuth 가입 마무리 + `/:provider/result`, Rails Phlex·컴포넌트 정리 마무리
각 PR이 자기 화면의 Phlex·테스트를 지운다(롤백은 PR revert).

## 빌더 점검 후 정한 것(내 결정, 사용자 확인 대상은 표시)
- **문구 위치**: API는 상태를 코드로 내리고(로그인 실패는 위 `reason`, 횟수 초과는 `error: "rate_limited"`, 성공 `notice: "<devise 키 이름>"`), 화면 문구는 `web/locales`가 Rails `devise.*`·`users.*`와 같은 값으로 가진다. 필드 검증 오류만 서버가 번역한 메시지 배열로 내린다(422, 프로젝트 기존 모양 중 하나로 통일).
- **로그인·로그아웃 뒤에는 전체 페이지 이동**: 성공하면 SPA가 목적지로 `location.assign`한다. 셸 meta의 CSRF 토큰(로그인·로그아웃 시 Devise가 무효화)과 사용자·locale 상태가 새 셸에서 다시 잡히고, 목적지가 Rails 화면이어도 맞게 열린다. locale 저장 뒤에도 같은 이유로 다시 연다.
- **CSRF**: 셸 head에 `csrf-token` meta를 둔다(비로그인·계정 셸). JSON이 아닌 쓰기(아바타 multipart)와 본문 없는 DELETE는 SPA가 `X-CSRF-Token` 헤더를 붙인다. OAuth 버튼 폼도 이 토큰을 쓴다.
- **return_to**: GET `/login`을 받는 셸이 지금 `remember_return_to`와 같은 검증으로 세션(`user_return_to`)에 저장한다. 로그인 API 성공 응답에 `redirect_to`(저장 위치를 꺼낸 값, 없으면 `/`)를 더하고 SPA가 그곳으로 전체 이동한다. `session_only`일 때만 더해도 모바일 계약은 그대로다.
- **JWT 발급 차단**: devise-jwt는 미들웨어가 `POST /api/v1/auth/login`에 JWT 헤더를 단다. `session_only`면 이 발급까지 막는다(방법은 빌더, 테스트로 헤더 부재 확인).
- **남는 Devise HTML 엔드포인트**: 화면을 옮기는 PR에서 그 화면의 HTML 폼 엔드포인트(POST `/login`·`/signup`·`/passwords`·`/confirmation`, PUT `/account`)도 지운다. 메일러·실패 앱·OmniAuth가 쓰는 라우트(확인 링크 GET `/confirmation`, 재설정 링크 경로 헬퍼, `/auth/:provider` 콜백)는 남긴다. SPA가 맡는 GET 경로는 `devise_for`의 `skip:`/순서 조정으로 SPA 블록이 받게 한다. UI 없는 `DELETE /account`(계정 삭제)는 이번 범위에서 손대지 않는다.
- **헤더 로그아웃**: 헤더의 로그아웃을 `DELETE /api/v1/auth/logout`(JSON Content-Type 또는 CSRF 헤더) 호출 + 전체 이동으로 바꾼다.
- **잘못된 확인 링크**: 지금은 422로 `Views::Confirmations::New`를 렌더한다. 뷰를 지우므로 `/confirmation/new`로 리다이렉트 + alert(같은 문구)로 바꾼다(의도된 작은 차이).
- **`/:provider/result`**: SPA·Rails 모두 provider를 `slack|discord`로 제한한다.
- **locale 선택지**: `en` 라벨을 SPA 문구에 추가한다.

## 빌더에게 맡기는 것
- 새 API의 경로·직렬화 세부, 422 오류 모양(기존 `{errors}` 또는 `validation_failed` 중 프로젝트 관례에 맞춰).
- 셸 meta 이름·모양(OAuth provider 목록·CSRF), 아바타 업로드 방식(multipart).
- wasm 테스트 구성.

## 검증
- rswag(성공·실패·`session_only` 유무·모바일 계약 불변·로그아웃 범위), 컨트롤러 테스트(OAuth 콜백 리다이렉트, return_to 검증), wasm(화면·흐름).
- 사용자 수동 확인: 실제 OAuth 로그인 3종, 메일 링크(확인·재설정).
