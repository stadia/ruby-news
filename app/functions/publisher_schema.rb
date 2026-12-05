# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

require "schema_dot_org/news_media_organization"

# 로케일별 발행 주체(NewsMediaOrganization) 스키마. SpaMeta(SPA 셸과 meta API)가 쓴다.
# url/logo/masthead 는 로케일 호스트 도메인 기준이고, same_as 는 로케일과 무관하게
# 같은 공식 계정 목록(.dev 봇, Mastodon, X)을 넣어 동일한 발행 주체임을 나타낸다.
# 로케일은 쿠키가 아니라 Hosts.locale_for_host(request.host) 값을 넘기며, 알 수 없는 로케일은 .dev 로 폴백한다.
module PublisherSchema
  class << self
    #: (String | Symbol) -> SchemaDotOrg::NewsMediaOrganization
    def for(locale)
      host = Hosts.for_locale(locale)
      SchemaDotOrg::NewsMediaOrganization.new(
        name:     "Ruby-News",
        url:      host,
        logo:     "#{host}/icon.png",
        same_as:  [
          "https://ruby-news.dev/@bot",
          "https://ruby.social/@news_kr",
          "https://x.com/rubynewskr"
        ],
        masthead: "#{host}/about"
      )
    end
  end
end
