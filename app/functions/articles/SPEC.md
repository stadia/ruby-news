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

일반 질의는 앞뒤 공백을 다듬은 뒤 중복 제거 전 10단어를 초과하면 키워드(문서·태그) 검색을 생략한다(`tiered_search_for`는 `semantic_ids`만 유지하고 `full_text_search_for`는 빈 집합). 글자·숫자·`_`가 없는 순수 기호 토큰은 별칭 인식 전에, 흔한 불용어(`on`, `to`, `그리고` 등)는 별칭 인식 뒤에 제외한다. 가나가 없는 질의에서 OR(공백·괄호 경계)·제외(`-`)·따옴표는 명시적 문법으로 판별한다(`Articles::Searchable.explicit_syntax?`).

키워드 매칭은 `Articles::KeywordSearch`가 맡고 `articles`의 ParadeDB BM25 인덱스 `articles_search_idx` 하나만 읽는다. 대상 필드는 원문·한국어·일본어 제목, 핵심 요약 평문(`search_key_text`), 상세 요약 평문(`search_detail_text`), 본문이다. 두 평문 열은 기사 저장 시 채우며, 콜백을 건너뛰어 요약을 바꾸는 코드는 두 열도 함께 갱신해야 한다. 필드마다 세 토크나이저를 두고 단어 종류에 따라 하나를 고른다.

- 일반 단어: 한국어 형태소와 영어 어간. 질의 단어 끝의 조사·어미는 별칭 인식 전에 뗀다(`에이전트가` → `에이전트`, `KoreanEndings::KOREAN_ENDINGS`). 어간에 바로 붙은 질문의 술어(`줄이려면`, `KoreanEndings::QUESTION_ENDINGS`)는 다른 단어가 있으면 버리고, 명사에 `하다`가 붙은 말(`배포하려면` → `배포`)은 남긴다. 외래어 끝 글자와 겹치는 조사 `로`·`이`·`인`은 말뭉치에서 어간의 70% 이상(기사 10건 이상)이 그 글자와 붙어 나오면 명사로 보고 남긴다(`마이크로`, `쇼피파이`). 조사와 표기가 같은 명사(`이란은` → `이란`)도 남긴다. 다른 단어 내부(`perspective`의 `rspec`)에는 맞지 않는다.
- 버전과 기술명(`C`, `C++`, `Java`, `claude_code`, `node.js`): `*_code` 토큰. 버전 `4.0`은 `4.0.10`에 맞고 `3.4.0`에는 맞지 않는다. `C`는 `C++`에 맞지 않는다.
- 가나·한자·전각 문자: `*_gram` 2-gram 구문으로 부분 문자열을 찾는다.

단어 앞뒤에 붙은 기호(`ruby*`, `100%`)는 무시하고, `C++`·`C#`의 끝 기호와 단어 안쪽 기호는 보존한다. `--yjit`처럼 하이픈 둘로 시작하면 제외어가 아니라 찾을 단어다. `Articles::SearchAliases`는 한·영 표기 그룹을 관리하며 가장 긴 기술명부터 소비한다. `Ruby on Rails RoR`은 Rails 한 개념이고 `Node JS 성능`은 Node.js와 성능 두 개념이다. `Node JS` 안의 `js`는 JavaScript로 보지 않는다.

명시적 문법은 OR로 묶음을 나누고, 묶음 안의 단어·구문은 모두 맞아야 하며 제외어가 나오는 기사는 뺀다. 별칭·태그를 확장하지 않고 임베딩도 호출하지 않으며 BM25 점수 순으로 정렬한다.

연산자가 없는 검색어 전체(불용어 제거 전 표기, 공백·점을 밑줄로 바꾼 저장 표기 `claude_code`·`ruby_4_0` 포함)가 기사 태그와 대소문자 구분 없이 일치하면 문서에 없어도 후보가 된다(`Articles::Query.tagged`와 일관되게 태그의 미확정 여부는 거르지 않는다). 문서·태그·벡터가 겹쳐도 기사당 한 번만 노출한다.

`Article.tiered_search_for`는 한 쿼리에서 기사마다 단계를 정한다.

1. 전체 일치: 모든 개념이 맞거나, 질의 전체가 태그와 같거나, 제목에 모든 개념이 질의 순서대로 붙어 나온다. 밑줄 이름(`solid_queue`)은 공백으로 쓴 제목(`Solid Queue`)도 같은 구문으로 본다.
2. 일부 일치: 일치 IDF 합이 질의 IDF 합(df=0 개념 제외)의 절반 이상이고 `KeywordSearch::MIN_INFORMATION`(ln 5, 기사 20%에 나오는 단어 하나) 이상이며, 숫자·버전이 아닌 개념이 하나 이상 맞는다.
3. 의미 전용: 벡터 후보만 있거나 키워드 근거가 부족한 벡터 후보.

개념별 `IDF = ln(N/df)`에서 N은 호출자 스코프의 공개 기사 수, df는 문서·태그·별칭 중 하나라도 맞은 고유 기사 수다. 단계 안에서는 BM25 점수, 의미 전용의 코사인 순서, 벡터 최근접 순위, 발행일, ID 순으로 정렬한다. 점수는 개념마다 맞은 필드의 BM25에 필드 가중치(`KeywordSearch::WEIGHTS`)를 곱해 더한 값이다. 별칭이 있는 개념과 버전은 BM25 대신 필드 가중치 × 개념 IDF를 쓴다(`KeywordSearch.flat_score?`). BM25는 표기마다 IDF가 달라 드문 표기 `레일즈`가 `rails`를 앞서고, 버전은 정규식 매칭이라 IDF가 없기 때문이다. 태그는 색인 밖에 있어 `TAG_WEIGHT × IDF`를 준다. 고정 점수를 주면 흔한 단어에서 태그만 맞은 기사가 제목 일치보다 앞선다.

API(`Articles::Search.index_html`)는 `COUNT(*) OVER ()`로 전체 건수와 페이지 ID를 한 번에 읽고, SPA 셸(`Articles::Search.page_articles`)은 해당 페이지만 조회한다. `HybridSearch.neighbors`는 임베딩 요청과 HNSW 조회를 한 번만 해서 최근접 순위(`ranked_ids`)와 임계값 안의 후보(`semantic_ids`)를 함께 돌려준다. 임베딩 장애 시 의미 전용 단계와 최근접 보정만 빠진다.

가중치는 제목·태그의 직접 일치를 본문 빈도보다, 핵심 요약을 상세 요약보다 앞세우기 위한 값이다. `test/functions/articles/tiered_search_test.rb`가 이 순서를, `test/functions/articles/search_quality_test.rb`가 고정 평가 세트의 회귀를 검사한다.

`pg_search_documents`는 검색에 쓰지 않는다. 이전 버전으로 되돌릴 수 있도록 `textsearch_ko`를 제거할 때까지 갱신만 유지한다.

AI 관련 기사 도구의 `HybridSearch.run`은 엄격한 전문 검색(`full_text_search_for`)과 벡터 후보 순위를 RRF로 결합한다. 임베딩을 얻지 못하면 전문 검색으로 축소 동작한다. 벡터 후보·임계값·선택적 MMR 재정렬은 cosine 기준을 일치시킨다. 전문 검색에서 찾은 후보를 벡터 임계값만으로 제거하지 않는다.

현재 임베딩 모델은 gemini-embedding-2다. 차원 계약은 `ruby-news-domain`을 따르며 기사 생성과 질의가 같은 모델·차원을 사용해야 한다. 질의 임베딩 캐시는 모델을 키에 포함한다. 검색 파라미터는 config/hybrid_search.yml을 따르고 검색은 kept·confirmed 기사를 후보로 삼는다.

## 경계

이 디렉터리의 일부 함수는 모델 조회 및 RubyLLM 호출을 하므로 모두 순수 함수라고 해석하지 않는다. 기사 파이프라인의 순서와 폐기 결정은 `ruby-news-processing`의 책임이며, 응답 정규화나 프롬프트 생성이 독자적으로 처리 단계를 재배열하지 않는다.
