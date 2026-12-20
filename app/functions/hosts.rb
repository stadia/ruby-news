# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 도메인↔로케일 호스트 매핑의 단일 진실의 원천(single source of truth).
# 이전에는 Components::Layout 와 SitemapBuilder 에 HREFLANG_HOSTS 가 중복 정의돼
# 있었다. 로케일별 절대 호스트가 필요한 모든 곳(hreflang, sitemap, JSON-LD publisher,
# llms.txt 등)은 이 모듈을 참조한다.
module Hosts
  # locale(String|Symbol) → 절대 호스트 URL
  FOR_LOCALE = {
    "ko" => "https://ruby-news.dev",
    "ja" => "https://ruby-news.jp"
  }.freeze

  DEFAULT = "https://ruby-news.dev"

  # IndexNow 인증 키. public/<key>.txt 파일이 같은 키값으로 서빙된다.
  # 두 도메인(.dev/.jp)이 같은 Rails 앱·같은 public/을 공유하므로 단일 파일로 충분.
  INDEX_NOW_KEY = "187d5ed120cc45f8869b89302011d43a".freeze

  # IndexNow ping 대상 호스트(스킴 제외). FOR_LOCALE에서 자동 파생.
  INDEX_NOW_HOSTS = FOR_LOCALE.values.map { |url| URI(url).host }.freeze

  # host(스킴 제외) → Google 태그 ID. 로컬·프리뷰 트래픽은 수집하지 않는다.
  # dev·jp 가 각자 별도의 Google 태그를 쓰므로 호스트별로 분기한다.
  GA_ID_FOR_HOST = {
    "ruby-news.dev" => "GT-NBXPFCDJ",
    "ruby-news.jp"  => "GT-MR4H3BPD"
  }.freeze

  # host(스킴 제외) → locale 심볼. FOR_LOCALE 에서 자동 파생되는 역방향 매핑.
  # LocaleSwitcher 가 이 상수를 참조하므로 도메인 추가 시 FOR_LOCALE 한 곳만 고치면 된다.
  LOCALE_FOR_HOST = FOR_LOCALE.to_h { |locale, url| [ URI(url).host, locale.to_sym ] }.freeze

  class << self
    # 주어진 로케일의 절대 호스트를 반환한다. 알 수 없는 로케일은 기본값(.dev)으로.
    #: (String | Symbol) -> String
    def for_locale(locale)
      FOR_LOCALE.fetch(locale.to_s, DEFAULT)
    end

    # request.host(스킴 제외) → locale 심볼. 알 수 없는 호스트는 기본 로케일(ko).
    # "어느 사이트냐"(호스트 캐노니컬 도메인, 구조화 데이터)는 쿠키·사용자 로케일이
    # 아니라 실제 요청 호스트로 결정해야 하므로 이 매핑을 사용한다.
    #: (String) -> Symbol
    def locale_for_host(request_host)
      LOCALE_FOR_HOST.fetch(request_host, :ko)
    end

    # request.host(스킴 제외) → Google 태그 ID. 운영 호스트(.dev/.jp) 외에는 nil.
    # 대소문자를 구분하지 않아 RUBY-NEWS.DEV 같은 요청에도 같은 태그를 돌려준다.
    #: (String?) -> String?
    def ga_id_for_host(request_host)
      GA_ID_FOR_HOST[request_host.to_s.downcase]
    end

    # host(스킴 제외)가 이 앱의 로케일 호스트(.dev/.jp)인지 여부.
    #
    # 호스트명은 DNS 규격상 대소문자를 구분하지 않고 URI.parse 는 입력의 대소문자를
    # 그대로 보존한다. 인바운드 ActivityPub 처럼 외부가 준 문자열을 그대로 넘기는
    # 경로가 있으므로 비교 전에 내려서 맞춘다 — 구분해 버리면 RUBY-NEWS.DEV 로 온
    # 로컬 답글이 원격으로 분류돼 인박스에서 조용히 폐기된다.
    #: (String) -> bool
    def local_host?(host)
      LOCALE_FOR_HOST.key?(host.to_s.downcase)
    end
  end
end
