# AlNews Pi 가드레일

Pi 1.7 이상에서 프로젝트를 신뢰하면 `.pi/extensions/`와 `.pi/prompts/`가 자동으로 로드됩니다. 별도 패키지 설치나 `.pi/settings.json` 등록은 필요하지 않습니다. `/implement`와 `/review`는 `AGENTS.md` 및 `docs/architecture-layers.md`를 기준으로 작업을 안내합니다.

- `write`·`edit` 성공 직후 변경된 Ruby 파일을 RuboCop으로 검사합니다. 종료 직전에 Bash 등으로 바꾼 파일과 이미 커밋한 변경도 확인합니다. Pi Lens의 LSP 진단은 그대로 동작합니다.
- Rails 관련 파일이 바뀌면 `bin/packwerk check`를 실행합니다. Packwerk 설정이 바뀌면 `validate`와 `bin/packwerk-layer-probe`도 실행합니다. Packwerk의 사각지대인 직접 I/O와 Rails 요청 객체 전달은 이번 버전에서 자동 차단하지 않습니다.
- 실행 가능한 테스트 파일만 바뀌고 커버리지 스냅샷이 있으면 해당 테스트를 선택합니다. 앱 코드·설정·fixture가 바뀌거나 스냅샷이 없으면 RSpec과 Minitest 전체 스위트를 실행합니다. 변경된 시스템 테스트는 별도로 실행합니다. 마지막 품질 게이트는 `bin/rake quality`입니다.
- Rails 검사는 프로젝트의 기존 PostgreSQL 테스트 환경을 사용합니다. 필요한 젬·libvips·테스트 DB를 먼저 준비하고, 별도 DB를 사용하려면 Pi 시작 전에 `TEST_DATABASE_URL`을 설정하세요. Extension은 DB를 생성하거나 초기화하지 않습니다.
- 필수 검사가 실패하면 에이전트에 로그와 수정 기회를 한 번 제공합니다. 계속 실패하면 검증 실패를 표시합니다. 읽기 전용 작업에서 기존 미커밋 변경만 있는 경우 검사를 새로 실행하지 않습니다. 사용자 중단, 다른 워크트리에서의 변경, Extension 비활성화까지 막는 기능은 아니며 병합 판단은 CI가 맡습니다.

Extension 회귀 테스트: `node --test test/pi/project_guardrails.test.mjs`
