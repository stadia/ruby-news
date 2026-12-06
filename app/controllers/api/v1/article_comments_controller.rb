# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA 기사 화면의 댓글 작성·삭제 API. 생성·권한 규칙은 ArticleComments와 공유한다.
class Api::V1::ArticleCommentsController < Api::V1::BaseController
  include RateLimiting

  before_action :authenticate_user!
  before_action :set_article
  # Api::V1::PostsController(단문 작성) scope("posts")와 맞춰 댓글·단문 작성 한도(시간당 20건)를 합산한다.
  rate_limit to: 20, within: 1.hour, scope: "posts", by: :rate_limit_key, with: :render_rate_limit_error, unless: :rate_limit_exempt?, only: :create

  def create
    # comment_params(params.expect)를 먼저 평가해 post가 해시가 아닌 요청을 500 대신 400으로 막는다.
    attrs = comment_params
    raw_parent_id = params[:post][:parent_id]
    post = ArticleComments.create(@article, user: current_user, body: attrs[:body], parent_id: attrs[:parent_id], raw_parent_id:)
    parent = post.parent
    if post.persisted?
      render json: { post: serialize(post, depth: parent ? parent.depth + 1 : 0) }, status: :created
    elsif ArticleComments.invalid_parent?(post)
      render_invalid_parent
    else
      render json: { error: "validation_failed", messages: post.errors.full_messages }, status: :unprocessable_content
    end
  end

  def destroy
    post = @article.posts.comments.kept.find(params[:id])
    return render json: { error: "forbidden" }, status: :forbidden unless ArticleComments.deletable_by?(post, current_user)

    post.destroy!
    render json: { id: post.id }
  end

  private

  #: () -> void
  def set_article
    @article = Article.kept.friendly.find(params[:article_id])
  end

  #: () -> ActionController::Parameters
  def comment_params
    params.expect(post: [ :body, :parent_id ])
  end

  #: () -> void
  def render_invalid_parent
    render json: { error: "invalid_parent" }, status: :unprocessable_content
  end

  #: (Post post, depth: Integer) -> Hash[untyped, untyped]
  def serialize(post, depth:)
    CommentSerializer.new(post, params: { depths: { post.id => depth }, viewer: current_user }).serializable_hash
  end
end
