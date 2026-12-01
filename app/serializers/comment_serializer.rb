# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 댓글 API. PostSerializer 속성에 표시용 depth와 답글 작성 경로를 더한다.
# depth는 params[:depths](post.id → Integer)로 받는다.
class CommentSerializer < PostSerializer
  # body는 원문(연합 원격 댓글이면 신뢰할 수 없는 HTML)이므로 SPA는 body_html을 렌더링한다.
  attribute :body_html do |post|
    ActionController::Base.helpers.sanitize(post.body.to_s, tags: HtmlSanitizable::ALLOWED_TAGS)
  end

  attribute :depth do |post|
    params.fetch(:depths).fetch(post.id)
  end

  attribute :reply_url do |post|
    Rails.application.routes.url_helpers.post_path(post) if post.slug.present?
  end
end
