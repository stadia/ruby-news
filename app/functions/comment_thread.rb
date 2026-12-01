# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 댓글 트리 규칙: 루트는 최신순, 답글은 오래된 순.
# HTML 댓글 목록(Components::Comments::Comments)과 댓글 API가 같은 순서를 쓴다.
module CommentThread
  Entry = Data.define(:comment, :depth)

  class << self
    #: (Array[untyped] comments) -> Hash[untyped, untyped]
    def tree(comments)
      subtree(comments.group_by(&:parent_id), nil)
    end

    #: (Array[untyped] comments) -> Array[CommentThread::Entry]
    def flatten(comments)
      walk(tree(comments), 0)
    end

    private

    #: (Hash[untyped, Array[untyped]] grouped, untyped parent_id) -> Hash[untyped, untyped]
    def subtree(grouped, parent_id)
      nodes = (grouped[parent_id] || []).sort_by(&:created_at)
      nodes.reverse! if parent_id.nil?
      nodes.each_with_object({}) { |comment, tree| tree[comment] = subtree(grouped, comment.id) }
    end

    #: (Hash[untyped, untyped] tree, Integer depth) -> Array[CommentThread::Entry]
    def walk(tree, depth)
      tree.flat_map { |comment, children| [ Entry.new(comment:, depth:) ] + walk(children, depth + 1) }
    end
  end
end
