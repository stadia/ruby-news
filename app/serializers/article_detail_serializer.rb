# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 상세 API. 목록 속성(ArticleSerializer)에 AI 요약 상세를 더한다.
# 본문 마크다운은 HTML 화면과 같은 규칙(Inkmark trusted + sanitize)으로 서버에서 렌더링한다.
class ArticleDetailSerializer < ArticleSerializer
  attribute :display_title, &:display_title

  attribute :introduction do |article|
    ArticleShowPresenter.new(article).introduction
  end

  attribute :body_html do |article|
    body = ArticleShowPresenter.new(article).summary_body
    ActionController::Base.helpers.sanitize(Inkmark.to_html(body, options: { preset: :trusted })) if body
  end

  attribute :conclusion do |article|
    ArticleShowPresenter.new(article).conclusion
  end

  attribute :thumbnail_url do |article|
    next unless article.thumbnail.attached?

    Rails.application.routes.url_helpers.rails_blob_path(article.thumbnail, disposition: "inline", only_path: true)
  end
end
