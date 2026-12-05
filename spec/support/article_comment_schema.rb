# frozen_string_literal: true

require_relative 'post_schema'

# 댓글 조회·작성 API가 같은 항목 모양을 쓴다. $ref는 계약 spec(경로별 스키마만 떼어 검증)이 풀지 못해 상수로 공유한다.
module ArticleCommentSchema
  ITEM = {
      type: :object,
      properties: PostSchema::PROPERTIES.merge(
        post_type: { type: :string, enum: %w[comment] },
        depth: { type: :integer, description: "들여쓰기 단계. 0(루트) ~ #{CommentThread::MAX_DEPTH}" },
        deletable: { type: :boolean, description: '로그인한 사용자가 쓴 댓글이면 true' },
        replyable: { type: :boolean, description: '로그인 상태이고 답글을 달 수 있는 루트 댓글이면 true' }
      ),
      required: PostSchema::REQUIRED + %w[deletable replyable]
  }.freeze
end
