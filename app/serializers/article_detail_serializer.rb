# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 상세 API. 목록 속성(ArticleSerializer)에 AI 요약 상세·썸네일 변형 URL을 더한다.
# 서론·본문·결론은 HTML 화면처럼 현재 로케일 번역을 쓴다(없으면 한국어).
# 본문 마크다운은 HTML 화면과 같은 Articles::BodyHtml로 서버에서 렌더링한다.
class ArticleDetailSerializer < ArticleSerializer
  attribute :introduction do |article|
    ArticleShowPresenter.new(article).introduction
  end

  attribute :body_html do |article|
    body = ArticleShowPresenter.new(article).summary_body
    Articles::BodyHtml.render(body) if body
  end

  attribute :conclusion do |article|
    ArticleShowPresenter.new(article).conclusion
  end

  # SPA는 이 경로로 최상위 댓글 작성 화면을 연다(백엔드 고유 경로를 하드코딩하지 않는다).
  attribute :comment_url do |article|
    Rails.application.routes.url_helpers.new_article_post_path(article)
  end

  attribute :thumbnail_url do |article|
    Thumbnails.variant_url(article.thumbnail, :hero) if article.thumbnail.attached?
  end

  attribute :thumbnail_card_url do |article|
    Thumbnails.variant_url(article.thumbnail, :card) if article.thumbnail.attached?
  end
end
