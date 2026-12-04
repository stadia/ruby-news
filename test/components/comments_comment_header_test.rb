# frozen_string_literal: true

require "test_helper"

class CommentsCommentHeaderTest < ActiveSupport::TestCase
  Node = Struct.new(:id, :parent_id, :created_at)

  # 목록(CommentThread.flatten)이 숨기는 댓글은 배지 수에도 넣지 않는다. 댓글 API·SPA와 같은 수다.
  test "부모가 지워진 답글은 배지 수에서 뺀다" do
    root = Node.new(1, nil, 2.minutes.ago)
    reply = Node.new(2, 1, 1.minute.ago)
    orphans = [ Node.new(3, 99, 1.minute.ago), Node.new(4, 99, Time.current) ]

    assert_equal "2", render_badge_text([ root, reply, *orphans ])
  end

  test "MAX_DEPTH를 넘는 깊은 답글은 배지 수에서 뺀다" do
    root = Node.new(1, nil, 3.minutes.ago)
    reply = Node.new(2, 1, 2.minutes.ago)
    grandchild = Node.new(3, 2, 1.minute.ago)

    assert_equal "2", render_badge_text([ root, reply, grandchild ])
  end

  test "부모가 지워진 답글만 있으면 배지 수는 0이다" do
    orphans = [ Node.new(3, 99, 1.minute.ago), Node.new(4, 99, Time.current) ]

    assert_equal "0", render_badge_text(orphans)
  end

  private

  def render_badge_text(comments)
    html = ApplicationController.render(Components::Comments::CommentHeader.new(comments:), layout: false)
    Nokogiri::HTML5.fragment(html).at_css(".ml-2").text.strip
  end
end
