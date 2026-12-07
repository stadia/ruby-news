# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 블로그 관리 화면(/account/blog)의 목록과 삭제·복원·영구 삭제, 편집기의 조회·생성·저장·발행.
# 연합 부수효과(Delete/Undo 등)는 Post의 콜백이 맡는다.
class Api::V1::BlogPostsController < Api::V1::BaseController
  before_action :set_post, only: %i[show update publish destroy undiscard permanent]
  before_action :authorize_owner!, only: %i[show update publish destroy undiscard permanent]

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

  def show
    render json: BlogPostEditorSerializer.new(@post).to_h
  end

  # 편집기의 첫 자동저장. 제목이 비면 "제목 없는 초안"으로 채운다.
  def create
    post = current_user.posts.new(blog_post_params)
    post.post_type = :blog
    post.status = :draft
    post.title = I18n.t("posts.blog.untitled_draft") if post.title.blank?

    if post.save
      render json: { id: post.to_param, saved_at: saved_at }, status: :created
    else
      render_errors(post)
    end
  end

  def update
    if @post.update(blog_post_params)
      render json: { id: @post.to_param, saved_at:, permalink: BlogPostEditorSerializer.permalink(@post) }
    else
      render_errors(@post)
    end
  end

  # post가 없으면 저장값으로 발행한다. slug는 첫 발행에서 바뀔 수 있어 발행 뒤 주소를 돌려준다.
  def publish
    @post.assign_attributes(blog_post_params) if params[:post].present?
    @post.publish!
    render json: { id: @post.to_param, permalink: BlogPostEditorSerializer.permalink(@post) }
  rescue ActiveRecord::RecordInvalid
    render_errors(@post)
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

  # 조회·저장·발행·삭제는 살아 있는 글만, 복원·영구 삭제는 휴지통 글만 대상이다(상태가 다르면 404).
  def set_post
    scope = %w[undiscard permanent].include?(action_name) ? Post.blog.discarded : Post.blog.kept
    @post = scope.find_by!(slug: BlogSlug.lookup_key(params[:id]))
  end

  # tag_list는 편집 UI에 없어 받지 않는다.
  def blog_post_params
    params.expect(post: %i[title body])
  end

  #: () -> String
  def saved_at
    l(Time.current, format: :short)
  end

  #: (Post) -> void
  def render_errors(post)
    render json: { errors: post.errors.full_messages }, status: :unprocessable_content
  end

  def authorize_owner!
    render json: { error: "forbidden" }, status: :forbidden unless @post.user_id == current_user.id
  end
end
