---
id: ruby-news-jobs
type: module-design
status: active
title: 수집 및 비동기 작업
parent: ruby-news-architecture
depends-on: [ruby-news-domain, ruby-news-processing, ruby-news-clients]
---

# 수집 및 비동기 작업

코드 분석으로 도출한 경계이며 사용자 검토와 승인을 거쳤다. HTTP 요청 밖에서 수집·기사 처리·재처리·외부 배포·답글 알림을 실행한다. 작업 인자는 저장된 레코드 식별자나 수집원 목록이며 실행 시 최신 상태를 다시 확인한다. 서비스의 처리 순서와 모델의 데이터 계약을 중복 소유하지 않는다.

## 수집

Site별 잡이 RSS·페이지·Gmail·YouTube·Hacker News 유입을 처리한다. RSS는 마지막 확인 시점과 기존 origin_url로 신규 후보를 좁힌다. RSS의 인증 거부는 Site 폐기로, 속도 제한은 건너뜀으로 처리한다. 이 정책을 모든 수집원에 공통 적용된 것으로 일반화하지 않는다.

Google News 검색 피드의 링크는 원문 주소로 바꾼 뒤 등록하고, 하나라도 바꾸지 못하면 마지막 확인 시점을 갱신하지 않아 다음 실행에서 다시 시도한다. 다시 시도하는 대상은 그때도 피드에 남아 있는 항목뿐이다. 중복은 원문 주소로 판단하므로, 중간 링크를 origin_url로 저장한 기존 기사는 그대로 두고 원문 기사를 따로 등록한다.

## 재실행과 부작용

ArticleJob은 kept 기사만 처리 서비스로 넘긴다. 일시 실패 기사 재처리는 ArticleBatchJob의 제한된 조회 기간을 따른다. 큐의 재시도만으로 모든 외부 부작용이 정확히 한 번 실행된다고 보장하지 않는다. 각 전달 작업의 중복 방지·전송 기록과 삭제 상태를 유지해야 한다.

연합·소셜 삭제와 답글 알림은 공개 데이터의 생명주기와 결합되어 있다. 관련 작업을 단순 비동기 최적화로 취급해 콜백 없이 생략하지 않는다. 모듈 사이 호출 방향은 `ruby-news-architecture`에 기록한다.

## 사이트맵 빌드와 캐시 조회

`SitemapBuilder`(`app/functions/sitemap_builder.rb`)는 사이트맵 생성과 캐시 조회가 함께 쓰는 모듈이다. `SitemapBuildJob`과 `config/sitemap.rb`는 `build`를, `SitemapsController`는 `read`와 `rebuild_needed_for?`를 직접 호출한다. 모듈 안에서 `store`는 빌드가, `cache_key`는 두 흐름이 쓰는 헬퍼다. 두 흐름은 동일한 Solid Cache 키·TTL·인덱스 계약을 공유하며, 다중 `Failure` 분기 정책이나 트랜잭션 오케스트레이션이 없다. 따라서 `OperationService`로 분리하지 않고 `app/functions/`에 유지한다.

캐시 쓰기 실패는 `SitemapBuilder::CacheWriteError`로 호출자에게 전파한다. `SitemapBuildJob`에는 이 예외의 `retry_on`이 없어 자동 재시도 없이 실패한 잡으로 남는다. 다음 정기 실행이나 캐시에 없는 사이트맵 요청이 새 빌드를 넣는다.
