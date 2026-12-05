# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

require "schema_dot_org/web_site"

# 사이트 검색(SearchAction)을 알리는 schema.org WebSite. 홈(/)의 구조화 데이터다.
module WebSiteSchema
  class << self
    #: (base_url: String) -> SchemaDotOrg::WebSite
    def for(base_url:)
      SchemaDotOrg::WebSite.new(
        name: I18n.t("layout.site_name"),
        url: base_url,
        potential_action: SchemaDotOrg::SearchAction.new(
          target: "#{base_url}/articles?search={search_term_string}",
          query_input: "required name=search_term_string"
        )
      )
    end
  end
end
