# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 글 스레드 API(짧은 글·블로그)의 공통 응답 `{ root, replies, can_reply }`.
module PostThreadRendering
  extend ActiveSupport::Concern

  private

  # replies는 root를 뺀 스레드를 [created_at, id] 순으로 담는다. can_reply는 root 발행 여부다(로그인 여부는 SPA가 /account로 안다).
  #: (PostThreads::Loaded loaded) -> Hash[Symbol, untyped]
  def thread_json(loaded)
    root = loaded.root
    serializer_params = { liked_ids: loaded.liked_ids, boosted_ids: loaded.boosted_ids, viewer: current_user }
    {
      root: PostSerializer.new(root, params: serializer_params).serializable_hash,
      replies: PostSerializer.new((loaded.posts - [ root ]).sort_by { |p| [ p.created_at, p.id ] }, params: serializer_params).serializable_hash,
      can_reply: root.published? && (root.article_id.blank? || root.article&.kept? == true)
    }
  end
end
