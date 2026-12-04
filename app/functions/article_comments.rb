# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 댓글 작성·삭제 규칙. HTML 화면(PostsController)과 SPA API(Api::V1::ArticleCommentsController)가 함께 쓴다.
# 컨트롤러는 응답 형식만 맡으므로 PostsController를 없애도 규칙은 여기 남는다.
module ArticleComments
  class << self
    # 답글 대상이 같은 기사의 답글 가능한 댓글(CommentThread.can_reply?)이 아니면 저장하지 않는다.
    # 저장 여부는 persisted?로, 답글 대상 오류는 invalid_parent?로 확인한다.
    #: (Article article, user: User, body: String?, parent_id: untyped) -> Post
    def create(article, user:, body:, parent_id:)
      post = article.posts.build(body:, user:, post_type: :comment, status: :published, published_at: Time.current)
      return post.tap(&:save) if parent_id.blank?

      parent = article.posts.comments.kept.find_by(id: parent_id)
      if parent && CommentThread.can_reply?(parent.depth)
        post.parent = parent
        post.save
      else
        post.validate
        post.errors.add(:parent_id, :invalid)
      end
      post
    end

    #: (Post post) -> bool
    def invalid_parent?(post)
      post.errors.added?(:parent_id, :invalid)
    end

    #: (Post post, User? user) -> bool
    def deletable_by?(post, user)
      user.present? && post.user_id == user.id
    end
  end
end
