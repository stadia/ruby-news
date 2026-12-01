---
description: AlNews의 Rails 계층 경계와 회귀 위험을 검토합니다.
---

검토 대상: $ARGUMENTS

`AGENTS.md`와 `docs/architecture-layers.md`를 기준으로 변경 사항을 검토하세요. Packwerk가 검사하는 패키지 의존 방향과, 검사하지 못하는 요청 객체 전달·외부 I/O 직접 호출을 구분하세요. 확인된 문제에 파일·줄과 실제 영향을 적고, 실행한 검사와 미실행 검사를 구분하세요. 코드 변경은 별도 요청이 있을 때만 하세요.
