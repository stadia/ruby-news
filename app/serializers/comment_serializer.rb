# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 댓글 API. PostSerializer 속성에 표시용 depth·권한 플래그와 HTML 답글 진입 경로를 더한다.
# depth는 params[:depths](post.id → Integer)로 받는다.
class CommentSerializer < PostSerializer
  # body는 저장 시(HtmlSanitizable) 정제되지만, HTML 화면(Comments::Comment)과 같이 렌더 시점에 한 번 더 정제한다.
  attribute :body_html do |post|
    ActionController::Base.helpers.sanitize(post.body.to_s, tags: HtmlSanitizable::ALLOWED_TAGS)
  end

  attribute :depth do |post|
    params.fetch(:depths).fetch(post.id)
  end

  # params[:viewer]는 로그인 사용자(없으면 nil). HTML 화면의 삭제·답글 버튼 노출 조건과 같다.
  attribute :deletable do |post|
    viewer = params[:viewer]
    viewer.present? && post.user_id == viewer.id
  end

  attribute :replyable do |post|
    params[:viewer].present? && CommentThread.can_reply?(params.fetch(:depths).fetch(post.id))
  end

  # HTML 화면 진입용 댓글 스레드 경로. SPA는 인라인 답글 폼을 쓰므로 사용하지 않는다.
  attribute :reply_url do |post|
    next unless post.slug.present? && CommentThread.can_reply?(params.fetch(:depths).fetch(post.id))

    Rails.application.routes.url_helpers.post_path(post)
  end
end
