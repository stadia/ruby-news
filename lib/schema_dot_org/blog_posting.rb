# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

require "schema_dot_org"
require "schema_dot_org/organization"
require "schema_dot_org/person"

module SchemaDotOrg
  ##
  # Model the Schema.org `Thing > CreativeWork > Article > SocialMediaPosting > BlogPosting`.
  # @see https://schema.org/BlogPosting
  #
  # 블로그 글 상세 SPA 셸(SpaMeta#spa_post_meta)만 렌더링한다. meta API json_ld에는 넣지 않는다.
  class BlogPosting < SchemaType
    validated_attr :article_body,  type: String,       allow_nil: true
    validated_attr :date_modified, type: String,       allow_nil: true
    validated_attr :description,   type: String,       allow_nil: true
    validated_attr :image,         type: String,       allow_nil: true
    validated_attr :in_language,   type: String,       allow_nil: true

    validated_attr :author,         type: Person
    validated_attr :date_published, type: String,       presence: true
    validated_attr :headline,       type: String,       presence: true
    validated_attr :publisher,      type: Organization
    validated_attr :url,            type: String,       presence: true
  end
end
