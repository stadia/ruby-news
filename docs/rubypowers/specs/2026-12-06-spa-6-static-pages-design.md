# SPA 6단계 — 정적 페이지(소개·개인정보처리방침·이용약관) 설계

상태: 승인됨(2026-12-06, "승인. 진행해")

## 의도
Phlex 화면을 전부 없앤다는 목표의 한 단계. 남은 묶음 순서(사용자 결정): 정적 페이지 → 블로그 관리 → 연합 → 계정·인증.
이번 범위는 `/about`, `/privacy-policy`, `/terms` 세 화면을 `web/`(Leptos)로 옮기고 Phlex 뷰를 지우는 것.

## 목표 / 비목표
- 목표: 세 경로가 SPA 셸을 받고 SPA가 지금과 같은 구조·문구로 본문을 그린다. 경로 이름(`about_path`, `privacy_policy_path`, `terms_path`)은 유지한다.
- 비목표: 일본어 번역(사용자 결정: 하지 않음), 문구 수정, 레이아웃 변경.
- 반목표: 본문 문구가 한 글자라도 바뀌는 것. `inner_html`로 HTML 문자열을 끼우는 것.

## 접근 (검토한 세 가지)
1. Rust 코드에 한국어 직접 — 규칙(`web/locales`) 예외.
2. **`ko.json`·`ja.json` 양쪽에 같은 한국어(선택됨)** — 규칙을 지킨다. 대가: 키 수가 많고 `ja.json`에 한국어가 들어간다.
3. 일본어 번역까지 — 범위·검수 부담으로 제외.

## 결정된 것
- 라우트: SPA 블록에 `get "about"`, `get "privacy-policy"`, `get "terms"` → `spa#show`, `spa_page` 각각 `about`/`privacy_policy`/`terms`, `as:`는 기존 이름. `HomeController#about/privacy_policy/terms`와 기존 라우트 3줄 삭제(llms·robots·rss 유지).
- 셸 메타(`SpaMeta`): 제목·description은 기존 뷰 문구 그대로.
  - about: "소개 | Ruby-News" / "Ruby-News는 Ruby·Rails 생태계 소식을 AI 보조 번역으로 매일 한국어로 제공하는 기술 뉴스 집약 서비스입니다."
  - privacy_policy: "개인정보처리방침 | Ruby-News" / "Ruby-News 개인정보처리방침 — 수집하는 개인정보의 항목, 이용 목적, 보유 기간 등을 안내합니다."
  - terms: "서비스 약관 | Ruby-News" / "Ruby-News 서비스 이용약관 — 서비스 이용 조건 및 회원의 권리와 의무를 안내합니다."
  - 비로그인은 `cacheable_page!`(기본 5분) 대상.
- SPA: 페이지 3개 + `DocSection` 대응 공용 컴포넌트(h2 `font-semibold text-accent-text mb-3`, `section.space-y-4`). 머리글(h1, 부제/최종 수정일)과 컨테이너 클래스는 Phlex 그대로.
- 문구 키: 단락·목록 항목마다 하나(`docs.<page>.<section>.<item>` 형태). 섹션 구성은 Rust가 정한다. 문단 중간 `strong`은 앞/굵게/뒤로 키를 나눈다. 연락처 링크(Mastodon `rel="me"` `target="_blank"`, X `rel="noopener noreferrer"`)는 href·속성 유지.
- `is_spa_path`에 세 경로 추가, `/about`을 비SPA로 고정한 테스트 기대값을 뒤집는다.
- 삭제: `Views::Home::About/PrivacyPolicy/Terms`, `Components::Home::DocSection`, 이 화면에서만 쓰던 Rails locale 키.
- 테스트: `home_controller_test`의 세 테스트 → 셸 응답(200, title·description 메타) 테스트로 이동. wasm 컴포넌트 테스트로 본문 렌더 확인. ko·ja 키 집합 일치 검사(없으면 추가).
- 문서: `AGENTS.md` SPA 경로 목록·지운 화면·롤백 안내 갱신.

## 빌더에게 맡기는 것
- 키 이름의 세부 모양, 페이지 파일 배치(`web/src/pages/` 아래).
- 셸 응답 테스트의 위치(`home_controller_test` 유지 또는 `spa_controller_test`로 이동).
