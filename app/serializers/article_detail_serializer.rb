# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 상세 API. 목록 속성(ArticleSerializer)에 표시 제목·AI 요약 상세·썸네일을 더한다.
# 핵심 항목·서론·본문·결론은 HTML 화면처럼 현재 로케일 번역을 쓴다(없으면 한국어).
# 본문 마크다운은 HTML 화면과 같은 Articles::BodyHtml로 서버에서 렌더링한다.
class ArticleDetailSerializer < ArticleSerializer
  attribute :display_title, &:display_title

  attribute :summary_key do |article|
    ArticleShowPresenter.new(article).summary_key_items.presence
  end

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

  attribute :thumbnail_url do |article|
    next unless article.thumbnail.attached?

    Rails.application.routes.url_helpers.rails_blob_path(article.thumbnail, disposition: "inline", only_path: true)
  end
end
