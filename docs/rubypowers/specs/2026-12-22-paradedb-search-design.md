# 기사 검색을 ParadeDB BM25로 전환

## 의도

`textsearch_ko`(mecab)와 `pg_bigm`에 기대는 기사 검색을 `pg_search`(ParadeDB) BM25로 옮긴다. mecab 의존을 없애고, 직접 만든 순위 SQL(IDF 집계, 필드 정규식 채점)을 엔진의 BM25 점수로 바꿔 검색 코드를 줄인다. 젬은 [`rails-paradedb`](https://github.com/paradedb/rails-paradedb)를 쓴다.

## 목표

- `articles`에 ParadeDB 인덱스 하나를 두고 검색 문서 테이블(`pg_search_documents`) 없이 검색한다.
- 제목 > 핵심 요약 > 상세 요약 > 본문 순의 필드 가중치를 준 BM25 점수로 정렬한다.
- 유지하는 동작
  - 단계 순서: 모든 개념 일치 → 일부 일치 → 의미 전용(벡터)
  - 한·영 별칭 그룹, 태그 일치 후보, 10단어 상한, 순수 기호 제외
  - `C`·`C++`·`C#`·`Java` 경계, 버전(`4.0`은 `4.0.10`과 맞고 `3.4.0`과는 맞지 않음)
  - 따옴표·`OR`·제외(`-`) 문법, 관리 화면과 AI 관련 기사 도구의 엄격한 AND 검색
  - 공개 범위(`kept.confirmed`)와 임베딩 장애 시 키워드 검색 유지

## 하지 않는 것

- 벡터 검색은 `halfvec(3072)` HNSW를 그대로 쓴다. ParadeDB 벡터 인덱스와 `pgvectorscale`은 도입하지 않는다.
- 패싯, 하이라이트, 오타 허용 검색은 넣지 않는다.

## 실패로 보는 경우

고정 평가 세트(`test/functions/articles/search_quality_test.rb`)의 정답이 빠지거나, 운영 질의 58개 평가(`script/article_search_production_eval.rb`)에서 상위 10 제목 적중 합계 또는 응답 시간 p95가 전환 전보다 나빠지면 전환하지 않는다.

## 검토한 방법

| 방법 | 판단 |
|---|---|
| 매칭만 교체하고 순위 규칙 유지 | 순위 변화는 작지만 복잡한 SQL과 문서 테이블이 남는다 |
| **BM25로 순위까지 교체** | **사용자가 선택(2026-12-22).** 희귀 단어 가중을 엔진이 맡는다. 순위가 바뀌므로 평가와 가중치 조정이 필요하다 |

## 제약과 확인한 사실

- 이미지 `ghcr.io/stadia/ra-pg:18`: PostgreSQL 18.7, `pg_search` 0.28.3. 젬 0.23.0은 `pg_search` 0.28.1 이상을 요구한다.
- `pdb.lindera(korean)`은 `4.0.10`을 `4 . 0 . 10`으로, `C++`를 `c ++`로 쪼갠다. 버전과 기술명은 정규식 토크나이저 별칭 필드로, 일본어 부분 일치는 2-gram 별칭 필드로 찾는다.
- 중첩 JSONB는 경로 없이 찾아지지 않는다. 요약은 `articles`의 평문 열(`search_key_text`, `search_detail_text`)로 색인한다.
- 앱 테이블은 `ra_news` 스키마에 있다. 커밋할 `schema.rb`는 `AGENTS.md` 절차의 새 DB 덤프여야 한다.
- 로컬 테스트 DB는 Apple `container`의 `ra-pg18-test`(5433)다. 로컬 개발 DB(PostgreSQL 15)에는 `pg_search`가 없다.
- k3s 배포는 마이그레이션을 자동으로 돌리지 않는다. 운영 DB에는 `shared_preload_libraries = 'pg_search'`가 먼저 필요하다.

## 배포 단위 (스택 PR)

1. 젬과 인덱스 추가. 검색 동작은 그대로다.
2. 검색 전환과 평가 결과 기록, `app/functions/articles/SPEC.md` 갱신.
3. `pg_search` 젬, `pg_search_documents`, 트리거, `textsearch_ko`·`pg_bigm` 제거와 과거 마이그레이션 정리, 이미지에서 mecab 제거. 2가 운영에서 안정된 뒤에 진행한다.

## 구현자에게 맡기는 것

필드별 가중치의 구체적인 값, 일부 일치의 최소 조건, 색인할 필드의 토크나이저 옵션. 모두 위 평가로 정한다.
