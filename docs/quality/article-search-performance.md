# 기사 검색 성능 측정 (#1359)

## 무엇을 바꿨나

기존 `478a3161`에서는 Pagy가 건수를 세고 목록을 읽으면서 동일한 후보 조인과 집계를 두 번 실행했다. `Articles::Search.index_html`에서 `COUNT(*) OVER ()`를 LIMIT/OFFSET 전에 계산해 한 번으로 줄였다. 첫 페이지의 빈 목록은 0건이다. 두 번째 이후 페이지에 행이 없을 때만 별도 COUNT를 실행해 범위 밖 응답의 실제 건수와 페이지 수를 보존한다. API와 SPA ItemList는 같은 페이지 번호 규칙(양의 u32, 그 밖은 1)과 Pagy의 설정값을 쓴다.

## 측정 조건

- PostgreSQL 18.4, `ghcr.io/stadia/ra-pg:18` linux/amd64 컨테이너, shared_buffers 128MB, work_mem 4MB. 로컬 단일 클라이언트, 동일 DB에서 변경 전 → 후 순서로 측정했다. 운영 트래픽·동시성·디스크 콜드 스타트 측정이 아니다.
- 공개 기사 6,000개와 검색 문서 6,000개. 본문은 32자 해시 12회 반복과 정해진 키워드 조합, 제목은 일부 한국어 일치. 태그 1개와 본문 검색과 겹치지 않는 연결 300개, 3,072차원 halfvec 256개. VACUUM ANALYZE 후 실행. 테스트 벡터 풀 10개, 한 페이지 15개.
- `Articles::Search.index_html` 호출부터 건수·페이지 기사 로드까지 측정한다. 연관 레코드 선로딩과 빈 결과의 추천 시도를 포함한다. HTTP·화면 렌더링·직렬화는 제외한다. SQL 수는 스키마·트랜잭션 제어문을 제외한 호출당 횟수다.
- Rails SQL 캐시를 끄고 쿼리별 3회 예열 후 결과 확인 및 계획 수집 1회, 이어서 임베딩 캐시 적중·미적중을 교대로 각각 40회 실행했다. `CLOCK_MONOTONIC` 경과 시간의 정렬된 20번째·38번째가 p50·p95다. MemoryStore와 로컬 임베딩 대역을 사용해 적중 시 호출 0회, 미적중 시 1회를 검증한다. Gemini 네트워크 지연은 포함하지 않으므로 미적중이 더 빠른 경우를 실제 API 효과로 해석하지 않는다.

## 결과

각 칸은 변경 전 → 후. 시간 단위는 ms이다. 7개 질의 모두 전체 건수와 해당 페이지 ID·순서가 같았다.

| 질의 | 건수 | SQL | 적중 p50 | 적중 p95 | 미적중 p50 | 미적중 p95 |
|---|---:|---:|---:|---:|---:|---:|
| 성능 | 1508 | 5→4 | 112.68→97.02 | 140.24→123.05 | 113.33→96.06 | 134.03→124.66 |
| quasarprobe | 16 | 6→5 | 38.51→26.27 | 47.19→31.60 | 37.30→25.72 | 44.60→35.19 |
| Solid Cable | 609 | 6→5 | 87.09→55.03 | 93.06→62.72 | 87.54→55.70 | 93.82→62.40 |
| Rails 성능 개선 | 909 | 5→4 | 299.66→221.00 | 335.03→310.47 | 298.35→218.79 | 333.07→255.44 |
| ブラウザ | 210 | 5→4 | 50.24→42.59 | 59.75→46.13 | 50.29→42.84 | 59.24→45.64 |
| unfindableprobe | 0 | 4→3 | 24.81→23.18 | 31.73→25.06 | 24.27→22.80 | 27.84→26.81 |
| 성능 90페이지 | 1508 | 5→4 | 127.34→112.09 | 139.85→149.57 | 126.73→112.69 | 138.11→159.62 |

모든 경우 SQL이 한 번 줄고 p50이 낮아졌다. **90페이지 p95는 적중 시 9.72ms, 미적중 시 21.51ms 늘었다.** 깊은 페이지는 OFFSET 앞의 행까지 정렬한다. 이 측정만으로 변동 원인을 단정할 수 없고, 전체 건수가 필요한 API에서 임의로 결과 상한을 다시 씌우거나 커서 방식으로 바꾸지는 않았다.

## PostgreSQL 실행 계획

`EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)`의 단일 실행 시간과 루트 Shared Hit Blocks. 별도 벡터 조회·연관 로드·계획 수립 시간은 아래 표에서 제외했다. Shared Read Blocks와 Temp Written Blocks는 모두 0이었다.

| 질의 | 전 COUNT ms | 전 목록 ms | 후 윈도 목록 ms | 버퍼 적중 전 합계 → 후 |
|---|---:|---:|---:|---:|
| 일반어 | 23.21 | 75.59 | 78.86 | 2050→1475 |
| 희귀어 | 5.45 | 7.56 | 7.62 | 670→549 |
| 기술명 | 23.99 | 36.51 | 38.13 | 2762→1742 |
| 복수어 | 82.87 | 179.37 | 180.47 | 10689→6703 |
| 일본어 | 8.51 | 19.93 | 20.96 | 1992→1307 |
| 결과 없음 | 0.52 | 0.55 | 0.70 | 73→36 |
| 깊은 페이지 | 22.63 | 93.61 | 96.88 | 2050→1475 |

- 한·일 일반어는 tsvector GIN과 원문 pg_bigm, 영문 희귀어는 tsvector와 `lower(content)` pg_bigm을 사용했다. 기술명은 `lower(content)` GIN으로 좁힌 뒤 경계를 검사했다. 복수어에는 세 인덱스가 모두 등장한다. 같은 후보를 다시 스캔하는 COUNT 제거가 주된 차이다.
- `Solid Cable`의 태그 경로는 작은 tags·taggings를 순차 스캔한 Nested Loop(300행)였다. 전 COUNT 0.40ms + 목록 0.53ms, 후 0.44ms였다. 이 크기에서 태그 인덱스를 추가할 근거는 없었다.
- 복수어의 최종 정렬은 전후 모두 top-N heapsort 32kB, 깊은 페이지는 quicksort 437kB다. 깊은 페이지의 최종 정렬 자체 시간(자식 시간 차감)은 26.78→26.65ms, WindowAgg 자체 시간은 5.15ms였다. 더 큰 후보 집합에서는 윈도 집계의 임시 파일 사용과 깊은 페이지 지연을 별도로 확인해야 한다.

## 재현

전용 빈 테스트 DB만 사용한다. 아래의 `TEST_DATABASE_URL`은 직접 지정한다. 스크립트는 DB 이름과 환경을 확인하며 기존 테이블을 비우지 않는다. 기존 데이터가 없는 최초 실행에만 시드한다.

```sh
export RAILS_ENV=test TEST_DATABASE_URL=postgres://localhost/ra_news_search_bench_test SAMPLES=40
bin/rails db:create:primary db:schema:load:primary  # 최초 1회, 새 전용 DB에서만 실행
bench="$PWD/script/article_search_benchmark.rb"
git worktree add --detach ../search-before 478a3161
(cd ../search-before && bin/rails runner "$bench")
bin/rails runner "$bench"
```

각 워크트리의 `tmp/search-benchmark/`에 질의별 JSON(건수, ID, SQL 수, 적중·미적중 `[p50,p95]`)과 `*-vector.json`, `*-count.json`, `*-page.json` 또는 `*-window.json` 계획이 생긴다. 같은 DB를 사용하는 동안 다른 테스트나 데이터 변경을 실행하지 않는다. 검색 품질은 별도 테스트 DB에서 `bin/rails test test/functions/articles/search_quality_test.rb test/functions/articles/search_ranking_test.rb`로 확인한다.
