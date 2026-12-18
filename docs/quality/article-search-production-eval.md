# 기사 검색 운영 데이터 비교

합성 데이터 기준선(`article-search-performance.md`, `article-search-baseline.md`)으로는 운영 문서 길이(평균 2만 자)와 어휘 분포에서 생기는 비용·순위 변화를 볼 수 없다. `script/article_search_production_eval.rb`는 운영 DB를 읽기 전용으로 열어 고정 질의(`script/article_search_production_eval.tsv`)의 결과를 버전별로 기록하고 비교한다.

## 안전 장치

- 측정에는 운영 복제본 또는 읽기 전용 DB 역할을 사용한다. 스크립트도 현재 세션에서 `default_transaction_read_only = on`을 확인한다. 혼잡 시간은 피하고, 재연결에도 읽기 전용·시간 제한이 적용되도록 `PGOPTIONS`를 설정한다.
- 질의 임베딩은 `tmp/search-eval/embeddings.json`에 캐시해 전후 버전이 같은 벡터를 쓴다. `READONLY_EMB=1`이면 캐시에 없는 질의에서 멈춰 Gemini를 호출하지 않는다.
- 결과 JSON·임베딩 캐시·운영 원문은 `tmp/` 아래에만 두고 커밋하지 않는다. 이 문서에는 집계값만 옮긴다.

## 재현

```sh
# development는 DATABASE_URL 전체를 그대로 사용한다.
# 실행 전에 읽기 전용 역할의 URL(끝에 /ra-news_production 포함)을 환경에 설정한다.
: "${DATABASE_URL:?읽기 전용 DB URL 필요}"
export DATABASE_URL RAILS_ENV=development
export PGOPTIONS='-c default_transaction_read_only=on -c statement_timeout=30000'
export EVAL_DIR="$PWD/tmp/search-eval"
SCRIPT="$PWD/script/article_search_production_eval.rb"

# 캐시 준비: 두 버전 모두 실행해 필요한 질의의 합집합을 채운다.
# 예: 063e4049는 rails -hotwire에도 임베딩을 요청하지만 현재 버전은 생략한다.
(cd ../before && MODE=run LABEL=warm-before READONLY_EMB=0 bin/rails runner "$SCRIPT")
MODE=run LABEL=warm-after READONLY_EMB=0 bin/rails runner "$SCRIPT"

# 측정은 같은 캐시를 쓰고 외부 임베딩 API를 호출하지 않는다.
(cd ../before && MODE=run LABEL=before READONLY_EMB=1 bin/rails runner "$SCRIPT")
MODE=run LABEL=after READONLY_EMB=1 bin/rails runner "$SCRIPT"
MODE=compare BEFORE=before AFTER=after bin/rails runner "$SCRIPT"
```

기록 항목은 건수, 상위 10 제목 적중(TSV의 표기가 제목에 있는 기사 수), 단계별 건수(전체·일부·의미), HNSW 최근접 10개의 최종 순위, 조회 시간(쿼리 캐시를 끄고 첫 페이지 15건과 전체 건수를 3회 조회한 중앙값)이다. 조회 시간은 버전 간 동일한 목록·건수 쿼리를 비교한 것으로, 최적화된 API의 단일 SQL 경로나 HTTP 응답 시간과는 다르다. 제목 적중은 측정 JSON에 저장하며 비교 시 DB를 다시 조회하지 않는다. 제목 적중 필드가 없는 이전 JSON은 재측정한다.

## 2026-12-18 측정 (공개 확정 기사 6,775건)

`063e4049`는 #1353 이전, `64aa2e51`은 #1354~#1360 반영 후, #1371은 영문·한글 본문 LIKE 제거와 JIT 끄기 후다.

| 지표 | `063e4049` | `64aa2e51` | #1371 |
|---|---:|---:|---:|
| 응답 p50 | 342ms | 1,271ms | 450ms |
| 응답 p95 | 1,276ms | 5,896ms | 2,512ms |
| 응답 최대 | 1,574ms | 9,004ms | 3,561ms |
| 상위 10 제목 적중 합계(34개 질의) | 220 | 191 | 191 |

| 질의 | `063e4049` ms | `64aa2e51` ms | #1371 ms | 건수 `64aa2e51` → #1371 |
|---|---:|---:|---:|---|
| Kamal | 289 | 2,069 | 76 | 270 → 264 |
| rspec | 315 | 3,031 | 152 | 1,234 → 594 |
| Ractor | 306 | 3,288 | 74 | 321 → 183 |
| MCP | 340 | 3,095 | 123 | 652 → 608 |
| Solid Queue | 353 | 4,159 | 276 | 1,370 → 1,171 |
| Hotwire Native | 292 | 5,430 | 472 | 2,312 → 1,741 |
| Claude Code | 369 | 3,941 | 1,090 | 5,141 → 4,749 |
| PostgreSQL | 325 | 958 | 131 | 911 → 911 |
| 레일즈 | 412 | 1,030 | 435 | 4,362 → 4,362 |
| 카말 | 184 | 1,106 | 74 | 3 → 3 |
| 액티브 레코드 | 270 | 2,143 | 118 | 418 → 418 |
| Rails 업그레이드 | 304 | 2,124 | 557 | 4,461 → 4,461 |
| Rails 대량 삭제 타임아웃 | 179 | 4,151 | 668 | 1,090 → 1,089 |
| Rails 앱을 AI 에이전트가 관리하게 하는 방법 | 340 | 9,004 | 3,390 | 3,495 → 3,237 |
| N+1 쿼리 | 321 | 4,505 | 3,561 | 903 → 902 |
| js | 368 | 2,518 | 1,777 | 1,629 → 1,629 |
| テスト | 1,497 | 1,343 | 1,307 | 2,163 → 2,163 |

감소분의 예로 `pe·rspec·tive`, `alter·native`, `abst·ractor`, `gua·rdrails`, `레·코드`, `큐·레이션` 같은 단어 내부 일치가 있었다. 감소분 전체가 오탐인지는 확인하지 않았다. 로컬 PostgreSQL 18의 `korean` 사전은 `Rails.logger`, `Time.current`, `rails8.1`을 각각 하나의 어휘소로 처리했다. 따라서 코드의 점 표기에만 등장하는 단어가 검색에서 빠질 수 있다. 운영 영향은 전후 결과 차집합을 표본 확인해야 한다.

### 원인별 비용 (#1371)

- 영문 본문 LIKE: pg_bigm 인덱스가 흔한 2글자 조각 때문에 후보를 거의 거르지 못해, 단어당 3천여 건의 2만 자 본문을 `lower()`로 다시 확인했다(1.0~1.5초).
- 한글 본문 LIKE: 단어당 0.35~0.6초, 별칭 그룹의 한글 표기 LIKE는 질의당 0.3~0.45초. 같은 그룹 전문 검색이 놓친 기사는 0~1건이었다.
- JIT: 다단어 질의의 비용 추정이 커 컴파일에만 2.5초를 썼다.

### 남은 비용

- 기존 `Java` 기술명 경로는 여전히 LIKE 후보에 경계 정규식을 적용한다. 이후 측정용 TSV에 `Java`와 `Rails8`을 추가했으며, 위의 56개 질의 결과에는 포함되지 않는다.
- 단일 개념의 불용어 판정 대상이 늘어 일반 질의에 DB 조회가 한 번 더 들어갈 수 있다. 운영 왕복 비용은 별도로 측정하지 않았다.
- 다단어 질의는 개념마다 일치 문서 수천 건에 필드 점수(요약 jsonb 정규식)를 계산한다. 점수를 상수로 바꾸면 자연어 질의가 4.5초에서 2.0초로 줄었다.
- `JS`·`자바스크립트`는 별칭 경계 정규식을 전문 검색 후보 전체 본문에 적용한다.
- 가나 질의(`テスト`, `ブラウザ`)는 #1353 이전과 같은 1.2~1.5초다.
