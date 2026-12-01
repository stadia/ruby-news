# frozen_string_literal: true

require "test_helper"

class CommentThreadTest < ActiveSupport::TestCase
  # Post 레코드 없이 트리 규칙만 검증한다(id, parent_id, created_at만 쓴다).
  Node = Struct.new(:id, :parent_id, :created_at)

  def node(id, parent_id, minutes_ago)
    Node.new(id, parent_id, minutes_ago.minutes.ago)
  end

  test "루트는 최신순, 답글은 오래된 순으로 depth와 함께 평탄화한다" do
    old_root = node(1, nil, 30)
    new_root = node(2, nil, 10)
    reply_late = node(3, 1, 5)
    reply_early = node(4, 1, 20)

    entries = CommentThread.flatten([ old_root, new_root, reply_late, reply_early ])

    assert_equal [ 2, 1, 4, 3 ], entries.map { |e| e.comment.id }
    assert_equal [ 0, 0, 1, 1 ], entries.map(&:depth)
  end

  test "flatten은 HTML 화면처럼 MAX_DEPTH를 넘는 댓글을 내보내지 않는다" do
    root = node(1, nil, 30)
    reply = node(2, 1, 20)
    nested = node(3, 2, 10)

    entries = CommentThread.flatten([ root, reply, nested ])

    assert_equal [ 1, 2 ], entries.map { |e| e.comment.id }
    assert entries.all? { |e| e.depth <= CommentThread::MAX_DEPTH }
  end

  test "created_at이 같으면 id 순서로 정렬이 결정된다" do
    at = 10.minutes.ago
    roots = [ Node.new(2, nil, at), Node.new(1, nil, at) ]
    replies = [ Node.new(4, 1, at), Node.new(3, 1, at) ]

    assert_equal [ 2, 1, 3, 4 ], CommentThread.flatten(roots + replies).map { |e| e.comment.id }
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
