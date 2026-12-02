# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 목록·유사·상세 API 공통 속성. 표시 제목·핵심 항목은 HTML 화면처럼 현재 로케일 값을 쓴다.
class ArticleSerializer
  include Alba::Resource
  attributes :slug, :title, :title_ko, :url, :host,
             :is_related, :likers_count, :posts_count,
             :published_at, :created_at, :updated_at

  attribute :display_title, &:display_title
  attribute :author_name, &:user_name
  # HTML 화면(Components::Articles::ArticleUser)처럼 http(s) 주소만 링크로 내보낸다.
  attribute :author_url do |article|
    uri = article.site&.base_uri
    uri if uri.to_s.match?(%r{\Ahttps?://}i)
  end
  attribute :summary_key do |article|
    summary = article.display_summary_key.presence
    summary.is_a?(String) ? [ summary ] : summary
  end
  attribute :tags do |article|
    article.tags.map(&:name)
  end
  attribute :liked do |article|
    params[:liked_ids]&.include?(article.id) || false
  end
  attribute :boosted do |article|
    params[:boosted_ids]&.include?(article.id) || false
  end
  attribute :boosts_count do |article|
    article.boosts_count
  end
end
