# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class Api::V1::PostsController < Api::V1::BaseController
  include PostThreadRendering
  include RateLimiting

  skip_before_action :authenticate_user!, only: :show
  # 기사 댓글 API·단문 작성과 scope("posts")를 맞춰 시간당 20건을 합산한다.
  rate_limit to: 20, within: 1.hour, scope: "posts", by: :rate_limit_key, with: :render_rate_limited, unless: :rate_limit_exempt?, only: :create

  # params[:id]는 slug다. 블로그 글은 404(블로그 경로가 따로 있다).
  def show
    render json: thread_json(PostThreads.find_short(slug: params[:id], viewer: current_user))
  end

  def create
    # params.expect를 먼저 평가해 post가 해시가 아닌 요청을 500 대신 400으로 막는다.
    attrs = params.expect(post: [ :body, :parent_id ])
    post =
      if attrs.key?(:parent_id)
        parent_id = attrs[:parent_id].presence
        raise PostReplies::InvalidParent if parent_id.nil?

        PostReplies.create(user: current_user, parent_id:, body: attrs[:body])
      else
        ShortPosts.create(user: current_user, body: attrs[:body])
      end
    if post.persisted?
      render json: { post: PostSerializer.new(post, params: { viewer: current_user }).serializable_hash }, status: :created
    else
      render json: { error: "validation_failed", messages: post.errors.full_messages }, status: :unprocessable_content
    end
  rescue PostReplies::InvalidParent
    render json: { error: "invalid_parent" }, status: :unprocessable_content
  end

  # params[:id]는 id 또는 slug다. 블로그 글만 지운다(soft delete).
  def destroy
    post = Post.blog.kept.friendly.find(params[:id])
    raise ActiveRecord::RecordNotFound unless PostThreads.viewable?(post, current_user)
    return render json: { error: "forbidden" }, status: :forbidden unless post.user_id == current_user.id

    post.discard!
    # 블로그 목록은 아직 Rails 화면이라 세션 쿠키 요청이면 서버 flash로 삭제 알림을 넘긴다.
    flash[:notice] = I18n.t("posts.blog.deleted") unless bearer_request?
    render json: { id: post.id }
  rescue Discard::RecordNotDiscarded
    render json: { error: "not_found" }, status: :not_found
  end

  private

  #: () -> void
  def render_rate_limited
    render json: { error: "rate_limited", message: I18n.t("posts.rate_limit_exceeded") }, status: :too_many_requests
  end
end
