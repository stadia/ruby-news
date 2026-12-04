# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 댓글 트리 규칙: 루트는 최신순, 답글은 오래된 순(같은 시각이면 id 순).
# 부모가 목록에 없는 답글(삭제된 부모의 자식)은 표시하지 않는다.
# HTML 댓글 목록(Components::Comments::Comments)·헤더 배지(CommentHeader)와 댓글 API가 같은 순서·깊이·표시 기준을 쓴다.
module CommentThread
  # 표시하는 최대 depth. 답글은 루트(depth 0)에만 달 수 있어 화면에는 depth 1까지만 나온다.
  MAX_DEPTH = 1

  Entry = Data.define(:comment, :depth)

  class << self
    #: (Array[untyped] comments) -> Hash[untyped, untyped]
    def tree(comments)
      subtree(comments.group_by(&:parent_id), nil)
    end

    # MAX_DEPTH를 넘는 댓글은 HTML 화면처럼 제외한다.
    #: (Array[untyped] comments) -> Array[CommentThread::Entry]
    def flatten(comments)
      walk(tree(comments), 0)
    end

    #: (Integer depth) -> bool
    def can_reply?(depth)
      depth < MAX_DEPTH
    end

    private

    #: (Hash[untyped, Array[untyped]] grouped, untyped parent_id) -> Hash[untyped, untyped]
    def subtree(grouped, parent_id)
      nodes = (grouped[parent_id] || []).sort_by { |c| [ c.created_at, c.id ] }
      nodes.reverse! if parent_id.nil?
      nodes.each_with_object({}) { |comment, tree| tree[comment] = subtree(grouped, comment.id) }
    end

    #: (Hash[untyped, untyped] tree, Integer depth) -> Array[CommentThread::Entry]
    def walk(tree, depth)
      return [] if depth > MAX_DEPTH

      tree.flat_map { |comment, children| [ Entry.new(comment:, depth:) ] + walk(children, depth + 1) }
    end
  end
end
