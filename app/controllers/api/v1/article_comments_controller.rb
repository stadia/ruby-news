# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA 기사 화면의 댓글 작성·삭제. HTML 화면(PostsController#create·#destroy)과 같은 규칙(rate_limit scope 공유)에
# 답글 대상 검증을 더한다: 같은 기사에서 CommentThread.can_reply?를 만족하는 댓글에만 답글을 단다.
class Api::V1::ArticleCommentsController < Api::V1::BaseController
  include RateLimiting

  before_action :authenticate_user!
  before_action :set_article
  rate_limit to: 20, within: 1.hour, scope: "posts", by: :rate_limit_key, with: :render_rate_limit_error, unless: :rate_limit_exempt?, only: :create

  def create
    parent = find_parent
    return render json: { error: "invalid_parent" }, status: :unprocessable_content if parent.is_a?(Symbol)

    post = @article.posts.build(body: comment_params[:body], parent:, post_type: :comment, status: :published,
                                published_at: Time.current, user: current_user)
    if post.save
      render json: { post: serialize(post, depth: parent ? parent.depth + 1 : 0) }, status: :created
    else
      render json: { error: "validation_failed", messages: post.errors.full_messages }, status: :unprocessable_content
    end
  end

  def destroy
    post = @article.posts.comments.kept.find(params[:id])
    return render json: { error: "forbidden" }, status: :forbidden unless post.user_id == current_user.id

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

  # parent_id가 없으면 nil, 스칼라가 아니거나 답글을 달 수 없는 대상이면 :invalid.
  #: () -> (Post | Symbol)?
  def find_parent
    raw_parent_id = params.dig(:post, :parent_id)
    parent_id = comment_params[:parent_id]
    return :invalid if raw_parent_id.present? && parent_id.blank?
    return if parent_id.blank?

    parent = @article.posts.comments.kept.find_by(id: parent_id)
    parent && CommentThread.can_reply?(parent.depth) ? parent : :invalid
  end

  #: (Post post, depth: Integer) -> Hash[untyped, untyped]
  def serialize(post, depth:)
    CommentSerializer.new(post, params: { depths: { post.id => depth }, viewer: current_user }).serializable_hash
  end
end
