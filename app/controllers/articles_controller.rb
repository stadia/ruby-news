# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 목록·검색·등록·상세 HTML은 SPA 셸(web/)이 그린다. 여기에는 상세의 `.md` 표현만 남는다.
class ArticlesController < ApplicationController
  include WebOnlyFormats
  # show는 respond_to로 `.md`(text/markdown) 표현을 정식 제공한다.
  # JSON 분기는 없으므로 그쪽은 respond_to가 알아서 406으로 끊는다.
  skip_before_action :ensure_web_format, only: %i[show]

  skip_before_action :authenticate_user!, only: %i[ show ]

  before_action :set_article, only: %i[ show ]

  # HTML 상세는 SPA 셸이 그린다. 여기서는 .md(text/markdown) 표현만 제공하고,
  # 확장자 .html 등으로 들어온 HTML 요청은 SPA 상세 경로로 보낸다.
  def show
    respond_to do |format|
      format.html { redirect_to article_path(@article), status: :moved_permanently }
      format.md { render markdown: @article }
    end
  end

  private
    def set_article
      id = params[:id]
      return head :bad_request if id.blank?

      @article = Article.kept.friendly.find(id)
    end
end
