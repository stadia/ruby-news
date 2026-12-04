# web — SPA 프런트엔드 (Leptos CSR)

이 디렉터리는 독립 프로젝트다. `web/` 밖의 파일을 참조하지 않는다. 백엔드와는 HTTP 계약(`/api/v1`, meta 계약, 같은 출처 세션 쿠키)으로만 연결된다.

## 준비

```bash
rustup target add wasm32-unknown-unknown
brew install trunk wasm-pack
```

## 개발 서버

저장소 루트에서 `bin/dev-spa`를 실행하면 `bin/dev`(Rails, Tailwind watch)에 `trunk watch --dist ../public/spa-assets`를 더해 함께 띄운다. 운영과 같이 `http://localhost:3000` 하나로 접속한다. SPA 경로는 Rails가 빌드된 셸을 주고, 나머지 경로는 기존 Rails 화면이 그린다. `web/`을 고치면 다시 빌드되니 새로고침하면 된다.

- 첫 빌드가 끝나기 전에는 `public/spa-assets`에 셸이 없어 SPA 경로가 `ShellError`(500)를 낸다. `spa |` 로그에 `✅ success`가 나온 뒤 접속한다.
- 빌드가 실패해도 Rails는 계속 돌고 이전 셸을 서빙한다. 고친 내용이 안 보이면 먼저 `spa |` 로그의 `ERROR`를 확인한다.

SPA만 따로 띄우려면 다음과 같이 한다.

```bash
trunk serve --port 8080 --public-url /
```

- 이 개발 서버는 모든 경로에 셸을 준다. 그래서 SPA에 없는 경로(`/`, `/terms` 등)는 "찾을 수 없는 페이지"로 보인다. 전체 화면을 확인할 때는 `bin/dev-spa`를 쓴다.
- `/api/v1/*`은 `http://localhost:3000`(Rails)으로 프록시한다(`Trunk.toml`).
- 이 디렉터리의 `config.json`은 개발용(`trunk serve`, `bin/dev-spa`)이다. 배포용 설정은 `config/spa/config.json`이다.
- `config.json`의 `footer`(`social_links`·`legal_links`·`copyright_year`)는 푸터 링크다. 서비스마다 달라 UI 문구가 아니라 설정에 둔다. `icon`은 `mastodon`·`x`·`github`·`slack`·`discord`·`rss`를 안다. 두 `config.json`의 `footer`가 같은지와 내부 경로가 Rails 라우트인지는 `test/config/spa_config_test.rb`가 검사한다.
- 배포는 Dockerfile `web` stage가 `trunk build --release`를 실행하고 결과를 `public/spa-assets`에 넣는다.
- 알려진 제약: 목록 API는 keyset 페이지네이션이라 예전 Rails 목록의 `?page=N` 링크는 SPA에서 첫 페이지로 열린다(오류 없음, canonical에 쿼리가 없어 색인 영향 없음).
- `config/spa/*`가 dist의 `config.json`을 덮어쓴다.
- Rails는 첫 요청의 셸 `<!--HEAD-->`를 `SpaMeta`로 직접 채운다. 이후 클라이언트 이동은 같은 데이터의 `GET /api/v1/meta` 계약을 이용한다. 다른 서비스도 같은 경로(`/spa-assets/`)로 dist와 설정을 서빙한다.
- Rails의 Google 태그는 첫 방문을, SPA는 내부 이동을 `page_view`로 기록한다. 두 도메인의 GA4 웹 스트림에서 브라우저 기록 변경 자동 측정을 끄고(초기 페이지뷰는 유지), 배포 후 DebugView에서 내부 이동당 한 건이 기록되는지 확인한다.
- `Trunk.toml`의 `/spa-assets/` 개발 프록시는 포트 8080을 바라본다. 포트를 바꾸면 이 프록시 주소도 함께 바꿔야 한다.
- 개발 서버는 루트(`/`)에서 띄운다. release 빌드의 자산 경로는 `/spa-assets/`다.
- 로그인이 필요한 동작(좋아요·부스트)은 Rails(`http://localhost:3000/login`)에서 로그인하면 같은 `localhost` 쿠키로 동작한다.

## 검증

```bash
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo clippy --target wasm32-unknown-unknown --all-targets -- -D warnings
cargo test                                      # 단위·계약 테스트
wasm-pack test --headless --chrome --test web   # 컴포넌트 브라우저 테스트
trunk build --release                           # dist/
```

## 계약 fixture

`contract/*.json`은 백엔드의 실제 응답이다. CI는 응답 상태, OpenAPI 스키마, fixture의 키와 JSON 타입을 비교한다. API 응답 모양이 바뀌면 저장소 루트에서 다시 만든다.

```bash
SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb
```

## 규칙

- UI 문구는 `locales/{ko,ja}.json`에 추가한다. 두 파일의 키는 같아야 한다(`cargo test`가 검사).
- 색은 시맨틱 토큰 클래스만 쓴다. `style/tokens.css`는 Rails `app/assets/tailwind/tokens.css`의 사본이다. 토큰을 바꿀 때 두 파일을 같은 PR에서 고친다.
- 인라인 style을 쓰지 않는다. 다크 모드는 루트 `theme-dark` 클래스(`dark:` variant)로 처리한다.
