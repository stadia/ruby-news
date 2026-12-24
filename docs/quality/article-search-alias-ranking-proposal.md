# 별칭 개념의 빈도·필드 길이 보정 검토 (#1425 후속)

상태: **미채택(2026-12-24 검토 결과)**. 아래 수식과 구현 계획은 검토 이력으로만 보존한다. 채점 구현·운영 적용 없음.
기준: main ca21ad06f718eba4aff2a488513482303a8889f0 (2026-12-23), #1425 (50f3c206), #1426 (7cfc6f23).
참고: docs/quality/article-search-production-eval.md, app/functions/articles/SPEC.md.

## 검토 결과 및 결정 (2026-12-24)

[PR #1434 검토 코멘트](https://github.com/stadia/ruby-news/pull/1434#issuecomment-8015520000)의 head `c5e9a8e5` 대상 읽기 전용 운영 DB 측정을 반영한다. 아래 수치는 리뷰어 측정이며 이번 문서 수정에서 재실행하지 않았다.

| 항목 | 리뷰 결과 | 판단 |
|---|---|---|
| PostgreSQL 18 출시 글 | 당시 50위(#1425), 검토 시점 41위 → D 적용 후 41위 | 앞의 40건은 더 높은 score, 출시 글은 자기 묶음 첫 번째. 동점 보정으로는 문제를 해결하지 못한다. |
| 태그 가중치 | 선두 31건은 모든 필드(21) + 태그(3) = 24, 출시 글은 `postgresql_18` 태그라 PostgreSQL 개념 태그에 포함되지 않아 21 | 버전 태그를 기본 개념 증거로 인정할지는 별도 정책 검토. 특정 기사를 올리는 예외를 만들지 않는다. |
| 같은 가중치의 float score | 18×IDF + 3×IDF와 21×IDF가 다른 묶음으로 관측됨 | 부동소수점 합산 순서 차이는 리뷰의 추정이다. 정수 가중치를 먼저 더하는 보정을 검토하더라도 출시 글의 최고 예상 순위는 33위. |
| 질의 시점 토큰화 | PostgreSQL 937건: 29.1초, Active Record 1,074건: 24.0초(각 1회, 전자는 동시 측정) | 당시 첫 페이지 p95 260~320ms와 자릿수가 다르다. 요청마다 문서를 재분석하는 접근은 폐기. 일치 필드만 분석한 정확한 비용은 미측정. |
| 다른 품질 회귀 | JavaScript는 `js` prox_not 때문에 제외됨. PostgreSQL 상위 10개 중 5개가 달라졌으나 관련도 라벨 없음 | 순위 변경 ≠ 품질 개선. 구현보다 라벨이 먼저다. |
| 값싼 대안 | 표기별 기존 BM25 MAX 동점 사용: warm 7~30ms, 첫 실행 51~104ms. 출시 글 41→42위, Ruby 4.0.6 Release 4→43위 | 미채택. |

**결정:** 아래 동점 보정안을 구현하지 않는다. 합성 50건 사례는 오직 한 점수 동점 그룹에서 다른 순위를 만드는 예이며 운영의 여러 score 묶음을 재현하지 않는다. 최초 RED 사양 6개는 CI에서 5개 실패, 가중치 경계 1개 통과(리뷰 보고, 전체 2,168건)였으며, 미채택안의 테스트를 main에 넣지 않도록 PR 변경분에서 원복한다. 기존 main 테스트는 제거하지 않는다. 당시 `scan_ruby` 실패는 리뷰에 따르면 이 PR이 아닌 bootsnap 보안 권고 때문이다.

후속: 관련도 라벨 및 버전 태그 정책을 먼저 검토하고, 색인 시점의 빈도·길이 보존 대안은 [canonical 색인 제안](article-search-index-canonicalization-proposal.md)에서 독립적으로 실험한다. 기존 검색 로직 변경이나 새 운영 측정은 이 문서에 포함하지 않는다.


## 관찰

#1425의 58개 질의 비교에서 제목 적중 합계 280→289, 첫 페이지 p95 275.7→257.9ms, 새 0건 전환 0건이었다. PostgreSQL 18 출시 글은 PostgreSQL 질의에서 7→50위로 내려갔으나 상위 10개 제목 적중은 10으로 같았다. 자바스크립트 제목 적중은 10→9였다. 당시 말뭉치는 측정 중 6,840→6,841건으로 변했다. 출시 글의 실제 필드별 점수·최근접 순위·문서 길이를 다시 읽은 것은 아니므로 하락의 정확한 원인 비율 또는 회복 순위는 확정할 수 없다.

코드에서 확인한 기전:

- KeywordSearch.flat_score?는 별칭 배열의 크기가 2 이상이거나 버전이면 참이다.
- sources는 별칭마다 기존 필드 가중치를 상수 점수로 계산하고, Searchable의 concept_hits는 기사·개념별 MAX(score), BOOL_OR(tagged)를 취한다. 따라서 다른 표기를 함께 썼다고 합산하지 않는다.
- tier_hits는 그 점수에 호출자 범위의 개념 IDF ln(N/df)를 곱한다. df는 표기·태그가 겹쳐도 기사당 한 건이다.
- 단일 별칭 질의에서 동일한 최고 표기의 필드 일치 합·태그 유무인 기사는 반복 빈도와 필드 길이와 무관하게 같은 score를 받는다. 그다음은 벡터 최근접, 발행일, ID다.
- #1426의 KoreanEndings 분리 및 말뭉치 기반 조사 판별은 이 점수 계산을 변경하지 않는다.

단순히 flat_score?에서 names.many?를 빼는 것은 #1425의 희귀 표기 IDF 문제와 같은 기사 안의 여러 표기 합산을 되살린다. alias별 BM25 점수에 개념 IDF를 한 번 더 곱하는 것도 원래 IDF를 제거하지 않는다.

## 대안

| 방법 | 별칭 IDF 제거 | 빈도·길이 | 기존 정책 영향/비용 |
|---|---|---|---|
| 원래 BM25 / 표기별 BM25 IDF × 개념 IDF | 실제 인덱스 IDF를 정확히 알면 가능 | native 유지 | 필드·토큰별 원래 IDF 필요; 단순 ln(N/df)로 나누면 스코프·인덱스 통계·phrase/regex 차이 때문에 부정확 |
| 같은 개념 토큰으로 색인(Canonical alias) | 가능 | native 유지 | 별칭 확장 경계 설계, 필드 추가·재색인 필요; Node.js/JS·태그 등 기존 후보 계약 독립 유지 |
| 기존 점수 + 별도 IDF 없는 제한된 빈도/길이 순위키 | 가능 | BM25의 TF 포화·길이 보정 부분 적용 | 기존 점수와 단계 불변; 토큰 통계 추출 비용을 검증해야 함. 최초 검토 대상이었으나 위 실측으로 미채택 |

공식 SQL 함수 레퍼런스(https://www.paradedb.com/docs/reference/sql-functions)는 pdb.score를 노출하지만 해당 값에서 IDF만 제거하는 안정적인 API를 이 검토에서 확인하지 못했다. 운영 평가 문서의 pg_search 0.28.3과 실제 설치 버전에 맞는 인터페이스를 별도로 확인해야 한다. 단순한 결과 집합 count로 인덱스 내부의 term IDF를 역산했다고 가정하지 않는다.

## 최초 검토안(미채택): 기존 score는 유지하고 단일 별칭 개념에서 동점만 해소

첫 단계는 일반 phrase 매칭만 쓰는 단일 별칭 개념(예: PostgreSQL, Ruby, Rails, Active Record)을 대상으로 한다. 버전, 비별칭, 다중 개념, 명시 구문 및 AI 도구용 full_text_search_for는 2차 점수를 사용하지 않는다. CODE_NAME, CJK 또는 JS의 prox_not 등 특수 경로에 걸리는 표기가 하나라도 있는 별칭 그룹은 그룹 전체를 첫 단계에서 제외한다. 이렇게 Node.js·JavaScript 등의 검색 계약을 지키되, 그 그룹의 빈도/길이 개선은 별도 후속 작업으로 남긴다.

후보는 항상 기존 인덱스 검색 결과로 결정한다. 토큰 분석은 이미 일치한 (article, concept, alias, field)에 대한 점수 보조 자료일 뿐이며 새 후보나 tier를 만들지 않는다. 문구별 정확한 일치 범위의 반복 개수 tf를 사용하며, 일반 phrase에서 원 데이터와 검색어를 동일한 pdb.lindera('korean', 'stemmer=english') 토크나이저로 분석한다. 문구가 여러 토큰이면 이어진 토큰열의 일치 시작 위치를 센다. 문자열 부분 일치·공백 split·정규식 카운트로 대체하지 않는다. title, title_ko, title_ja, search_key_text, search_detail_text, body는 기존 필드 정의를 그대로 사용한다.

정의(모든 상수는 실험 출발점, 운영 최적값 아님):

    B_a = sum(w_f for matched fields of alias a)
    F(tf, L, A) = tf / (tf + 1.2 * (0.25 + 0.75 * L / max(A, 1)))
    D_a = sum(w_f * F(tf_af, L_f, A_f)) / B_a
    B = max_a B_a                    # 기존 MAX(flat field score)
    D = max(D_a where B_a = B)       # 기존 최고 표기 중 가장 강한 밀도만
    tie_score = B + (tagged ? TAG_WEIGHT : 0) + 0.25 * D

tf=0/일치 필드 없음은 F=0이며 B=0이면 D=0이다. L_f는 해당 필드의 색인 토큰 수, A_f는 같은 필드의 공통 평균 길이(표기마다 별도 평균을 쓰지 않음)이다. BM25의 (k1+1)은 순서에 영향이 없는 상수이므로 생략해 F를 [0,1)로 제한했다. D는 가중 평균이어서 [0,1)이며 0.25 보정이 정수인 기본 필드/태그 가중치 차이를 역전시키지 않는다. 같은 문서에서 별칭별 TF를 더하거나 원래 표기 IDF를 다시 곱하지 않는다.

정렬 변경은 다음과 같다.

    tier DESC
    기존 search_hits.score DESC NULLS LAST (tier > 0)
    CASE WHEN tier > 0 THEN alias_tie_score END DESC NULLS LAST
    기존 의미 전용 거리 / 키워드 벡터 최근접 순위
    기존 published_at DESC NULLS LAST, id DESC

일반 질의에는 alias_tie_score를 NULL로 유지한다. 단일 별칭의 df=N이면 기존 score는 0이지만 tie_score는 기본 B와 태그 가중치, 빈도 보정을 유지한다. 이는 기존 벡터·발행일 동점 해소보다 필드 증거를 우선하는 의도적인 변경(후보/단계/IDF 자격 정책은 변경하지 않음)이다. 태그만 맞은 경우 B=D=0이다. concept=0의 전체 태그·제목 구문 점수 및 기존 score는 건드리지 않는다. 의미 전용 tier에는 이 값을 사용하지 않는다.

예를 들어 같은 길이의 필드에서 tf=1인 흔한 표기와 드문 표기의 F는 동일하다. 평균 길이의 필드라면 tf 1, 4, 8의 F는 각각 0.4545, 0.7692, 0.8696이다. 한 번만 맞은 글에서는 짧은 필드가 긴 필드보다 높다. MAX를 사용하므로 같은 필드의 "PostgreSQL Postgres"는 "PostgreSQL PostgreSQL"의 tf=2로 취급하지 않는다.

### 최초 구현·성능 검증 계획(실행하지 않음)

1. RED 계약 테스트를 먼저 실행한다. 기존 TieredSearchTest의 실제 Article fixture·REINDEX·트랜잭션을 재사용한다.
2. KeywordSearch.sources/기존 concept_hits/기존 concept_idf의 결과와 tier_hits.score를 그대로 유지한다. 별도 랭킹 CTE에서 필요한 기존 필드별 일치 정보만 얻고, alias별 B/D를 묶은 뒤 기사마다 한 행으로 LEFT JOIN한다. 다른 검색 경로에 추가 조인이나 토큰 분석을 넣지 않는다. 매칭 필드의 exact span을 추출할 수 있는 인덱스 API가 있는지 먼저 검증한다. 단순 pdb.score 재사용, 전체 텍스트 ILIKE, 앱으로 본문 전체 로딩을 피한다.
3. SQL로 빠르게 실험할 경우 일치 후보 필드에만 위 토크나이저를 사용하고 (article_id, field)당 한 번만 분석한다. 초기 실험의 A_f는 ‘해당 필드가 일치한 모든 별칭의 중복 없는 후보 기사’의 평균으로 삼을 수 있다(전 색인 평균이 아니므로 native BM25와 일치하지 않는 근사). 최종 적용에는 호출자 스코프·필드별 평균 토큰 길이 통계 또는 검증된 인덱스 통계 사용을 비교한다. 요청마다 전체 문서를 재토큰화하지 않는다.
4. 기존 점수와 단계에 의한 동점 그룹만 대상으로 비용을 줄이되 그룹 전체를 포함한다. 현 페이지/상위 K개만 재정렬하면 50위의 글을 올릴 수 없고 페이지 간 누락·중복이 생긴다. COUNT만 필요하면 보조 점수 계산을 하지 않도록 별도 실행계획을 확인한다(CTE materialization 여부 포함). 이를 위해 API/SPA/범위 밖 count의 결과 계약을 유지하는지 검사한다.
5. 이미 작성된 합성 50건 순위·길이·희귀 표기·병기·태그·IDF=0 테스트가 통과하고, #1425/#1426 기존 테스트와 동일한 후보 수·tier·기존 score·동점 정책(새 점수까지 동점일 때)을 확인한다. 특수 별칭의 전체 그룹에 대해서는 앞서 언급한 제한을 풀기 전에 기존 근접·regex 매칭의 실제 span 및 공통 길이 측정을 확인한다.
6. 기존 성능 벤치마크에서 약 2만 자 길이까지 합성 본문을 늘리고, 빈도 높은 Ruby/Rails 및 희귀 별칭 표기 분포에 대해 첫 페이지, 20페이지, 빈 페이지의 p50/p95, SQL 수, shared hit/read, temporary writes와 전체 후보 수를 비교한다. 성능 수용 한도는 동일 환경의 실제 측정으로 합의한다. 운영 데이터 없이 이 패치에는 성능 실측값을 추가하지 않는다.
7. 별도의 품질 평가 단계에서 같은 말뭉치·같은 임베딩 캐시로 기존 58개 질의를 비교한다. 제목 적중 289만으로 승인하지 말고 PostgreSQL 18 출시 글, Rails 8 출시 글 등 식별된 기사별 순위, MRR/nDCG@10(검토한 relevance label 기반), 후보 수·단계·0건 전환과 벡터 tie-break를 확인한다. 별칭 단일 질의에서 밀린 기사를 회복하는지 검토하되 특정 기사 또는 검색어를 하드코딩하지 않는다.

합성 테스트의 7위는 6개 고빈도·1개 중간빈도·43개 저빈도 후보라는 구성으로 만들어진 예측값이다. 운영에 존재하는 더 높은 score의 40건, 버전 태그 및 score 묶음 차이를 재현하지 않으므로 운영 회귀의 재현 테스트로 볼 수 없다.

## 최초 검증 방법(이력, 현재 구현 계획 아님)

PostgreSQL 18 및 프로젝트의 ra-pg/pg_search 구성, Ruby 4.0/번들 설치된 테스트 전용 환경에서:

    bin/rails test test/functions/articles/tiered_search_test.rb test/functions/articles/keyword_search_test.rb test/functions/articles/search_quality_test.rb
    bundle exec rspec
    bin/rails test
    bin/srb tc
    bin/packwerk check
    bundle exec rubocop
    bin/rake quality

최초 RED 사양은 실제 운영의 원인을 재현하지 못하며 리뷰 결과에 따라 미채택했다. 5개 실패, 1개 통과는 최초 head의 CI에 대한 리뷰 보고다. 이 문서 수정에서는 PostgreSQL/pg_search, 전체 테스트 및 품질 게이트를 재실행하지 않았고 기존 main 테스트를 유지한다. 구현 계획은 채택 전제로 재사용하지 않는다.

작성 검증: 최신 main에서 가져온 테스트 파일 기준으로 git apply --check 및 적용 후 git diff --check가 통과했다. 별도의 산술 모델에서 동일한 50건의 예측 순위 50→7, 길이 보정·TF 증가·필드/태그 우선순위 비교 조건을 확인했으나, 이는 PostgreSQL 실행 결과가 아니다. 작업 환경에 Ruby·PostgreSQL·ra-pg 실행 환경이 없고 저장소 전체 체크아웃에 실패해 Rails RED/GREEN, graphify update 및 품질 게이트 숫자는 확인할 수 없었다.
