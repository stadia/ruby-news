# 기사 검색 성능 측정 (#1359)

## 무엇을 바꿨나

기존 `feat/1360-field-ranking`(`cdc4289c`)에서는 Pagy가 전체 건수를 세고 목록을 읽으면서 동일한 후보 CTE(`search_sources`)와 필드 채점을 두 번 실행했다.

- **API (`Articles::Search.index_html`)**: 좁은 행(`articles.id`)에서만 `COUNT(*) OVER ()`를 계산해 한 번의 후보 쿼리로 전체 건수와 현재 페이지 ID(최대 15건)를 읽고, 반환된 페이지 ID만 기본 키로 조회(`without_toast` + 연관 선로딩)한다. 넓은 행(`without_toast`) 대신 `id`만 윈도 집계에 태워 `WindowAgg` tuplestore와 `Sort` 메모리 사용량을 크게 줄였다. 첫 페이지가 비면 전체도 0건이며, 두 번째 이후 페이지가 비었을 때만 별도 COUNT로 범위 밖 응답의 실제 건수와 페이지 수를 보존한다.
- **SPA 검색 셸 (`Articles::Search.page_articles`)**: JSON-LD ItemList에는 전체 건수·추천·연관 선로딩이 필요 없으므로 `WindowAgg`나 범위 밖 폴백 COUNT 없이 해당 페이지의 `id`·`slug`만 조회한다.
- **페이지 번호 계약**: API와 SPA 셸 모두 `Articles::Search::MAX_PAGE`(`4_294_967_295`) 이하의 양의 u32 정수만 허용하고 그 밖의 값은 1로 정규화한다.

## 측정 조건과 한계

- PostgreSQL 18.4 (`Postgres.app`, `shared_buffers 512MB`, `work_mem 16MB`). 로컬 단일 클라이언트, 동일 DB(`ra_news_search_bench_test`)에서 변경 전(`cdc4289c`) → 후 순서로 측정했다. 운영 트래픽·동시성·디스크 콜드 스타트·시간 흐름 교란(OS 캐시, autovacuum 등)을 통제한 측정이 아니다.
- 공개 기사 6,000개와 검색 문서 6,000개. 본문은 32자 해시 12회 반복과 정해진 키워드 조합, 제목은 일부 한국어 일치. 태그 1개와 본문 검색과 겹치지 않는 연결 300개, 3,072차원 halfvec 256개. `VACUUM ANALYZE` 후 실행.
- **측정 한계**:
  - 시드 기사에 `user_id`·`site_id`가 없어 `belongs_to` 선로딩 쿼리가 생략되므로, 아래 총 SQL 수는 운영 기사(작성자·사이트 보유)의 선로딩 포함 SQL 수보다 적다. 대신 무거운 후보 CTE(`search_sources`) 쿼리 수가 2회 → 1회로 줄어든 점이 핵심이다.
  - 테스트 환경의 벡터 후보 풀은 `10`개(운영 `config/hybrid_search.yml`은 `100`개)이며, 범위 밖 페이지(윈도 쿼리 + 폴백 COUNT 2회 실행)는 별도로 계측하지 않았다.
  - 변경 전 경로는 컨트롤러의 `pagy(:offset, ...)` 자체가 아니라 스크립트가 `Pagy::Offset.new` + `relation.count(:all)`로 재현한 근사 경로다.
  - `Articles::Search.index_html` 호출부터 건수·페이지 기사 로드까지 측정하며 HTTP·렌더링·직렬화는 제외한다. SQL 수는 스키마·트랜잭션 제어문을 제외한 호출당 횟수다.
- Rails SQL 캐시를 끄고 쿼리별 3회 예열 후 결과 확인 및 계획 수집 1회, 이어서 임베딩 캐시 적중·미적중을 교대로 각각 40회(`SAMPLES=40`) 실행했다. `CLOCK_MONOTONIC` 경과 시간의 정렬된 20번째·38번째가 p50·p95다(`SAMPLES` 기본값 `20`에서는 10번째·19번째이며, n=40의 p95는 상위 3번째 값이라 단발 지연에 민감하다). `MemoryStore`와 로컬 임베딩 대역을 사용해 적중 0회·미적중 1회를 검증하며 Gemini 네트워크 지연은 포함하지 않으므로 적중/미적중 차이를 실제 API 효과로 해석하지 않는다.

## 질의·라벨·산출 파일 대응표

| 라벨 | 파일 접두사 | 질의 | 페이지 |
|---|---|---|---:|
| 일반어 | `common` | `성능` | 1 |
| 희귀어 | `rare` | `quasarprobe` | 1 |
| 기술명 | `tech` | `Solid Cable` | 1 |
| 복수어 | `multi` | `Rails 성능 개선` | 1 |
| 일본어 | `japanese` | `ブラウザ` | 1 |
| 결과 없음 | `empty` | `unfindableprobe` | 1 |
| 깊은 페이지 | `deep` | `성능` | 90 |

## 결과 (`cdc4289c` → 현재)

각 칸은 변경 전 → 후, 시간 단위는 ms이다. 7개 질의 모두 전체 건수와 해당 페이지 ID·순서가 일치했다. 총 SQL 수는 15건 PK 조회 1회가 추가돼 `empty`(4→3) 외에는 동일하지만, 후보 CTE(`search_sources`) 실행이 모두 2회 → 1회로 줄었다.

| 질의 | 건수 | 총 SQL | 적중 p50 | 적중 p95 | 미적중 p50 | 미적중 p95 |
|---|---:|---:|---:|---:|---:|---:|
| 성능 (`common`) | 1508 | 5→5 | 24.03→19.52 | 34.17→29.95 | 22.84→19.08 | 41.70→30.63 |
| quasarprobe (`rare`) | 16 | 6→6 | 10.49→7.23 | 18.71→10.82 | 10.78→7.05 | 23.88→10.31 |
| Solid Cable (`tech`) | 609 | 6→6 | 25.08→18.51 | 33.39→22.95 | 26.26→17.92 | 31.37→23.90 |
| Rails 성능 개선 (`multi`) | 909 | 5→5 | 39.40→30.49 | 45.34→39.09 | 39.12→30.29 | 44.56→32.95 |
| ブラウザ (`japanese`) | 210 | 5→5 | 13.64→17.07 | 27.98→21.85 | 14.39→16.51 | 27.07→20.56 |
| unfindableprobe (`empty`) | 0 | 4→3 | 16.51→10.59 | 20.88→15.23 | 16.06→11.32 | 20.76→16.31 |
| 성능 90페이지 (`deep`) | 1508 | 5→5 | 26.57→20.37 | 29.24→22.79 | 26.85→20.29 | 33.84→23.14 |

- 7개 질의 모두 p95가 내려갔고, 6개 질의에서 p50도 내려갔다. 특히 깊은 페이지(`deep`, 90페이지)는 좁은 행 정렬로 전환하면서 적중 p50 `26.57→20.37ms`, p95 `29.24→22.79ms`, 미적중 p50 `26.85→20.29ms`, p95 `33.84→23.14ms`로 개선됐다.
- 일본어(`japanese`)는 DB 실행 시간 합계(`2.78→1.88ms`)와 p95(`27.98→21.85ms`)가 줄었으나 p50은 `13.64→17.07ms`로 소폭 높게 관측됐다. DB 시간이 2ms 미만인 짧은 질의라 15건 PK 조회 왕복과 소표본(n=40)·순차 실행 편차의 영향이 섞일 수 있어 원인 단정 없이 수치 그대로 기록한다.

## PostgreSQL 실행 계획

`EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)`의 단일 실행 시간과 루트 `Shared Hit Blocks`. 별도 벡터 조회·PK/연관 로드·계획 수립 시간은 제외했다. `Shared Read Blocks`와 `Temp Written Blocks`는 모두 0이었다.

| 질의 | 전 COUNT ms | 전 목록 ms | 후 윈도 목록 ms | 버퍼 적중 전 합계 → 후 | 정렬 메모리 전 → 후 | WindowAgg 메모리 |
|---|---:|---:|---:|---:|---|---:|
| 일반어 (`common`) | 3.31 | 14.47 | 15.89 | 6132→5503 | top-N heapsort 32→27kB | Memory 99kB |
| 희귀어 (`rare`) | 0.10 | 0.18 | 0.71 | 202→101 | quicksort 29→26kB | Memory 17kB |
| 기술명 (`tech`) | 3.43 | 7.52 | 5.36 | 6084→3042 | top-N heapsort 32→27kB | Memory 50kB |
| 복수어 (`multi`) | 5.36 | 28.17 | 18.16 | 7429→5676 | top-N heapsort 32→27kB | Memory 66kB |
| 일본어 (`japanese`) | 0.84 | 1.94 | 1.88 | 2325→1441 | top-N heapsort 31→26kB | Memory 28kB |
| 결과 없음 (`empty`) | 0.20 | 0.33 | 0.31 | 68→34 | quicksort 25→25kB | - |
| 깊은 페이지 (`deep`) | 2.38 | 16.55 | 12.23 | 6132→5503 | quicksort 437→155kB | Memory 99kB |

- 7개 질의 모두 `Shared Hit Blocks`가 줄었고(기술명·희귀어·결과 없음은 정확히 절반), 복수어·기술명·깊은 페이지에서는 단일 윈도 쿼리 자체가 변경 전 목록 쿼리보다도 빨라졌다(좁은 행 정렬로 `deep` quicksort 메모리가 `437kB → 155kB`로 감소). 절감 시간은 대체로 제거된 COUNT 쿼리 + 넓은 행 정렬 비용과 맞물린다.
- **대규모 후보(`work_mem=4MB`) `WindowAgg` tuplestore 검증**: 100,000행 임시 테이블(행 폭 ~340B)에서 `SET LOCAL work_mem = '4MB'`로 `COUNT(*) OVER () ... ORDER BY id DESC LIMIT 15`를 비교했다.
  - 넓은 행(`without_toast` 유사, width=341): `WindowAgg Storage: Disk Maximum Storage: 33497kB`, `temp read=7898 written=4188`, `Execution Time: 68.03ms`.
  - 좁은 행(`id`만, width=16): `WindowAgg Storage: Memory Maximum Storage: 3945kB`, `Temp Written Blocks = 0`, `Execution Time: 20.84ms`.
  - 좁은 행 투영 덕분에 기본 `work_mem=4MB`에서도 10만 행까지 디스크 스필 없이 메모리 안에서 처리된다.

## 재현

전용 빈 테스트 DB(`ra_news_search_bench_test`, 스크립트가 DB 이름을 고정 검사)만 사용한다. 파괴적 단계(`db:schema:load:primary`)는 스크립트 안전장치 밖에서 실행되므로 반드시 `TEST_DATABASE_URL`과 DB 이름을 먼저 확인하고, 셸 환경 오염을 막기 위해 `export` 대신 명령마다 `env`를 사용한다.

```sh
TEST_DATABASE_URL="postgres://localhost:5432/ra_news_search_bench_test"
: "${TEST_DATABASE_URL:?TEST_DATABASE_URL이 비어 있습니다}"
case "$TEST_DATABASE_URL" in
  */ra_news_search_bench_test) ;;
  *) echo "전용 DB(ra_news_search_bench_test)만 허용합니다" >&2; exit 1 ;;
esac

# 최초 1회, 새 전용 DB에서만 실행 (기존 테이블을 force: :cascade로 재생성)
env RAILS_ENV=test TEST_DATABASE_URL="$TEST_DATABASE_URL" bin/rails db:create:primary db:schema:load:primary

# 비교 기준(머지 직전 베이스 브랜치 또는 기준 커밋) 워크트리 생성
# (추적되지 않는 .env/credentials가 필요하면 새 워크트리에 복사)
bench="$PWD/script/article_search_benchmark.rb"
base_ref="$(git merge-base HEAD origin/main)" # 또는 비교할 기준 브랜치/커밋
git worktree add --detach ../search-before "$base_ref"

(cd ../search-before && env RAILS_ENV=test TEST_DATABASE_URL="$TEST_DATABASE_URL" SAMPLES=40 bin/rails runner "$bench")
env RAILS_ENV=test TEST_DATABASE_URL="$TEST_DATABASE_URL" SAMPLES=40 bin/rails runner "$bench"

# 두 워크트리 결과(count, ids, hit/miss) 일치 확인
ruby -rjson -e '
  %w[common rare tech multi japanese empty deep].each do |c|
    b = JSON.parse(File.read("../search-before/tmp/search-benchmark/#{c}.json"))
    a = JSON.parse(File.read("tmp/search-benchmark/#{c}.json"))
    raise "#{c} mismatch" unless b.values_at("count", "ids") == a.values_at("count", "ids")
    puts "#{c}: count=#{a["count"]} hit=#{b["hit"]}->#{a["hit"]} miss=#{b["miss"]}->#{a["miss"]}"
  end
'

# 정리
git worktree remove ../search-before
env RAILS_ENV=test TEST_DATABASE_URL="$TEST_DATABASE_URL" bin/rails db:drop:primary
```

각 워크트리의 `tmp/search-benchmark/`에 질의별 JSON(건수, ID, SQL 수, 적중·미적중 `[p50,p95]`)과 `*-vector.json`, `*-count.json`, `*-page.json` 또는 `*-window.json` 계획이 생긴다. 같은 DB를 사용하는 동안 다른 테스트나 데이터 변경을 실행하지 않는다. 검색 품질은 별도 테스트 DB에서 `bin/rails test test/functions/articles/search_quality_test.rb test/functions/articles/search_ranking_test.rb`로 확인한다.
