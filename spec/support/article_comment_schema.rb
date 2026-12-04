# frozen_string_literal: true

# 댓글 조회·작성 API가 같은 항목 모양을 쓴다. $ref는 계약 spec(경로별 스키마만 떼어 검증)이 풀지 못해 상수로 공유한다.
module ArticleCommentSchema
  ITEM = {
      type: :object,
      properties: {
        id: { type: :integer },
        slug: { type: :string, nullable: true },
        body: { type: :string, description: '저장 시 정제된 본문' },
        body_html: { type: :string, description: 'HTML 화면과 같은 규칙으로 렌더링 시점에 다시 sanitize한 본문. SPA는 이 값을 렌더링한다.' },
        post_type: { type: :string, enum: %w[comment] },
        status: { type: :string, nullable: true },
        created_at: { type: :string, format: 'date-time' },
        updated_at: { type: :string, format: 'date-time' },
        likes_count: { type: :integer },
        boosts_count: { type: :integer },
        liked: { type: :boolean },
        boosted: { type: :boolean },
        author_name: { type: :string, nullable: true },
        author_host: { type: :string, nullable: true },
        author_avatar_url: { type: :string, nullable: true },
        article_slug: { type: :string, nullable: true },
        parent_slug: { type: :string, nullable: true },
        boosted_by: { type: :string, nullable: true },
        media_attachments: {
          type: :array,
          items: {
            type: :object,
            properties: {
              url: { type: :string },
              mediaType: { type: :string, nullable: true },
              name: { type: :string, nullable: true }
            },
            required: %w[url]
          }
        },
        depth: { type: :integer, description: "들여쓰기 단계. 0(루트) ~ #{CommentThread::MAX_DEPTH}" },
        reply_url: { type: :string, nullable: true, deprecated: true, description: 'HTML 화면 진입용 스레드 경로(SPA는 사용하지 않음). 답글이거나 slug가 없으면 null' },
        deletable: { type: :boolean, description: '로그인한 사용자가 쓴 댓글이면 true' },
        replyable: { type: :boolean, description: '로그인 상태이고 답글을 달 수 있는 루트 댓글이면 true' }
      },
      required: %w[id body body_html post_type created_at updated_at likes_count boosts_count liked boosted media_attachments depth deletable replyable]
  }.freeze
end
