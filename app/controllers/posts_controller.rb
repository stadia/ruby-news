# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class PostsController < ApplicationController
  include RateLimiting
  include PostViewing

  before_action :authenticate_user!, only: [ :new, :create, :destroy ]
  # 인증 뒤에 포맷을 본다. 위 `before_action`이 전역 `authenticate_user!`를
  # 다시 등록해 체인 끝으로 옮기므로, concern을 먼저 include하면 미인증 JSON
  # 요청이 401 대신 406을 받는다.
  include WebOnlyFormats
  before_action :set_article, only: [ :new, :create, :destroy ], if: :article_scoped_request?
  before_action :set_post, only: [ :destroy ]
  rate_limit to: 20, within: 1.hour, by: :rate_limit_key, with: :render_rate_limit_error, unless: :rate_limit_exempt?, only: :create

  def show
    post = Post.where.not(post_type: :blog).includes(POST_SHOW_INCLUDES).find_by!(slug: params[:id])
    render_post_show(post)
  end

  # 하위 호환용 최상위 댓글 작성 화면(comment_url, deprecated). SPA·HTML 모두 인라인 폼을 사용한다.
  def new
    render Views::Posts::NewComment.new(article: @article, comment: Post.new)
  end

  def create
    if @article
      create_article_comment
    else
      create_standalone_post
    end
  end

  def destroy
    unless ArticleComments.deletable_by?(@post, current_user)
      respond_to do |format|
        format.html { redirect_back fallback_location: root_path, alert: "권한이 없습니다." }
        format.turbo_stream { head :unauthorized }
      end
      return
    end

    @article = @post.article
    @post.destroy

    if @article
      load_article_comments
      respond_to do |format|
        format.html { redirect_to @article, notice: "댓글이 삭제되었습니다." }
        format.turbo_stream { render "posts/destroy_article_comment" }
      end
    else
      respond_to do |format|
        format.html { redirect_to feed_path, notice: "포스트가 삭제되었습니다." }
        format.turbo_stream
      end
    end
  end

  private

  def article_scoped_request?
    params[:article_id].present?
  end

  def create_article_comment
    attrs = article_comment_params
    raw_parent_id = params[:post][:parent_id]
    @post = ArticleComments.create(@article, user: current_user, body: attrs[:body], parent_id: attrs[:parent_id], raw_parent_id:)
    saved = @post.persisted?
    respond_to do |format|
      format.html do
        if saved
          # SPA 셸은 flash를 렌더링하지 않는다. 새 목록에서 등록된 댓글을 바로 보여 준다.
          redirect_to article_path(@article, anchor: "comments")
        else
          render Views::Posts::NewComment.new(article: @article, comment: @post), status: :unprocessable_content
        end
      end
      format.turbo_stream do
        load_article_comments
        render "posts/create_article_comment", status: saved ? :ok : :unprocessable_content
      end
    end
  end

  def create_standalone_post
    @post = current_user.posts.build(post_params)
    @post.post_type = :short
    @post.status = :published
    @post.published_at ||= Time.current

    return create_detail_reply if params[:return_to_post].present?

    @post.body = reply_body_with_mention(body: @post.body, parent_id: @post.parent_id)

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

  def create_detail_reply
    root = detail_reply_root
    @post.article = root.article if root.article_id.present?
    if @post.errors.empty?
      @post.body = reply_body_with_mention(body: @post.body, parent_id: @post.parent_id)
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

  # build_thread는 공개된 자식만 따라 내려가므로, 대상과 조상이 모두 공개일 때만 그려진다.
  def rendered_in_thread?(parent)
    return false if parent.nil?

    !parent.self_and_ancestors.where.not(id: Post.visible.select(:id)).exists?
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

  def set_article
    @article = Article.kept.find_by(slug: params[:article_id]) || Article.kept.find_by(id: params[:article_id])
    raise ActiveRecord::RecordNotFound if @article.nil?
  end

  def set_post
    @post = Post.find_by!(slug: params[:id])
  end

  def load_article_comments
    @comments = @article.posts.comments.kept.includes(:user)
  end

  def article_comment_params
    params.expect(post: [ :body, :parent_id ])
  end

  def post_params
    params.expect(post: [ :body, :parent_id, :tag_list ])
  end

  def reply_body_with_mention(body:, parent_id:)
    return body if parent_id.blank? || !Post.new(body: body).visible_body?

    parent = Post.includes(:user, :fedipub_actor).find_by(id: parent_id)
    actor = parent&.user&.fedipub_actor || parent&.fedipub_actor
    return body if actor.nil? || actor.profile_url.blank?

    return body if body.to_s.include?(actor.profile_url)

    mention_candidates = [ actor.short_at_address, actor.at_address ].compact.uniq

    mention_candidates.each do |mention_text|
      next unless body.to_s.include?(mention_text)

      return body.to_s.sub(mention_text, mention_link_for(actor, mention_text))
    end

    "#{mention_link_for(actor, default_mention_text_for(actor))} #{body}".strip
  end

  def mention_link_for(actor, text)
    helpers.link_to(text, actor.profile_url).to_s
  end

  def default_mention_text_for(actor)
    actor.local? ? actor.short_at_address : actor.at_address
  end
end
