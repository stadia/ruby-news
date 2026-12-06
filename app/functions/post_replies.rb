# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 글 스레드 답글 작성 규칙. 답글 API(Api::V1::PostsController)가 쓴다.
# 인증·레이트 리밋·파라미터 추출·응답 형식은 컨트롤러가 맡는다.
module PostReplies
  # 부모나 그 조상 중 공개되지 않은 글이 있어 스레드에 그려지지 않는 대상.
  class InvalidParent < StandardError; end

  class << self
    # 부모와 root가 삭제되지 않고 발행돼야 한다(아니면 ActiveRecord::RecordNotFound).
    # 기사에 연결된 스레드는 Article.kept와 CommentThread::MAX_DEPTH를 따른다. 검증 실패면 저장 안 된 Post를 돌려준다.
    #: (user: User, parent_id: untyped, body: String?) -> Post
    def create(user:, parent_id:, body:)
      parent = Post.visible.find(parent_id)
      root = parent.root
      raise ActiveRecord::RecordNotFound unless root.kept? && root.published?
      raise InvalidParent unless in_visible_thread?(parent)
      if root.article_id.present?
        raise InvalidParent unless Article.kept.exists?(id: root.article_id) && CommentThread.can_reply?(parent.depth)
      end

      user.posts.build(
        parent:, article_id: root.article_id, post_type: :short, status: :published, published_at: Time.current,
        body: PostMentions.with_parent_mention(body:, parent_id: parent.id)
      ).tap(&:save)
    end

    # PostThreads.thread_posts는 공개된 자식만 따라 내려가므로, 대상과 조상이 모두 공개일 때만 그려진다.
    #: (Post parent) -> bool
    def in_visible_thread?(parent)
      !parent.self_and_ancestors.where.not(id: Post.visible.select(:id)).exists?
    end
  end
end
