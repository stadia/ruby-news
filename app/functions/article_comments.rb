# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 댓글 생성·권한 규칙. HTML 화면(PostsController)과 SPA API(Api::V1::ArticleCommentsController)가 함께 쓴다.
# 인증·레이트 리밋·파라미터 추출·응답 형식은 각 컨트롤러가 맡는다.
module ArticleComments
  class << self
    # 답글 대상이 같은 기사의 답글 가능한 댓글(CommentThread.can_reply?)이 아니면 저장하지 않는다.
    # 비스칼라(Array/Hash) parent_id도 strong params에서 걸러져 루트가 되지 않도록 invalid_parent로 거부한다.
    # 저장 여부는 persisted?로, 답글 대상 오류는 invalid_parent?로 확인한다.
    #: (Article article, user: User, body: String?, parent_id: untyped, ?raw_parent_id: untyped) -> Post
    def create(article, user:, body:, parent_id:, raw_parent_id: nil)
      post = article.posts.build(body:, user:, post_type: :comment, status: :published, published_at: Time.current)
      if raw_parent_id.present? && parent_id.blank?
        return mark_invalid_parent(post)
      end
      return post.tap(&:save) if parent_id.blank?

      parent = article.posts.comments.kept.find_by(id: parent_id)
      if parent && CommentThread.can_reply?(parent.depth)
        post.parent = parent
        post.save
      else
        mark_invalid_parent(post)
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

    private

    #: (Post post) -> Post
    def mark_invalid_parent(post)
      post.validate
      post.errors.add(:parent_id, :invalid)
      post
    end
  end
end
