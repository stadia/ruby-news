# GA4 기사 조회수 확인

## 최근 7일 인기 기사

두 GA4 속성에 읽기 권한이 있는 계정으로 [Analytics Data API](https://developers.google.com/analytics/devguides/reporting/data/v1/rest/v1beta/properties/runReport)를 사용한다. API가 활성화된 프로젝트의 OAuth 액세스 토큰에 `https://www.googleapis.com/auth/analytics.readonly` 범위가 필요하다. 단기 토큰은 실행 환경의 `GA4_ACCESS_TOKEN`으로만 전달한다. Google 태그 ID나 사이트 로그인용 OAuth 토큰은 사용할 수 없다.

```sh
bundle exec ruby script/ga4_top_articles.rb
bundle exec ruby script/ga4_top_articles.rb 2026-12-19
```

기본 기간은 한국·일본 시간으로 어제까지 7일이다. 인자로 마지막 날짜를 지정할 수 있다. 두 속성 중 하나라도 요청에 실패하면 합산 순위를 출력하지 않는다. 표준 오류에 기간과 도메인별 합계를, 표준 출력에 순번·합계·한국어·일본어 조회수·경로를 탭으로 구분해 출력한다.

|호스트|속성 ID|Google 태그|웹 스트림 측정 ID|
|---|---|---|---|
|ruby-news.dev|497862440|GT-NBXPFCDJ|G-LQJR05LHW6|
|ruby-news.jp|542045013|GT-MR4H3BPD|G-C3YSZY1HB7|

- 각 속성에서 운영 호스트 이름을 정확히 일치시키고 전체 채널의 `screenPageViews`를 `pagePath`로 묶는다. 쿼리 문자열은 구분하지 않는다.
- 기사 상세 경로만 남긴다. `/articles/new`, 목록, Markdown은 제외한다. 두 사이트에서 같은 slug를 합산한 후 상위 10개를 고른다. 동률은 경로 오름차순으로 결정한다.
- 조회수는 반복 방문을 포함한다. 경로 기반이라 삭제된 기사나 잘못된 slug의 방문도 남을 수 있다. 실제 공개 목록에 사용하려면 기사 공개 상태를 별도로 확인한다.

## SPA 배포 전후 점검

두 GA4 웹 스트림의 향상된 측정에서 **브라우저 방문 기록 이벤트에 따른 페이지 변경**을 켜 둔다. 첫 로드는 Google 태그의 config가, 이후 이동은 방문 기록 변경 감지가 담당한다. SPA가 메타데이터를 바꿀 때 별도 page_view를 보내면 중복될 수 있다.

1. 깨끗한 브라우저에서 개발자 도구의 네트워크 로그 보존을 켠다. 운영 집계에 테스트 방문이 들어가지 않도록 수집 요청(`*collect*`)을 차단하고 요청 시도만 관찰한다.
2. 각 호스트에서 `/articles`를 열고 기사 클릭, 뒤로 가기, 앞으로 가기를 수행한다. 각 단계에서 전송 대기 중인 요청까지 확인한다.
3. GA4 수집 호스트의 `/g/collect`에서 해당 측정 ID(`tid`)와 이벤트(`en=page_view`)를 확인한다. 일괄 요청이면 본문도 확인한다. 위치(`dl`)가 목록 → 기사 → 목록 → 기사로 각각 한 번씩 나타나야 한다.
4. 서버 수집 상태는 다음 보고서에서 두 호스트의 기사별·일별 조회수로 확인한다. 과거 데이터에는 자동·수동 측정이 섞여 있으므로 배포일 전후를 구분한다.
