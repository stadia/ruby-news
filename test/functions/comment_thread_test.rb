# frozen_string_literal: true

require "test_helper"

class CommentThreadTest < ActiveSupport::TestCase
  # Post 레코드 없이 트리 규칙만 검증한다(parent_id, created_at만 쓴다).
  Node = Struct.new(:id, :parent_id, :created_at)

  def node(id, parent_id, minutes_ago)
    Node.new(id, parent_id, minutes_ago.minutes.ago)
  end

  test "루트는 최신순, 답글은 오래된 순으로 depth와 함께 평탄화한다" do
    old_root = node(1, nil, 30)
    new_root = node(2, nil, 10)
    reply_late = node(3, 1, 5)
    reply_early = node(4, 1, 20)
    nested = node(5, 4, 1)

    entries = CommentThread.flatten([ old_root, new_root, reply_late, reply_early, nested ])

    assert_equal [ 2, 1, 4, 5, 3 ], entries.map { |e| e.comment.id }
    assert_equal [ 0, 0, 1, 2, 1 ], entries.map(&:depth)
  end

  test "부모가 목록에 없는 답글은 표시하지 않는다" do
    orphan = node(9, 999, 1)

    assert_empty CommentThread.flatten([ orphan ])
  end

  test "tree는 댓글 → 자식 트리 Hash를 돌려준다" do
    root = node(1, nil, 10)
    child = node(2, 1, 5)

    assert_equal({ root => { child => {} } }, CommentThread.tree([ root, child ]))
  end
end
