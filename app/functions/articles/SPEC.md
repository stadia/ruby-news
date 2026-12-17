---
id: ruby-news-discovery
type: module-design
status: active
title: 기사 탐색과 처리 함수
parent: ruby-news-architecture
depends-on: [ruby-news-domain]
---

# 기사 탐색과 처리 함수

코드 분석을 바탕으로 작성했으며 사용자 검토와 승인을 거쳤다. 기사 조회·검색·등록 보조·AI 입력 및 응답 정규화 같은 기사 유스케이스의 함수들을 소유한다. HTTP 세션이나 화면 렌더링을 소유하지 않으며, 상태 없는 진입점은 module의 `class << self` 스타일을 따른다. 전체 협력 구조는 `ruby-news-architecture`에 둔다.

## 검색 계약

키워드 검색은 단어별 전문 검색과 부분 일치를 OR로 묶는다. 한 글자는 가나와 리터럴 기호를 제외하고 부분 일치를 넓히지 않는다. `C`, `C++`, `C#`, `Java`, `JavaScript`는 기술명 경계를 검사한다. `%`, `_`, `\`는 LIKE 와일드카드가 아닌 문자로 취급한다. 가나가 없는 질의에서 OR·제외·따옴표는 PostgreSQL websearch 문법을 그대로 사용한다. 가나 검색의 10단어 제한은 중복 제거 전에 적용한다.

`Articles::SearchAliases`는 일반 질의에서 가장 긴 기술명부터 소비한다. 예를 들어 `Ruby on Rails RoR`은 Rails 한 개념이고 `Node JS 성능`은 Node.js와 성능 두 개념이다. 사전의 같은 그룹 안은 OR이며 순위 계산은 그룹의 첫 표기를 한 번만 쓴다. 등록된 기술명은 단어 경계와 어순을 검사하므로 `JS`로 `JSON`, `Node.js`를 찾지 않는다. 명시적 websearch 문법은 별칭을 확장하지 않는다.

연산자가 없는 검색어 전체(한 개념이면 그 별칭 포함)가 기사 태그와 대소문자 구분 없이 일치하면 검색 문서가 없어도 후보가 된다. 문서·태그·벡터가 겹치면 기사당 한 번만 노출한다. 기술명 경계는 키워드 후보에 적용하며 의미 검색 후보를 제거하지 않는다.

기사 검색 API와 SPA ItemList는 `Article.tiered_search_for`로 문서와 태그를 합쳐 서로 다른 개념의 일치 수를 센다. 질의 전체와 일치한 태그는 전체 일치로 본다. n개 전부 → ⌈n/2⌉개 이상 일부 → 의미 전용 순으로 DB에서 집계·페이지네이션한다. 한 개념이면 일부 단계가 없다. 키워드 단계는 일치 개념 수, 전문 점수, 생성일, ID 내림차순이다. `HybridSearch.semantic_ids`의 벡터 풀과 cosine 임계값은 의미 전용 단계에만 적용한다. 임베딩 장애 시 이 단계만 비고 키워드 순서는 유지된다. 명시적 검색 문법은 임베딩을 호출하지 않고 `Article.full_text_search_for`의 엄격한 검색만 사용한다.

AI 관련 기사 도구의 `HybridSearch.run`은 전문 검색과 벡터 후보 순위를 RRF로 결합한다. 임베딩을 얻지 못하면 전문 검색으로 축소 동작한다. 벡터 후보·임계값·선택적 MMR 재정렬은 cosine 기준을 일치시킨다. 전문 검색에서 찾은 후보를 벡터 임계값만으로 제거하지 않는다.

현재 임베딩 모델은 gemini-embedding-2다. 차원 계약은 `ruby-news-domain`을 따르며 기사 생성과 질의가 같은 모델·차원을 사용해야 한다. 질의 임베딩 캐시는 모델을 키에 포함한다. 검색 파라미터는 config/hybrid_search.yml을 따르고 검색은 kept·confirmed 기사를 후보로 삼는다.

## 경계

이 디렉터리의 일부 함수는 모델 조회 및 RubyLLM 호출을 하므로 모두 순수 함수라고 해석하지 않는다. 기사 파이프라인의 순서와 폐기 결정은 `ruby-news-processing`의 책임이며, 응답 정규화나 프롬프트 생성이 독자적으로 처리 단계를 재배열하지 않는다.
