---
name: ruby-news-pr-fix
description: ruby-news 저장소에서 전역 pr-fix 스킬을 확장하는 프로젝트 전용 규칙. PR 리뷰 피드백 반영 시 Ruby/Rails(Sorbet·Minitest·RSpec·Swagger·Packwerk), Rust/Leptos SPA(web/), 품질 게이트(bin/rake quality) 검증 기준을 정의한다.
---

# ruby-news PR Fix 프로젝트 확장

전역 `pr-fix` 워크플로우를 이 저장소(`ruby-news`)의 도구·테스트·품질 게이트 규칙에 맞게 오버라이드한다. 일반 절차(0~7단계)는 전역 `pr-fix`를 따르고, 아래 항목은 이 문서를 우선한다.

## 0단계 확장: 작업 환경·브랜치

- Ruby 명령은 `mise exec -- ...`로 실행한다.
- 테스트 DB는 PostgreSQL 기준(`TEST_DATABASE_URL` 우선)이며 SQLite 기준으로 해석·검증하지 않는다.
- `tapioca`·테스트 실행 중 로컬 개발 DB 드리프트로 `db/schema.rb`가 의도치 않게 변경되면 커밋하지 말고 `git restore db/schema.rb`로 원복한다.

## 3단계 확장: 기술적 검증 체크리스트

리뷰 피드백을 검증할 때 이 저장소의 핵심 제약을 함께 대조한다:
- **UI/접근성**: `DESIGN.md` §8(최소 44×44px 터치 영역) 및 §9(대비 기준 — 특히 `bg-surface-muted` 위 `text-content-muted` 금지)를 Rails Phlex와 SPA(`web/`) 모두에 적용한다.
- **Phlex / RubyUI**: ERB 신규 작성 금지, 시맨틱 토큰 사용, Tailwind v4 명칭 사용(`wrap-break-word` 등).
- **데이터·도메인 제약**: `Article`의 AI 요약·embedding·`discarded_at`·`social_post_ids`, `CommentThread::MAX_DEPTH` 및 `awesome_nested_set` 구조를 깨뜨리지 않는다.
- **fedipub**: 원인이 `fedipub`에 있으면 번들러 캐시가 아니라 로컬 `../federails`를 확인한다.

## 5단계 확장: 변경 영역별 검증 → 커밋 → push

### 1) 변경 영역별 검증 명령

**Rails 코드 (`app/`, `lib/`, `test/`, `spec/`):**
```bash
# 영향받는 테스트
mise exec -- bin/rails test test/path/to/affected_test.rb
mise exec -- bundle exec rspec spec/path/to/affected_spec.rb

# 린트 (unsafe 자동 수정 -A 금지)
mise exec -- bundle exec rubocop <변경된_파일>

# 타입 검사 (Steep 아님 — Sorbet 사용)
mise exec -- bundle exec srb tc

# 패키지/계층 경계 변경 시
mise exec -- bin/packwerk check
```

**API / rswag 스펙 변경 시:**
```bash
# Swagger 문서 재생성 (CI가 swaggerize diff를 검사)
mise exec -- env RAILS_ENV=test bundle exec rails rswag:specs:swaggerize

# API 응답 모양 변경 시 SPA 계약 픽스처 동기화
mise exec -- env SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb
```

**SPA (`web/`, Rust/Leptos) 변경 시:**
```bash
cargo fmt --manifest-path web/Cargo.toml --check
cargo clippy --manifest-path web/Cargo.toml --all-targets -- -D warnings
cargo test --manifest-path web/Cargo.toml
cd web && wasm-pack test --headless --chrome
```
- SPA 문구는 `web/locales/{ko,ja}.json` 양쪽에 추가한다.
- `web/style/tokens.css`와 `app/assets/tailwind/tokens.css`의 공통 토큰을 바꿨으면 둘을 같은 PR에서 동기화한다.

**`Gemfile` / `Gemfile.lock` 변경 시:**
```bash
mise exec -- env RUBYOPT="-r$PWD/sorbet/tapioca/skip_broken_rbs_rewrite.rb" bin/tapioca gem
```

**마이그레이션 변경 시:**
- 개발 DB에서 덤프하지 않고 `AGENTS.md` 절차대로 `db/schema.rb`를 치운 새 DB에서 전체 마이그레이션을 돌려 덤프한다.

### 2) 필수 품질 게이트 (완료 전 항상 실행)

```bash
mise exec -- bin/rake quality
```
- 4/4 게이트(Line coverage, Branch coverage, Flog max method/class) 통과를 확인하고 수치를 최종 보고와 커밋 메시지에 기록한다.

### 3) 커밋·push 규칙

- 커밋 메시지, 스레드 reply, 최종 보고는 모두 한국어로 작성한다(로그·명령어 출력은 원문 유지).
- 커밋 메시지 본문에 반영한 리뷰 항목과 실행한 테스트·품질 게이트 결과를 기록한다.
- 코드 수정 후 `graphify` 훅이 자동으로 돌지 않았다면 필요 시 `graphify update .`로 그래프를 갱신한다.
