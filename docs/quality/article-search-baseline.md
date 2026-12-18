# 기사 검색 품질 기준선

- 고정 기사 18개, PostgreSQL 한국어 사전(`textsearch_ko`, `ra-pg` 이미지 기준), 각도 기반 합성 벡터, 테스트 후보 풀 10개. 운영 순위나 Gemini 품질을 추정하는 수치가 아니다.
- 기사 키와 질의별 정답은 `test/support/article_search_quality.rb`에 있다. `cable`은 Solid Cable 내부 구조 기사, `objects`는 Solid Objects 기사에 대응한다. 각 질의의 정답은 해당 평가 범주(예: 한국어 성능 기사 2건, 자연어 의미 검색 대상 1건)만 포함하며 그 외는 비관련으로 둔다. 오답 열은 특히 구분할 사례다.
- 각 목록은 왼쪽부터 1위다. `전체`는 질의의 모든 개념이 일치한 기사, `일부`는 ⌈n/2⌉개 이상 일부 개념이 일치한 기사, `벡터`는 유사도 필터 적용 후 후보이며, 최종 결과에서 전체·일부 일치와 겹치는 항목은 키워드 단계 위치를 유지한다. `Solid Cable`(0°)과 `latency`(307°), 자연어 질의(310°)와 `cable`(3°)은 각도 차 53°(cos≈0.602)로 코사인 임계값(`0.6`) 바로 위의 경계 사례다.
- 지표는 최종 결과의 `상위 5`(정답 수/전체 정답 수), `R@50`(상위 50개 정답 수/전체 정답 수; 고정 기사 18개 환경에서는 최종 목록 전체 재현율과 같다), `P@10`(상위 10개 정답 수/10), `NDCG@10`(1위부터 정답에 1/log₂(순위+1)을 부여한 합을 이상적인 상위 10개 합으로 나눈 값)을 기록한다.
- 정답이 1개인 질의가 많아 지표 열은 이산적으로 포화하므로, 실제 회귀 판별은 단계별 목록(`전체`·`일부`·`벡터`·`최종`)의 정확 일치를 함께 본다.

`bin/rails test test/functions/articles/search_quality_test.rb`로 비교한다. 의도한 변화만 `ARTICLE_SEARCH_BASELINE_WRITE=1`로 재생성하고 diff를 검토한다.

질의 | 임베딩 | 정답 | 오답 | 전체 | 일부 | 벡터 | 최종 | 상위 5 | R@50 | P@10 | NDCG@10
--- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | ---
Solid Cable | 정상 | cable | objects, queue | cable | — | objects, cable, queue, latency | cable, objects, queue, latency | 1/1 | 1.000 | 0.100 | 1.000
Solid Cable | 장애 | cable | objects, queue | cable | — | — | cable | 1/1 | 1.000 | 0.100 | 1.000
SolidCable | 정상 | cable | objects, queue | cable | — | objects, cable, queue | cable, objects, queue | 1/1 | 1.000 | 0.100 | 1.000
SolidCable | 장애 | cable | objects, queue | cable | — | — | cable | 1/1 | 1.000 | 0.100 | 1.000
성능 | 정상 | speed, tuning | rails | speed, tuning | — | speed, tuning, rails, queue | speed, tuning, rails, queue | 2/2 | 1.000 | 0.200 | 1.000
성능 | 장애 | speed, tuning | rails | speed, tuning | — | — | speed, tuning | 2/2 | 1.000 | 0.200 | 1.000
Rails 성능 개선 | 정상 | speed, tuning | rails | speed | tuning | speed, tuning, rails, queue | speed, tuning, rails, queue | 2/2 | 1.000 | 0.200 | 1.000
Rails 성능 개선 | 장애 | speed, tuning | rails | speed | tuning | — | speed, tuning | 2/2 | 1.000 | 0.200 | 1.000
ブラウザ インタラクション | 정상 | browser | display | browser | display | browser, display, rails | browser, display, rails | 1/1 | 1.000 | 0.100 | 1.000
ブラウザ インタラクション | 장애 | browser | display | browser | display | — | browser, display | 1/1 | 1.000 | 0.100 | 1.000
C++ | 정상 | cpp | sharp, c | cpp | — | cpp, sharp, c, display | cpp, sharp, c, display | 1/1 | 1.000 | 0.100 | 1.000
C++ | 장애 | cpp | sharp, c | cpp | — | — | cpp | 1/1 | 1.000 | 0.100 | 1.000
데이터베이스 응답 시간을 줄이려면? | 정상 | latency | rails | — | — | latency, objects, cable | latency, objects, cable | 1/1 | 1.000 | 0.100 | 1.000
데이터베이스 응답 시간을 줄이려면? | 장애 | latency | rails | — | — | — | — | 0/1 | 0.000 | 0.000 | 0.000
Rails 8 | 정상 | rails8 | steps | rails8, steps | rails, tuning, speed, objects, cable | rails, tuning, speed, browser | rails8, steps, rails, tuning, speed, objects, cable, browser | 1/1 | 1.000 | 0.100 | 1.000
Rails 8 | 장애 | rails8 | steps | rails8, steps | rails, tuning, speed, objects, cable | — | rails8, steps, rails, tuning, speed, objects, cable | 1/1 | 1.000 | 0.100 | 1.000
Ruby 4.0 | 정상 | ruby40 | ruby34 | ruby40 | ruby34 | rails, tuning, speed, browser | ruby40, ruby34, rails, tuning, speed, browser | 1/1 | 1.000 | 0.100 | 1.000
Ruby 4.0 | 장애 | ruby40 | ruby34 | ruby40 | ruby34 | — | ruby40, ruby34 | 1/1 | 1.000 | 0.100 | 1.000
Claude Code | 정상 | claude | audit | claude, audit | — | rails, tuning, speed, browser | claude, audit, rails, tuning, speed, browser | 1/1 | 1.000 | 0.100 | 1.000
Claude Code | 장애 | claude | audit | claude, audit | — | — | claude, audit | 1/1 | 1.000 | 0.100 | 1.000
