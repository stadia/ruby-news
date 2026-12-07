# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 블로그 관리 화면(/account/blog)의 목록과 삭제·복원·영구 삭제.
# 연합 부수효과(Delete/Undo)는 Post의 discard·undiscard·destroy 콜백이 맡는다.
class Api::V1::BlogPostsController < Api::V1::BaseController
  before_action :set_post, only: %i[destroy undiscard permanent]
  before_action :authorize_owner!, only: %i[destroy undiscard permanent]

  rescue_from Discard::RecordNotDiscarded, Discard::RecordNotUndiscarded do
    render json: { error: "not_found" }, status: :not_found
  end

  rescue_from ActiveRecord::RecordNotDestroyed do
    render json: { error: "unprocessable_content" }, status: :unprocessable_content
  end

  def index
    posts = current_user.posts.blog.includes(:user)
    render json: {
      drafts: serialize(posts.draft.kept.order(updated_at: :desc, id: :desc)),
      published: serialize(posts.published.kept.order(published_at: :desc, id: :desc)),
      trash: serialize(posts.discarded.order(updated_at: :desc, id: :desc))
    }
  end

  def destroy
    @post.discard!
    render json: { id: @post.to_param }
  end

  def undiscard
    @post.undiscard!
    render json: { id: @post.to_param }
  end

  def permanent
    @post.destroy!
    render json: { id: @post.to_param }
  end

  private

  #: (untyped) -> untyped
  def serialize(scope)
    BlogPostListItemSerializer.new(scope).to_h
  end

  # 삭제는 살아 있는 글만, 복원·영구 삭제는 휴지통 글만 대상이다(상태가 다르면 404).
  def set_post
    scope = action_name == "destroy" ? Post.blog.kept : Post.blog.discarded
    @post = scope.find_by!(slug: BlogSlug.lookup_key(params[:id]))
  end

  def authorize_owner!
    render json: { error: "forbidden" }, status: :forbidden unless @post.user_id == current_user.id
  end
end
