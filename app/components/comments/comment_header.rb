# typed: true
# frozen_string_literal: true

class Components::Comments::CommentHeader < Components::Base
  include PhlexIcons

  def initialize(comments:)
    @comments = comments
  end

  def view_template
    Hero::ChatBubbleOvalLeftEllipsis(variant: :outline, class: "w-6 h-6 mr-2 text-info-text")
    plain t("comments.comment_header.title")
    # 목록에 보이는 댓글만 센다(부모가 지워진 답글 제외). 댓글 API·SPA 배지와 같은 수다.
    render RubyUI::Badge.new(variant: :blue, class: "ml-2") { CommentThread.flatten(@comments).size.to_s }
  end
end
