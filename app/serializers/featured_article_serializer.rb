# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 홈 대표 기사 API. 목록 속성(ArticleSerializer)에 썸네일 변형 URL을 더한다.
class FeaturedArticleSerializer < ArticleSerializer
  attribute :thumbnail_url do |article|
    Thumbnails.variant_url(article.thumbnail, :hero) if article.thumbnail.attached?
  end

  attribute :thumbnail_card_url do |article|
    Thumbnails.variant_url(article.thumbnail, :card) if article.thumbnail.attached?
  end
end
