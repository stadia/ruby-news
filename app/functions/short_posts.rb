# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 답글이 아닌 새 단문 작성 규칙. 글 작성 API(Api::V1::PostsController)가 쓴다.
# 인증·레이트 리밋·파라미터 추출·응답 형식은 컨트롤러가 맡는다. 멘션과 태그는 다루지 않는다.
module ShortPosts
  class << self
    # 검증 실패면 errors가 찬 저장 안 된 Post를 돌려준다.
    #: (user: User, body: String?) -> Post
    def create(user:, body:)
      user.posts.build(post_type: :short, status: :published, published_at: Time.current, body:).tap(&:save)
    end
  end
end
