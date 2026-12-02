# AlNews Pi 가드레일

Pi가 신뢰한 프로젝트에서 `.pi/extensions/`와 `.pi/prompts/`는 자동으로 로드됩니다(Pi 1.7.0에서 단독 로딩 확인). 별도 패키지 설치나 `.pi/settings.json` 등록은 필요하지 않습니다. `/implement`와 `/review`는 `AGENTS.md` 및 `docs/architecture-layers.md`를 기준으로 작업을 안내합니다.

- `write`·`edit` 성공 직후 Ruby 파일을 RuboCop으로 검사합니다. 종료 직전에는 Bash 변경과 작업 중 커밋을 포함해 현재 설정으로 다시 검사합니다. 두 검사 모두 프로젝트의 RuboCop 제외 규칙을 지킵니다. Pi Lens를 대체하지 않으며 다른 활성 훅과의 공존은 별도 검증이 필요합니다.
- Rails 관련 파일이 바뀌면 `bin/packwerk check`를 실행합니다. Packwerk 설정이 바뀌면 `validate`와 `bin/packwerk-layer-probe`도 실행합니다. [Packwerk 검사 한계](../docs/architecture-layers.md#검사로-보장할-수-없는-경계)는 그대로입니다. 예를 들어 레이어를 지정하지 않은 루트 패키지(`app/services`, `app/components`, `app/jobs` 등), 외부 젬 상수, 덕 타이핑된 요청 객체 전달은 검사하지 않습니다.
- 테스트 단계에서는 Tailwind CSS를 먼저 빌드하고(2분 제한), RSpec과 Minitest를 전체 실행해 `coverage/.quality_last_run.json`을 다시 만듭니다. 변경된 시스템 테스트는 별도로 실행합니다. 마지막에 `bin/rake quality`로 판정합니다. `.simplecov` 변경도 이 경로를 탑니다. Sorbet 검사는 이 Extension의 범위가 아닙니다.
- 필요한 젬·libvips·기존 PostgreSQL 테스트 DB를 먼저 준비하고, 별도 DB를 사용하려면 Pi 시작 전에 `TEST_DATABASE_URL`을 설정하세요. 스위트의 기존 스키마 유지 절차가 테스트 DB 스키마를 다시 로드할 수 있습니다.
- 첫 실패에서 이후 검사를 중단하고 로그 끝부분(stdout 2,500자, stderr 1,500자)을 전달합니다. 수정 가능한 실패에 한해 작업당 한 번 재시도를 요청합니다. 최종 실패나 확인된 환경 오류는 UI 또는 stderr로 알립니다. Pi 프로세스의 종료 코드를 변경하지는 않습니다.
- 새 요청에서는 이전 검증 상태를 이월하지 않습니다. 읽기 전용 요청·다른 워크트리의 변경에는 이 검사가 적용되지 않으며, 사용자 중단과 Extension 비활성화를 막지 않습니다. 병합 판단은 CI가 맡습니다.

Extension 회귀 테스트: `node --test test/pi/project_guardrails.test.mjs` (기존 GitHub Actions에는 포함되지 않음).
