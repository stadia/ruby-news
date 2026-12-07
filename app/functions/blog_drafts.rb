# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 블로그 편집기로 넘길 작성창 본문을 캐시에 잠깐 보관하는 규칙.
# 본문을 URL에 싣지 않으려 사용자별 키 아래에 두고 TTL(1주)로 만료시킨다.
# GET 재시도·첫 저장 실패 뒤 새로고침에서도 본문이 유실되지 않도록 조회 시 삭제하지 않는다.
# 보관 API(Api::V1::BlogDraftsController)가 쓴다.
module BlogDrafts
  class << self
    # 쓰기에 실패하면(SolidCache는 raise 대신 false를 돌려준다) nil이다.
    #: (user: User, body: String) -> String?
    def stash(user:, body:)
      key = SecureRandom.hex(8)
      key if Rails.cache.write(cache_key(user, key), body, expires_in: 1.week)
    end

    # 보관 본문을 읽는다(삭제하지 않고 TTL 만료에 맡긴다). 보관본이 없으면 nil이다.
    #: (user: User, key: String?) -> String?
    def read(user:, key:)
      return "" if key.blank?

      Rails.cache.read(cache_key(user, key))
    end

    private

    # 보관한 계정만 읽도록 사용자 id로 이름공간을 나눈다(키 추측 방어).
    #: (User, String) -> String
    def cache_key(user, key) = "blog_draft:#{user.id}:#{key}"
  end
end
