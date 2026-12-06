# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 블로그 편집기로 넘길 작성창 본문을 캐시에 잠깐 보관하는 규칙.
# 본문을 URL에 싣지 않으려 사용자별 키 아래에 두고, 꺼내면 지운다.
# 보관 API(Api::V1::BlogDraftsController)와 편집기(BlogPostsController)가 쓴다.
module BlogDrafts
  class << self
    # 쓰기에 실패하면(SolidCache는 raise 대신 false를 돌려준다) nil이다.
    #: (user: User, body: String) -> String?
    def stash(user:, body:)
      key = SecureRandom.hex(8)
      key if Rails.cache.write(cache_key(user, key), body, expires_in: 1.week)
    end

    # 보관 본문을 꺼내고 지운다. 빈 키는 ""(새 편집기), 보관본이 없으면(만료·소비·쓰기 실패) nil이다.
    # 동시 GET은 둘 다 읽을 수 있지만 사용자 자신의 본문이 자기 탭에 복제될 뿐이다.
    #: (user: User, key: String?) -> String?
    def take(user:, key:)
      return "" if key.blank?

      cache_key = cache_key(user, key)
      body = Rails.cache.read(cache_key)
      Rails.cache.delete(cache_key) unless body.nil?
      body
    end

    private

    # 보관한 계정만 읽도록 사용자 id로 이름공간을 나눈다(키 추측 방어).
    #: (User, String) -> String
    def cache_key(user, key) = "blog_draft:#{user.id}:#{key}"
  end
end
