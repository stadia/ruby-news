# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class PostsController < ApplicationController
  include RateLimiting
  include PostViewing

  before_action :authenticate_user!, only: [ :create ]
  # 인증 뒤에 포맷을 본다. 위 `before_action`이 전역 `authenticate_user!`를
  # 다시 등록해 체인 끝으로 옮기므로, concern을 먼저 include하면 미인증 JSON
  # 요청이 401 대신 406을 받는다.
  include WebOnlyFormats
  rate_limit to: 20, within: 1.hour, by: :rate_limit_key, with: :render_rate_limit_error, unless: :rate_limit_exempt?, only: :create

  def show
    post = Post.where.not(post_type: :blog).includes(POST_SHOW_INCLUDES).find_by!(slug: params[:id])
    render_post_show(post)
  end

  def create
    @post = current_user.posts.build(post_params)
    @post.post_type = :short
    @post.status = :published
    @post.published_at ||= Time.current

    return create_detail_reply if params[:return_to_post].present?

    @post.body = PostMentions.with_parent_mention(body: @post.body, parent_id: @post.parent_id)

    respond_to do |format|
      if @post.save
        format.turbo_stream { render Views::Posts::CreateTurboStream.new(post: @post) }
        format.html { redirect_to feed_path }
      else
        format.turbo_stream { render Views::Posts::CreateTurboStream.new(post: @post), status: :unprocessable_entity }
        format.html { redirect_to feed_path, alert: "포스트 작성에 실패했습니다." }
      end
    end
  end

  private

  def create_detail_reply
    root = detail_reply_root
    @post.article = root.article if root.article_id.present?
    if @post.errors.empty?
      @post.body = PostMentions.with_parent_mention(body: @post.body, parent_id: @post.parent_id)
    end

    if @post.errors.empty? && @post.save
      destination = root.blog? ? user_profile_blog_post_path(username: root.user.username, slug: root) : post_path(root)
      redirect_to destination, status: :see_other
    else
      render_post_show(root, reply_post: @post, status: :unprocessable_entity)
    end
  end

  def detail_reply_root
    parent = Post.find_by(id: @post.parent_id)
    # 부모가 삭제돼도 공개 root에서 입력을 복구한다. 저장은 허용하지 않는다.
    root = published_thread_root(parent || Post.visible.find(params[:return_to_post]))
    # 임의의 다른 스레드로 돌아가지 않도록 공개 root와 대조한다.
    raise ActiveRecord::RecordNotFound unless root.id.to_s == params[:return_to_post].to_s
    raise ActiveRecord::RecordNotFound if parent && !parent.published?

    unless rendered_in_thread?(parent)
      @post.errors.add(:base, I18n.t("posts.reply_parent_unavailable"))
      # 스레드에 그려지지 않는 대상 아래에는 inline 폼을 열 수 없다. 입력을 원문 폼으로
      # 돌려주고 parent_id도 root로 바꾸므로, 다시 보내면 원문 댓글이 된다.
      @post.parent_id = root.id
    end
    root
  end

  def rendered_in_thread?(parent)
    return false if parent.nil?

    PostReplies.in_visible_thread?(parent)
  end

  def render_rate_limit_error
    if request.format.symbol == :html && params[:return_to_post].present?
      @post = current_user.posts.build(post_params.merge(post_type: :short, status: :published))
      root = detail_reply_root
      @post.errors.add(:base, I18n.t("posts.rate_limit_exceeded"))
      render_post_show(root, reply_post: @post, status: :too_many_requests)
    else
      super
    end
  end

  def post_params
    params.expect(post: [ :body, :parent_id, :tag_list ])
  end
end
