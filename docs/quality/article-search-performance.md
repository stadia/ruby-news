# 기사 검색 성능 측정 (#1359)

## 무엇을 바꿨나

기존 `feat/1360-field-ranking`(`cdc4289c`)에서는 Pagy가 전체 건수를 세고 목록을 읽으면서 동일한 후보 CTE(`search_sources`)와 필드 채점을 두 번 실행했다.

- **API (`Articles::Search.index_html`)**: 좁은 행(`articles.id`)에서만 `COUNT(*) OVER ()`를 계산해 한 번의 후보 쿼리로 전체 건수와 현재 페이지 ID(최대 15건)를 읽고, 반환된 페이지 ID만 기본 키로 조회(`without_toast` + 연관 선로딩)한다. 넓은 행(`without_toast`) 대신 `id`만 윈도 집계에 태워 `WindowAgg` tuplestore와 `Sort` 메모리 사용량을 크게 줄였다. 첫 페이지가 비면 전체도 0건이며, 두 번째 이후 페이지가 비었을 때만 별도 COUNT로 범위 밖 응답의 실제 건수와 페이지 수를 보존한다.
- **SPA 검색 셸 (`Articles::Search.page_articles`)**: JSON-LD ItemList에는 전체 건수·추천·연관 선로딩이 필요 없으므로 `WindowAgg`나 범위 밖 폴백 COUNT 없이 해당 페이지의 `id`·`slug`만 조회한다.
- **페이지 번호 계약**: API와 SPA 셸 모두 `Articles::Search::MAX_PAGE`(`4_294_967_295`) 이하의 양의 u32 정수만 허용하고 그 밖의 값은 1로 정규화한다.

## 당시 측정 조건과 한계 (#1359)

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

## 당시 결과 (`cdc4289c` → #1359)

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

## 당시 PostgreSQL 실행 계획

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

## #1371 회귀 재현용 긴 문서 벤치마크

위 표는 **기존 짧은 합성 문서**에서 측정한 #1359의 역사적 결과다. #1371의 운영 검색 문서는 평균 20,862자였고, `Kamal`의 본문 LIKE가 3,395건의 후보를 반환해 Bitmap Heap Scan에서 약 1초를 소비했다. 혼합 자연어 질의는 API에서 7.1초까지 걸렸다. 이 글 아래의 새 코퍼스에서 얻은 수치를 위 표와 직접 비교하지 않는다.

### 새 코퍼스 및 질의

- 공개 기사 6,000건, 본문 목표 평균 20,862자(약 15,862~25,862자). 서로 다른 문서·문단 식별자와 다국어 문장을 결정적으로 조합하여 동일한 입력으로 다시 생성할 수 있다. 단순 해시 반복만으로는 실제 본문의 TOAST 읽기·압축 비용 및 영문 바이그램 분포를 자극하기 어렵다.
- 영문 정답 단어와 단어 내부 일치를 별도로 주입한다: `RSpec`/ `perspective`, `Native`/ `alternative`, `Rails`/ `guardrails`, `Code`/ `codebase`. `Kamal`은 300건에 넣고, 약 56%의 문서에는 `ka`, `am`, `ma`, `al`이 떨어져 있는 `Kafka example manual local`을 넣는다. 이는 LIKE 실제 일치가 아닌 **바이그램 인덱스 재확인에서 탈락할 후보**를 의도적으로 만든다.
- 기존 태그·벡터·일본어·일반/희귀/빈 결과 질의는 유지한다. #1371의 주요 질의와 범위를 벗어난 페이지를 추가한다.

| 라벨 | 질의 | 페이지 |
|---|---|---:|
| `kamal` | Kamal | 1 |
| `rspec` | rspec | 1 |
| `claude` | Claude Code | 1 |
| `hotwire` | Hotwire Native | 1 |
| `natural` | Rails 앱을 AI 에이전트가 관리하게 하는 방법 | 1 |
| `outside` | 성능 | 1000 |

`meta.json`에 코퍼스 버전, 기사 수, 본문 문자 길이 최소/평균/최대, 바이트 길이 및 저장 크기 평균, 실행 커밋·선택 질의·벡터 후보 풀, PostgreSQL 버전·shared_buffers·work_mem·JIT 설정을 저장한다. `search-bench-v2.example`으로 코퍼스를 구분하며 짧은 본문의 기존 DB나 불완전한 데이터는 자동 삭제/재사용하지 않고 중단한다.

### 무엇을 측정하는가

1. 실제 `Articles::Search.index_html` API 조합 경로: SQL 캐시를 끄고 3회 예열, 임베딩 캐시 적중·미적중 각각 `SAMPLES`회(기본 20)로 p50·p95(ms)를 기록한다. 같은 질의 반복의 전체 건수, 순서가 있는 페이지 ID, SQL 수, 임베딩 호출 수가 일치해야 한다. 임베딩은 로컬 대역이며 네트워크 호출은 하지 않는다.
2. `EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)`: 실제 API의 후보/목록/COUNT/벡터 계획 원본을 저장하고 실행 시간과 버퍼를 요약한다. 계획을 강제하지 않는다.

산출물은 `tmp/search-benchmark/`의 `meta.json`, 질의별 JSON과 원본 계획이다. `hit`, `miss`는 모두 [p50, p95] 순서다. 원본 계획은 1회 실행이며 그 시간이 반복 p95라는 뜻은 아니다.

### 재현


전용 **로컬** 빈 테스트 DB(`ra_news_search_bench_test`)만 사용한다. 스크립트는 Rails test 환경, 명시적인 `TEST_DATABASE_URL`, 루프백 호스트와 전용 DB 이름을 검사한다. `hostaddr`·`service` 연결 옵션과 `PGHOSTADDR`·`PGSERVICE` 환경 변수는 허용하지 않으며, 실제 서버 주소와 DB 이름도 재확인한다. Rails 부팅과 schema load는 스크립트 검사 이전에 실행될 수 있으므로 아래처럼 URL을 명시하고 `DATABASE_URL`과 libpq 주소·서비스 재정의 환경 변수를 제거한다. `db:schema:load:primary`는 파괴적인 작업이므로 이미 데이터가 있는 DB에서는 실행하지 않는다.

```sh
TEST_DATABASE_URL="postgres://localhost:5432/ra_news_search_bench_test"
case "$TEST_DATABASE_URL" in
  postgres://localhost:5432/ra_news_search_bench_test) ;;
  *) echo "로컬 전용 DB만 허용합니다" >&2; exit 1 ;;
esac

unset PGHOSTADDR PGSERVICE

# 최초 1회, 새 전용 DB에서만 실행
env -u DATABASE_URL RAILS_ENV=test TEST_DATABASE_URL="$TEST_DATABASE_URL" bin/rails db:create:primary db:schema:load:primary
env -u DATABASE_URL RAILS_ENV=test TEST_DATABASE_URL="$TEST_DATABASE_URL" SAMPLES=40 bin/rails runner script/article_search_benchmark.rb
```

일부 질의만 재려면 `BENCH_CASES=kamal,rspec,natural`을 지정한다. 이전 실행의 파일과 섞이지 않도록 `tmp/search-benchmark/`가 이미 있으면 실행을 중단한다. 기존 결과를 다른 경로에 보관하고 다시 실행한다. 아래 비교 명령은 양쪽 모두 전체 케이스를 실행한 결과를 가정한다. `SAMPLES=1`은 동작 확인용이며 성능 비교에는 20~40회 이상을 사용한다. 이전 버전의 다단어 질의는 수 분 이상 걸릴 수 있다. ParadeDB 전환 전후를 같은 긴 문서 코퍼스와 13개 질의로 비교하려면 전환 직전 커밋의 코드와 스키마를 사용한다.

```sh
git worktree add --detach ../search-before 5c404510e4666323d76f12d1f6d0ad1011e42e77

# 현재 측정을 마친 전용 벤치마크 DB만 정리한다. 현재 결과 JSON은 그대로 둔다.
env -u DATABASE_URL RAILS_ENV=test TEST_DATABASE_URL="$TEST_DATABASE_URL" bin/rails db:drop:primary
(cd ../search-before && env -u DATABASE_URL RAILS_ENV=test TEST_DATABASE_URL="$TEST_DATABASE_URL" bin/rails db:create:primary db:schema:load:primary)
(cd ../search-before && env -u DATABASE_URL RAILS_ENV=test TEST_DATABASE_URL="$TEST_DATABASE_URL" SAMPLES=40 bin/rails runner script/article_search_benchmark.rb)
```

이전 워크트리에는 그 버전의 의존성과 필요한 테스트용 환경 설정만 준비한다. ParadeDB 전환 이전 버전은 `pg_search_documents`를 읽으므로 그 버전의 스크립트로 시딩하고 측정한다. 코퍼스는 같다. 동일 스키마인 순수 성능 변경은 같은 전용 DB를 재사용해도 된다. #1371 전후는 검색 정책 자체가 달라졌기 때문에 결과 건수·순위가 달라질 수 있다. 동작을 보존하는 성능 패치에서는 건수와 순위도 일치해야 한다.

```sh
ruby -rjson -e '
  %w[common rare tech multi japanese empty deep outside kamal rspec claude hotwire natural].each do |c|
    b = JSON.parse(File.read("../search-before/tmp/search-benchmark/#{c}.json"))
    a = JSON.parse(File.read("tmp/search-benchmark/#{c}.json"))
    same = b.values_at("count", "ids") == a.values_at("count", "ids")
    puts "#{c}: count=#{b["count"]}->#{a["count"]} same_results=#{same} hit=#{b["hit"]}->#{a["hit"]} miss=#{b["miss"]}->#{a["miss"]}"
  end
'
```

`natural.json`의 API p95와 계획을 먼저 확인한다. 운영과 동일한 7.1초가 나오는지를 고정 시간 기준의 통과 조건으로 삼지는 않는다. 합성 문서의 어휘·압축률·필드 구성, DB 하드웨어·동시성·JIT 유무, 테스트 벡터 후보 풀(10), 작성자/사이트 선로딩이 운영과 다르므로 변경 전/후 상대 비교 및 계획 증거로 사용한다. 특히 #1371에서는 JIT와 여러 단어의 LIKE가 함께 영향을 줬고, 이후 커밋은 검색 정책과 인덱스도 달라졌다. 운영 DB나 운영 임베딩을 사용할 이유가 없다.

비교를 마치면 보관할 이전 결과를 `../search-before/tmp/search-benchmark/`에서 복사한 뒤, 위에서 확인한 로컬 전용 DB와 임시 워크트리를 정리한다.

```sh
env -u DATABASE_URL RAILS_ENV=test TEST_DATABASE_URL="$TEST_DATABASE_URL" bin/rails db:drop:primary
git worktree remove ../search-before
```

검증은 별도 PostgreSQL 테스트 DB에서 `bin/rails test test/lib/article_search_benchmark_test.rb test/functions/articles/search_quality_test.rb test/functions/articles/tiered_search_test.rb`로 실행한다. 벤치마크 DB와 동시에 다른 테스트 또는 데이터 변경을 실행하지 않는다.

## ParadeDB BM25 전환 비교 (2026-12-22)

위 긴 문서 코퍼스에서 전환 전(`e7cd5dbf`)과 후를 같은 DB로 쟀다. PostgreSQL 18.7 컨테이너(`shared_buffers 128MB`, `work_mem 4MB`), `SAMPLES=5`라 방향만 본다. 각 칸은 전환 전 → 후(ms)다. 컨테이너 주소가 루프백이 아니어서, 전용 DB 확인을 대신하는 별도 실행기로 스크립트를 불렀다.

| 라벨 | 건수 | 적중 p50 | 목록 쿼리 실행 |
|---|---:|---:|---:|
| `common` | 1508 | 44.5→49.78 | 15.7→13.1 |
| `rare` | 16 | 25.49→35.79 | 5.8→6.3 |
| `tech` | 609 | 28.56→56.51 | 12.5→15.9 |
| `multi` | 909 | 76.13→116.1 | 53.9→37.7 |
| `japanese` | 210 | 48.17→36.06 | 26.3→9.1 |
| `empty` | 0 | 33.21→45.56 | 3.6→4.3 |
| `deep` | 1508 | 36.63→42.99 | 16.6→12.3 |
| `outside` | 1508 | 53.63→67.64 | 16.8→12.3 |
| `kamal` | 310 | 24.82→29.26 | 7.7→8.0 |
| `rspec` | 609 | 27.82→40.92 | 10.7→8.9 |
| `claude` | 866 | 97.41→73.22 | 75.5→30.3 |
| `hotwire` | 675 | 44.03→64.8 | 23.3→20.6 |
| `natural` | 295 | 104.46→164.47 | 76.9→60.1 |

- 목록 쿼리의 실행 시간은 13개 중 9개에서 줄었고, 나머지 4개(`rare`·`tech`·`empty`·`kamal`)는 0.3~3.4ms 늘었다.
- 전체 응답은 `japanese`·`claude`에서 줄고 나머지 11개에서 5~60ms 늘었다. 검색 조건 연산자(단어 × 별칭 × 필드)마다 계획 수립 비용이 약 0.7ms 든다. `natural`은 조건 60개에 계획 수립만 51ms였다.
- 조건을 `paradedb.boolean` 하나로 묶으면 조건 24개의 계획 수립이 17ms에서 2ms로 줄고 결과와 점수 합은 같았다. `rails-paradedb`가 제공하지 않는 구형 함수라 쓰지 않았다. 운영 측정에서 느리면 다시 검토한다.
