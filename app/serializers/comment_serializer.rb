# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 댓글 API. PostSerializer 속성(body_html 포함)에 표시용 depth(덮어씀)와 작성·삭제 권한 플래그를 더한다.
# depth는 params[:depths](post.id → Integer)로 받는다.
class CommentSerializer < PostSerializer
  attribute :depth do |post|
    params.fetch(:depths).fetch(post.id)
  end

  # params[:viewer]는 로그인 사용자(없으면 nil). SPA가 삭제·답글 버튼을 보일지 정한다.
  attribute :deletable do |post|
    ArticleComments.deletable_by?(post, params[:viewer])
  end

  attribute :replyable do |post|
    params[:viewer].present? && CommentThread.can_reply?(params.fetch(:depths).fetch(post.id))
  end
end
