# typed: true
# frozen_string_literal: true

# 최상위 댓글 작성 화면. 기사 상세가 SPA로 옮겨 간 뒤 댓글 폼만 서버 화면에 남긴다.
class Views::Posts::NewComment < Views::Base
  include Phlex::Rails::Helpers::ContentFor

  def initialize(article:, comment:)
    @article = article
    @comment = comment
  end

  def view_template
    content_for :title, t("posts.new_comment.title", title: @article.display_title)

    section(class: "max-w-2xl mx-auto py-12 px-4 sm:px-6") do
      render RubyUI::Heading.new(level: 1, class: "mb-6 text-2xl font-bold text-content") { @article.display_title }
      render Components::Comments::CommentForm.new(article: @article, comment: @comment, turbo: false)
      p(class: "mt-4 text-sm") do
        a(href: article_path(@article, anchor: "comments"), class: "text-link hover:text-link-hover") { t("posts.new_comment.back") }
      end
    end
  end
end
