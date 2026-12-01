# typed: true
# frozen_string_literal: true

class Components::Comments::Comments < Components::Base
  include Phlex::Rails::Helpers::TurboFrameTag

  def initialize(article:, comments:)
    @article = article
    @comments = comments.to_a
    @comments_tree = CommentThread.tree(@comments)
  end

  def view_template
    turbo_frame_tag("comments") do
      div(class: "space-y-4", id: "comments_list") do
        if @comments.any?
          render_tree(@comments_tree)
        end
      end
    end
  end

  private

  def render_tree(tree, depth: 0)
    view_context.safe_join(tree.map do |comment, children|
      render(Components::Comments::Comment.new(comment:, article: @article, depth:, children:))
    end)
  end
end
