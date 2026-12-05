# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

require "schema_dot_org/news_media_organization"

# 로케일별 발행 주체(NewsMediaOrganization) 스키마. SpaMeta(SPA 셸과 meta API)가 쓴다.
# url/logo/masthead 는 로케일 호스트 도메인 기준이고, same_as 는 양 도메인(.dev/.jp)의
# 핸들을 모두 넣어 같은 발행 주체임을 나타낸다.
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
