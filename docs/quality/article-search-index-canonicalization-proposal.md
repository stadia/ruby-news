# 색인 시점 별칭 정규화(Canonical Alias Index) 제안

상태: **관련도 라벨 선행 조건부 연구 제안**. 구현·스키마 변경·재색인·운영 적용 없음.
기준: main `ca21ad06f718eba4aff2a488513482303a8889f0`, #1425, #1426.
비교 대상: [별칭 개념의 빈도·필드 길이 보정 검토(미채택)](article-search-alias-ranking-proposal.md), #1434.
검토 근거: [#1434 리뷰(2026-12-24)](https://github.com/stadia/ruby-news/pull/1434#issuecomment-8015520000). 리뷰 대상은 최초 head `c5e9a8e5`이며, 이 canonical 제안은 리뷰 대상이 아니었다.

## 1. 문제와 목표

`Articles::SearchAliases::GROUPS`가 질의의 한·영 표기를 묶고, 현재 `KeywordSearch.sources`는 별칭별·필드별 검색 결과를 모아 `concept_hits`에서 최고 점수를 취한다. #1425 이후 별칭 개념은 원래 BM25 대신 필드 가중치 × 호출자 스코프의 개념 IDF를 쓴다. 희귀 표기의 높은 IDF 편향은 줄었지만 같은 필드에 맞은 기사의 반복 빈도와 필드 길이가 순위에서 사라졌다. 운영 평가에서 PostgreSQL 18 출시 글은 7위에서 50위로 내려갔다. 그러나 이후 리뷰에서 실제 현재 순위는 41위이며, 기존 점수보다 앞선 40건이 있어 동점 보정 후에도 41위라는 사실을 확인했다. 따라서 **이 사례의 순위 하락을 빈도·길이 결핍이 직접 일으켰다고 해석하지 않는다.**

### 새 측정이 바꾼 전제

- 출시 글이 뒤처진 직접 요인은 기본 개념 태그 증거 부족이었다. 앞의 31개 기사는 필드 가중치 21에 태그 3을 더한 24였지만 출시 글의 태그는 `postgresql_18`이었다. 동점 해소만으로는 이를 넘을 수 없다. 가중치 21의 점수 묶음 분리(부동소수점 추정)를 해결하더라도 보고된 최고 순위는 33위다. 기본 개념과 버전 태그의 관계는 검색 정책/사전과 별도 이슈로 평가한다.
- 운영 읽기 전용 평가에서 937건의 PostgreSQL 문서 6필드 토큰 분석은 29.1초, 1,074건의 Active Record는 24.0초였다(각 1회, PostgreSQL 동시 측정). 첫 페이지 p95 260~320ms와 비교하면 요청 시점 토큰화는 실용적이지 않다. canonical 설계는 이 비용을 **쓰기/색인 시점으로 이동**하기 위한 실험이다. 검색 속도·품질 향상은 아직 입증되지 않았다.
- 원래 BM25 MAX를 동점에 적용하는 저비용 대안도 출시 글 41→42위, Ruby 4.0.6 Release 4→43위였으므로 채택하지 않는다. 또한 JavaScript의 회귀는 특수 경로가 있어 초기 canonical 대상에서 제외될 수 있다.
- 리뷰에서 PostgreSQL 상위 10개 중 5개가 바뀌었지만 더 나은 결과인지 판단할 라벨이 없었다. **관련도 라벨 작성이 어떤 채점 구현보다 먼저다.** 라벨은 특정 출시 글을 반드시 특정 등수로 올리는 목표가 아니라 질의 의도별 관련도 및 다양한 결과의 적합성을 판단하는 기준이다.

이 제안의 목표는 **동일 개념을 색인하기 전에 하나의 토큰으로 치환하여 ParadeDB의 기본 BM25에 빈도, 문서 빈도, 필드 길이 계산을 맡기는 것**이다. 검색마다 별칭 표기별 BM25를 제거하거나 재계산하지 않고, 장기적으로 별칭별 쿼리 분기도 줄일 수 있는지 검증한다.

- 원문, 번역 제목, 요약, 본문, 태그, 임베딩은 변경하지 않는다.
- 기존 후보 집합, 전체·일부·의미 전용 단계, 기술명 경계, 명시적 문법, AI 도구 계약을 유지한다.
- 글이나 검색어별 보정값을 하드코딩하지 않는다. 관리하는 사전은 기술명 개념 및 그 표기 경계뿐이다.
- 후보/단계 동등성을 입증하기 전에는 canonical 색인을 기존 색인의 대체물로 사용하지 않는다.

## 2. 현재 구조와 변경 경계

| 현재 구성 | 정규화안의 처리 |
|---|---|
| `articles_search_idx`: title/title_ko/title_ja/search_key_text/search_detail_text/body, 각 Lindera·code·2-gram 필드 | 원본 전체 유지. 여섯 필드에 대응하는 canonical 투영을 추가하여 실험 |
| `SearchAliases.concepts`: 긴 표기 우선, 중복 개념 제거 | 질의의 개념 인식 자체는 유지하고 대상 개념을 안정적인 ID로 매핑 |
| `KeywordSearch.match_field`: 버전 regex, 기술명 segment, JS prox_not, 일본어 2-gram, 일반 phrase | 기존 경로가 정답 후보의 기준. 특수 경로는 동등성 입증 전 canonical 전환 제외 |
| `Searchable.tiered_search_for`: search_sources → concept_hits → concept_idf → search_hits | 기존 후보·concept·tagged·tier 자격 보존. 별도 score를 첫 단계에는 평가에만 사용 |
| `tag_hits` 및 concept=0(전체 질의 태그·제목 구문) | 원본 태그·제목 구문 경로 유지. canonical 점수에 같은 증거를 중복 합산하지 않음 |
| `full_text_search_for` 및 명시적 OR·제외·따옴표 질의 | 초기 및 비교 기간에는 모두 원래 색인 사용. AI 관련 기사 도구의 RRF/MMR·임베딩도 변경 없음 |

현재 `Article#search_summary_attributes`는 원본 요약 JSON 값의 경계(0x1F)를 유지해 두 평문 필드를 만든다. canonical 필드도 이 평문을 사용하며, JSON 키 또는 임의로 합친 전 필드의 길이를 색인하지 않는다.

## 3. canonical 토큰 설계

### 3.1. 개념 사전과 충돌 방지

기존 GROUPS를 단일 사전의 출발점으로 하되, 대표 표기 문자열 자체가 아니라 영속적 개념 ID를 부여한다. 대표 표기를 변경하더라도 ID는 유지하고 서로 다른 그룹이 한 표기/ID를 공유할 수 없도록 검사한다. 사전 버전은 명시적 버전 및 내용 해시로 기록한다. 아래는 **설명용 ID**이지 실제 SQL 또는 운영 사전 값이 아니다.

| 원문 표기(일부 예시) | 개념 ID |
|---|---|
| PostgreSQL, Postgres, 포스트그레스 | postgresql |
| Rails, 레일즈, 레일스, RoR | rails |
| Ruby, 루비 | ruby |
| Solid Cable, SolidCable | solid_cable |
| Active Record, ActiveRecord | active_record |
| Node.js, NodeJS, Node JS | nodejs |
| JavaScript, JS, 자바스크립트 | javascript |

기존 사전의 정규화 범위를 넘어 새로운 별칭을 자동 생성하지 않는다. 질의 토큰과 문서 토큰을 같은 규칙으로 해석하되, 별칭 인식과 후보 매칭에 현재 차이가 있는 경우(아래 3.3)는 명시적으로 모델링한다.

### 3.2. 별칭만 모은 목록이 아니라 전체 필드 토큰열

별칭만 추출한 열은 길이가 실제 문서의 길이를 나타내지 못한다. 따라서 각 원 필드의 일반 토큰열을 유지하면서 검증된 별칭 일치 span만 개념 토큰 하나로 바꾼다. 공백 토크나이저에 전달할 직렬화 예시는 다음과 같다. 일반 토큰은 W+UTF-8 hex, 개념 토큰은 C+ID의 hex 등 서로 겹칠 수 없는 두 공간으로 인코딩한다. 실제 토큰 형식은 대소문자 정규화와 길이, 특수 문자 보존 시험 후 확정한다.

    일반 토큰열(가독성용): [W:new, C:postgresql, W:release]
    입력: PostgreSQL release       → [C:postgresql, W:release]
    입력: Postgres release         → [C:postgresql, W:release]
    입력: PostgreSQL ... Postgres  → [C:postgresql, ..., C:postgresql]

원문에 우연히 C:postgresql과 같은 문자열이 있어도 일반 토큰 공간으로 인코딩되므로 개념 토큰을 위조할 수 없다. 버전·코드·일본어 부분 일치 등 원문 토큰 경계를 사용하는 경로에는 canonical 토큰을 주입하지 않는다.

- 일반 토큰 분석은 기존 기본 토크나이저(`pdb.lindera('korean', 'stemmer=english')`)를 기준으로 삼는다. PostgreSQL의 tokenizer cast를 text[]로 변환하는 방법은 공식 문서에 있으나 텍스트 오프셋/span과 기존 phrase 매칭의 정확한 대응은 확인되지 않았다. 실제 0.28.3에서 span 추출 가능성을 먼저 실험한다.
- span을 검증할 수 있다면 토큰 시작·종료 위치를 이용해 치환한다. 그렇지 않다면 원문 경계 인식 후 치환된 전체 필드를 토큰화하는 방안(예약 토큰 보존 시험 필요)을 대안으로 비교한다. `split(/\s+/)`·부분 문자열 치환 등으로 한국어 형태소 분석을 대체하지 않는다. 두 방법 모두 원 매칭과 동등성이 확인되지 않으면 해당 그룹은 전환하지 않는다.
- 필드별 완전한 토큰열의 BM25 term frequency/field length가 계산되도록 token frequency가 저장되는 모드로 색인한다. 원문의 구문 검색/하이라이트는 원래 색인을 사용한다. 초기 canonical 색인은 구문 검색을 담당하지 않는다.
- 서로 다른 번역 제목과 요약·본문은 분리하고 0x1F 구획 경계를 넘어 별칭을 인식하지 않는다. NULL과 빈 문자열은 구별해 기존 색인과 길이·DF 통계를 비교한다.
- 길이는 canonical 분석 이후의 토큰 수다. 다단어 명칭이 한 개념으로 줄어드는 길이 차이는 의도된 정규화 효과이며 실제 문서 글자 수와 일치한다고 주장하지 않는다.

### 3.3. 중복·경계 정책

자동 치환이 기존 후보를 새로 만들거나 없애는 것이 가장 큰 위험이다. 표기별 문서 매칭에서 `REDUNDANT_MATCH_NAMES`로 "ruby on rails"를 제외하는 기존 계약과, 질의에서 가장 긴 표기를 한 개념으로 읽는 계약은 서로 같지 않다.

- 동일 span을 여러 별칭 규칙이 인식하더라도 한 번만 처리한다. 허용된 긴 명칭을 먼저 소비하되 `Ruby on Rails` 같은 중첩은 원문에서 Ruby 개념도 맞을 수 있으므로 질의의 greedy 규칙을 그대로 문서 전체에 재사용하지 않는다. 충돌 시 기존 문서 매칭을 기준으로 두 독립 개념의 증거를 보존하거나 해당 **그룹 전체**를 기존 경로에 남긴다.
- 같은 개념의 다른 표기가 괄호 병기 또는 바로 인접하고 구분자가 공백·괄호만인 경우(예: PostgreSQL(Postgres), PostgreSQL Postgres)는 한 언급으로 보는 규칙을 실험한다. 같은 표기의 실제 반복이나 별도 문장에 있는 명칭은 각각 세어 TF를 보존한다. 애매한 병기를 무리하게 축약하지 않는다. 동일 표기의 연속 반복은 축약하지 않는다.
- 이 정책은 #1425의 표기별 MAX와 완전히 같지 않다. 비인접한 서로 다른 표기가 진짜 별개 언급이면 canonical TF가 함께 증가한다. 기존 MAX 계약 유지가 필수라면 canonical TF만으로는 이를 보장할 수 없다. 그룹 비활성화 또는 별도의 검증된 색인 기반 정책을 비교한다(폐기된 질의 시점 동점안은 사용하지 않는다). 병기·긴 필드 길이 감소 효과를 함께 측정하고 어느 정책을 채택할지 승인받는다.
- `Node JS` 안의 JS가 JavaScript가 되면 안 된다. `Node.js`, `nodejs`, 점·밑줄 세그먼트와 대소문자, C/C++/C#, Java/JavaScript, rspec/perspective 등 불일치 사례를 검증한다. 원래 CODE_NAME, CJK, prox_not에 걸린 표기가 하나라도 있는 그룹은 최초 실험에서 제외한다.
- 한국어 조사·어미가 붙은 표기(`레일즈의`, `포스트그레스에서`)의 처리 결과가 기존 문서 색인과 같은지 실제 analyzer로 검증한다. 말뭉치 통계·질의 맥락에 따라 어미를 버리는 `KoreanEndings.strip`을 문서의 모든 어절에 실행해서는 안 된다. 조사 판단은 고정 분석기/명시 규칙을 써야 재색인 결과가 결정적이다.
- 처음에는 후보 parity가 검증된 일반 phrase 그룹만 활성화한다. 실험 예시는 PostgreSQL처럼 중첩·특수 매칭이 비교적 적은 그룹이다. 다른 그룹은 개별 점수 조정을 하지 않고 같은 적격성 규칙으로 순차 검증한다.

## 4. 점수와 API 계약

개념 c에 대해 각 필드 f에서 canonical 토큰의 BM25를 얻으면 TF는 해당 필드의 canonical 토큰 출현 수, DF는 그 토큰이 그 필드에 존재하는 고유 색인 문서 수, 길이는 canonical 필드 토큰 수가 된다. 같은 개념을 다른 표기로 입력해도 동일한 토큰을 질의하므로 표기별 DF 편향을 제거할 수 있다. ParadeDB의 BM25 계산은 엔진에게 맡긴다. 예를 들어 두 글의 canonical 토큰열이 동일하면 표기가 희귀하다는 이유만으로 점수가 달라져서는 안 된다.

    canonical_score(a, c) = Σ_f weight(f) × BM25_f(canonical_token(c), a)

기존 title/title_ko/title_ja=5, search_key_text=3, search_detail_text=2, body=1에서 시작한다. 같은 문서·개념·필드는 한 번만 채점한다. 실제 쿼리에서 여러 필드의 boost 합과 `pdb.score`의 값이 이 계약에 맞는지는 단일 필드/복수 필드 고정 fixture에서 확인한다. score를 원본 별칭 BM25와 더하지 않는다.

중요한 차이: native BM25의 DF와 평균 길이는 색인 통계에 기반한다. 현재 일부 일치 자격을 정하는 `concept_idf = ln(N/df)`의 N/df는 호출자 범위와 태그를 포함한 고유 기사 수다. 둘은 동일하지 않다. canonical BM25에 기존 개념 IDF를 다시 곱하지 않고 별칭 토큰의 native IDF를 일부 일치 자격에 사용하는 것도 금지한다.

### 단계별 전환

0. **관련도 라벨 선행**: 별칭 단독 질의와 출시·기술명·일반 질의에서 원래 결과와 대안의 상위 후보를 섞어 출처/순위를 가리고 평가한다. 질의 의도별 관련도를 사전에 정의하고 같은 문서는 한 번 평가한다. 기존 58개 질의의 제목 적중보다 라벨 기반 품질을 채택 기준으로 삼는다. 출시 글만을 정답으로 고정하지 않는다. 버전 태그의 상위 개념 인정은 독립 정책 실험으로 분리한다.
1. **Shadow**: 기존 `search_sources` 및 `concept_hits`가 후보를 결정한다. 새 문서 색인은 기사·개념별 점수를 따로 산출해 점수 분포와 기존 후보의 필드별 canonical 적중 여부를 기록한다. canonical만 맞은/못 맞은 기사와 그 이유를 함께 조사하고 응답에는 반영하지 않는다.
2. **동점 대조군(선택적 오프라인 실험만)**: 기존 score·tier를 보존하는 canonical BM25 동점 보정을 라벨 기반으로 비교할 수 있다. 동일 정수 가중치가 float 합산 때문에 다른 score를 갖는지 우선 조사하고, 산술 정책 변경은 독립적으로 검증한다. 이 대조군은 태그 점수 차이를 해결하지 못하며 출시 글 회복을 보장하지 않는다. 품질 이득이 입증되지 않으면 구현/배포하지 않는다. 후보 점수가 누락된 경우 비교 가능하다고 간주해 다른 점수와 섞지 않고 해당 그룹 전체를 비활성화한다.
3. **native BM25 1차 점수 실험(핵심 비교안)**: #1425의 `flat_score?`에서 검증된 canonical 그룹만 native 채점으로 분리한다. 다중 개념에서 native 점수와 기존 비별칭 BM25, 버전의 flat 점수, 태그 점수 및 concept=0 증거가 합산될 때 스케일이 바뀔 수 있다. 제목/요약/본문·태그 우선순위를 유지하는지 검증한 뒤 적용한다. 단순 가중치만으로 기존 우선순위가 자동으로 보장되지는 않는다. 실패하면 원래 정책을 유지하거나 독립적으로 검증·승인된 순위 정책을 선택한다. 동점안으로 자동 전환하지 않는다.
4. **후보 전환 검토**: 동일 스냅샷에서 기사·필드별 match parity가 입증된 그룹은 `KeywordSearch.sources`의 별칭별 UNION을 개념별 canonical 색인 조회로 대체할 수 있다. 태그·구문·비별칭·버전 등의 후보 원본과 `concept_hits`의 고유 개념 수, `concept_idf`, tier는 그대로 유지한다. 명시 문법·AI 전문 검색은 별도 후속 검토 사항이다.

동점 계산은 페이지 내부에 한정하지 않는다. 전체 후보의 정렬이 안정적이어야 페이지 사이 중복·누락이 없다. API의 `COUNT(*) OVER()` 및 범위 밖 count에서 불필요한 canonical score/조인이 실행되지 않는지 별도로 측정한다. 질의마다 긴 필드 전체를 다시 분석하는 구현은 제안하지 않는다.

## 5. 저장·색인 구조 비교

| 대안 | 장점 | 위험/비용 |
|---|---|---|
| articles에 canonical 평문 6개를 추가하고 기존 BM25 색인에 함께 색인 | 모델/쿼리 연결이 단순하고 원본 행과 DB 트랜잭션을 공유 | 기존 인덱스 교체/재구축 필요, 긴 본문 중복·TOAST 증가, 쓰기/롤백 부담 |
| 별도 기사 canonical 투영 테이블 + 전용 BM25 색인 | 기존 articles_search_idx와 독립적으로 A/B 비교·비활성화·재빌드 가능, 영향을 격리 | 조인, 데이터 중복, 동기화/백필/정합성 책임 추가 |
| PostgreSQL 표현식 또는 저장 생성 열 | 하나의 DB 정의에서 자동 동기화 가능, Ruby 콜백 우회 위험 감소 | 다국어 span과 사전 로직의 SQL 구현·테스트 부담. immutable 함수 및 버전 변경 시 재생성/재색인 필요 |
| 사전 기반 query-time synonym expansion | 원본 색인 그대로, 별칭 추가 비용이 낮음 | 원래 표기 토큰의 DF가 통합된다고 단정할 수 없어 이 문제의 근본 해법으로 보기 어려움 |

**추천:** 우선 테스트용 복제 DB에서 별도 투영 테이블로 원본과 완전히 같은 기사 집합을 구축한다. 이것은 운영에 새 테이블을 바로 도입하자는 뜻이 아니다. 실험 결과를 바탕으로 별도 투영 유지 또는 articles 필드 통합을 다시 결정한다. 같은 테이블의 복수 ParadeDB 색인/새 인덱스 동시 구축이 0.28.3에서 가능한지 가정하지 않는다.

논리 구조(스키마 초안):

    article_search_canonical_documents
      article_id               기사 PK와 같은 타입, PK/FK
      dictionary_version       불변 버전 ID
      source_digest            원문 6개 필드·NULL·경계가 반영된 결정적 digest
      title_tokens
      title_ko_tokens
      title_ja_tokens
      search_key_tokens
      search_detail_tokens
      body_tokens

    canonical BM25 index(article_id, 6개 토큰열 필드)

기사당 한 행, 원문의 유지·삭제 상태는 기존 Article 스코프에서 판단한다. 색인 통계 비교를 위해 실험에서는 미확정·soft-delete 행도 기존 articles 색인과 동일한 corpus에 포함하되 후보에서는 원래대로 제외한다. hard-delete 시 투영도 제거한다. 전용 쿼리는 canonical 색인에서 match/score를 얻고 article_id로 원래 조회 범위에 조인한다. BM25 점수를 원본 기사에 대한 `pdb.score(articles)`로 읽지 않는다.

## 6. 쓰기·동기화·사전 버전 변경

이 단계가 구현 비용의 핵심이다. `Article#assign_search_summary_texts`와 `Articles::PlaceholderLinks.repair_all`(콜백을 생략하고 `update_columns`로 요약 원본/평문을 함께 갱신)을 확인했다. 기존 벤치마크에는 SQL INSERT도 있다. 단순 Article after_commit 콜백만 추가하면 직접 SQL/일괄 수정이나 일시적인 누락을 막지 못한다.

- 순수 변환 모듈 후보(`Articles::CanonicalSearchProjection`)는 결정적 입력(여섯 필드, 고정 사전 버전, 고정 analyzer 계약)을 받아 불변 투영 값만 만든다. DB 접근이 필요한 analyzer/저장은 별도 경계에 둔다. DB 함수 표현식, 저장 생성 열과 애플리케이션 내 변환을 비교해 **하나의 정규화 정의**를 선택한다. 동등성을 보장할 수 없는 Ruby/SQL 이중 구현을 피한다.
- 실험은 정지된 복제본에서 projection을 전량 생성하므로 운영 쓰기 경로 변경이 없다. 실제 서비스로 채택할 때는 새 기사, 원문+번역·AI 요약 갱신, 관리/정정, `update_columns`·bulk·직접 SQL·백필 경로를 전수 조사한다. 투영 동기화는 동일 DB 트랜잭션을 목표로 한다. 원문 실패 시 투영도 롤백하고, 투영 쓰기 실패 시 원문만 갱신하는 경로를 허용하지 않는다. 비동기 shadow 방식을 선택한다면 전환 전 원문 digest가 일치하는지 검사하며 오래된 점수는 제공하지 않는다.
- 백필은 작은 배치로 원문 최신값을 잠금 후 다시 읽거나 조건부 upsert하여 최신 수정의 투영을 덮어쓰지 않게 한다. 재시도해도 동일 투영 결과가 나와야 한다. 생성·수정·삭제와 백필 경합을 테스트한다. 동일 입력이면 불필요한 쓰기/재색인을 생략한다.
- 버전, 행수, 중복 article_id, source_digest 불일치, 누락·고아 행, index valid/ready를 확인한다. 사전 변경 시 새 버전 투영 및 새 색인을 빌드/검증하고 준비 완료된 단일 세대를 선택한다. 기존 버전의 함수를 in-place 수정하는 식으로 색인 통계를 혼합하지 않는다.
- 전환 실패 또는 기준 초과 시 기존 원본 검색으로 되돌린다. shadow/기존 색인은 검증 기간에 삭제하지 않는다. 실서비스 DDL, 동시 색인 생성/잠금, 롤백의 구체 명령은 PostgreSQL 18/ra-pg/pg_search 0.28.3 복제본에서 확인하고 별도 승인받는다. 도입 마이그레이션 및 fresh schema dump는 AGENTS.md 계약을 따른다.

## 7. 검증 계획과 완료 기준

### 계약 테스트

- tokenizer probe: 동일 개념·동일 길이·TF의 표기들이 동일한 canonical 토큰/점수인지, reserved token 위조가 불가능한지 확인한다. 비별칭 토큰·필드 길이, NULL/경계, 여러 표기 및 대소문자 조사도 포함한다.
- 최초 #1434의 합성 순위 50건을 운영 회귀의 재현으로 취급하지 않는다. 필요하면 이전 사양의 반복 TF, 짧은/긴 필드, 희귀 표기 동등성, 병기, 제목/태그 우선순위 및 IDF=0 사례를 **canonical 계약에 맞게 새로 작성**한다. 검토된 가중치 24/21 및 18+3/21 묶음, 기본 개념/버전 태그 차이도 별도 재현 계약으로 분리한다. 기존 #1425/#1426 및 Request Spec/SPA 검색 계약 테스트도 유지한다. 다중 개념, 명시 검색, 코드·버전·일본어 및 겹치는 Ruby/Rails와 Node.js/JavaScript 그룹의 기존 양성/음성 결과를 비교한다.
- 원본·canonical의 article/field/concept match pair 집합, 태그만 맞은 문서, 호출자 scope별 DF와 tier/count, 의미 전용, 페이지 전체 ID 시퀀스를 대조한다. 의도하지 않은 후보 추가/누락은 허용하지 않는다. 검색어별 특례로 차이를 숨기지 않는다.
- 생성/수정/태그 변경/soft-delete/hard-delete/콜백 우회/동시 백필/실패 롤백/사전 버전 전환의 정합성을 검증한다. 태그 변경에는 canonical 재색인이 필요 없어야 한다.
- 실제 Article 및 ParadeDB 색인을 사용한다. 합성 수치가 운영 성능·순위 측정으로 오인되지 않도록 한다.

### 비교 실험

관련도 라벨이 준비되면 원본과 canonical 방안을 동일 스냅샷·임베딩 캐시·확장 버전에서 비교한다. 미채택된 질의 시점 동점안은 리뷰의 실측 결과를 참고용으로 놓고 다시 구현하지 않는다. 필요한 경우 같은 canonical 투영을 이용한 동점 대조군만 오프라인 평가한다.

| 지표 | 기존 #1425 | 미채택 질의 시점 보정안(리뷰 참고) | canonical 실험 |
|---|---|---|---|
| 후보·tier·건수 및 페이지 정합성 | 기준 | 미측정 | 비교 예정 |
| 58개 질의 제목 적중, relevance label 기반 MRR/nDCG@10 및 지정 글 순위 | 기준(라벨 추가 필요) | 일부 순위만 비교, 라벨 없음 | 비교 예정 |
| 첫 페이지·깊은 페이지·범위 밖 페이지 p50/p95, SQL 수, buffers 및 temp I/O | 기준 | 전체 성능 미측정 | 비교 예정 |
| 실제 TF/DF/field-length 및 별칭별 설명 가능한 점수 | flat | 추정/별도 계산 | native |
| PostgreSQL 18 출시 글 순위 | 리뷰 시점 41 | 41 (리뷰 실측) | 미측정; 태그·가중치 정책은 독립 통제 |
| 6필드 토큰 분석 시간 | 요청 중 별도 재분석 없음 | PostgreSQL 29.1초, Active Record 24.0초(리뷰 각 1회) | 색인 시점 비용으로 별도 측정 |
| 색인/테이블/TOAST 크기, 빌드/백필·수정 처리 시간, WAL/락, 검색 중 쓰기 부하 | 기준 | 저장 구조 변경 없음 | 비교 예정 |

`script/article_search_benchmark.rb` 및 production eval을 재사용한다. 긴 본문(운영 평균 약 2만 자), 흔한/희귀 표기 분포, 별칭 병기, 멀티 개념, 임베딩 장애를 포함한다. 기존 운영 평가는 문서 수가 측정 도중 한 건 달라졌으므로 절대 합격선으로 사용하지 않는다. 같은 corpus의 PostgreSQL 18/pg_search 0.28.3에서 실제 측정한 뒤 품질 및 성능의 수용 하한·추가 쓰기/저장 비용 상한을 합의한다. 근거 없는 성능 개선 수치를 제시하지 않는다.

완료 기준:

0. 관련도 평가 라벨과 판단 기준을 먼저 마련하고, 버전 태그 정책의 변경 여부를 이 연구와 독립적으로 정한다.
1. 최초 적격 그룹에서 원본 후보·단계·count 계약 및 문자열 경계가 모두 동일하고, 짧은/긴 필드·TF·희귀 표기·병기의 검증 결과가 설명 가능하다.
2. 태그·구문·비대상 질의·AI 전문 검색의 결과 계약이 변하지 않으며, 필드/태그 순서와 벡터 fallback 회귀가 없다.
3. 기존 방식과 canonical 실험의 품질·순위·페이지 성능·저장/쓰기 비용을 같은 환경에서 실측한 결과로 채택 여부와 전환/롤백 방법을 결정한다. 관련도 이득이 없으면 비채택한다.
4. 프로젝트 규칙에 따라 PostgreSQL 통합 테스트, RSpec/Minitest, Sorbet, RuboCop, Packwerk, `graphify update .`, `bin/rake quality`와 (스키마 도입 시) fresh schema round-trip을 통과한다.

## 8. 결론 및 다음 단계

질의 시점 재토큰화의 비용 문제를 피하려면 색인 단계 canonical 토큰 형성은 검토할 가치가 있다. 다만 태그 점수로 밀린 출시 글의 순위를 올리는 직접 해결책은 아니고, 관련도 이득도 확인되지 않았다. 사전·색인·동기화 비용을 감수할 이유가 있는지 판정하려면 **첫 과제는 관련도 라벨 작성**이다. 별도 버전 태그 정책 검토와 분리하고, 라벨 작성 뒤 테스트용 복제 DB에서 원문과 canonical 토큰열의 field-level parity 및 BM25 점수를 비교한다. native 채점이 품질·성능 실측에서 이득을 보일 때만 구현을 검토한다. 두 대안을 동시에 점수에 더하지 않는다.

이번 변경은 제안서만 추가한다. 실제 분석기 span, token encoding, BM25 score, schema/index DDL 및 성능·품질 검증은 미실행이다. 최초 RED 사양은 미채택 검토안의 것이므로 PR의 테스트 파일 변경분을 원복하고 문서 검토만 남긴다. 구현/운영 변경은 하지 않는다.

### 참고

- 저장소의 `app/functions/articles/{keyword_search,search_aliases,korean_endings}.rb`, `app/models/concerns/articles/searchable.rb`, `app/models/article.rb`, `app/functions/articles/placeholder_links.rb`, `app/functions/articles/SPEC.md`
- `db/migrate/20261222000001_add_search_texts_to_articles.rb`, `db/migrate/20261222000002_add_paradedb_index_to_articles.rb`, `db/schema.rb`, `docs/quality/article-search-production-eval.md`
- ParadeDB 공식 [텍스트 필드/BM25 설정](https://www.paradedb.com/docs/reference/indexing/field-types/text), [SQL 함수 및 tokenizer cast](https://www.paradedb.com/docs/reference/sql-functions), [표현식 색인](https://www.paradedb.com/docs/reference/indexing/field-types/expressions), [필드별 다중 토크나이저](https://www.paradedb.com/docs/reference/tokenizers/multiple-per-field), [질의 시점 synonym expansion](https://www.paradedb.com/docs/reference/full-text/synonyms/query-types). 현재 공식 문서는 설계의 참고 자료이며, 실제 운영 확장 0.28.3에서 각 기능·동작의 지원 여부는 별도 검증한다.
