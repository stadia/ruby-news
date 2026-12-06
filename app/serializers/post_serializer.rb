# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 피드·글 스레드 API의 글 항목. params: liked_ids·boosted_ids·boosters_by_post_id·viewer(로그인 사용자, 없으면 nil).
class PostSerializer
  include Alba::Resource
  attributes :id, :body, :post_type, :status,
             :created_at, :updated_at,
             :likes_count, :boosts_count,
             :title, :depth, :parent_id, :published_at, :children_count

  # slug 도입 전 글은 slug가 비어 있다. to_param은 그때 id를 돌려주고, friendly.find도 id로 찾는다.
  attribute :slug, &:to_param

  attribute :liked do |post|
    params[:liked_ids]&.include?(post.id) || false
  end

  attribute :boosted do |post|
    params[:boosted_ids]&.include?(post.id) || false
  end

  # 이름 → username → 원격 actor 이름 → 기본값 순으로 표시 이름을 고른다(빈 문자열도 다음 후보로 넘긴다).
  attribute :author_name do |post|
    PostSerializer.display_author_name(post)
  end

  attribute :author_host do |post|
    post.author_host
  end

  attribute :author_avatar_url do |post|
    post.author_avatar_url
  end

  attribute :article_slug do |post|
    post.article&.to_param
  end

  attribute :parent_slug do |post|
    post.parent&.to_param
  end

  # 부스트한 사람의 표시 이름. null은 부스트 아님, 이름이 비면 ""(SPA가 대체 문구를 쓴다).
  attribute :boosted_by do |post|
    booster = params[:boosters_by_post_id]&.dig(post.id)
    booster && (booster.name.presence || "")
  end

  attribute :media_attachments do |post|
    post.media_attachments
  end

  attribute :permalink do |post|
    routes = Rails.application.routes.url_helpers
    user = post.user
    post.blog? && user ? routes.user_profile_blog_post_path(username: user.username, slug: post) : routes.post_path(post)
  end

  # 로컬 회원은 프로필(/@username), 원격 작성자는 Rails actor 화면으로 잇는다.
  attribute :author_username do |post|
    post.user&.username
  end

  attribute :author_actor_path do |post|
    actor = post.fedipub_actor
    "/actors/#{actor.id}" if post.user.nil? && actor
  end

  # 로컬 actor의 주소는 entity(User)를 읽으므로 user.fedipub_actor(inverse로 user가 붙음)를 먼저 쓴다.
  attribute :author_address do |post|
    (post.user&.fedipub_actor || post.fedipub_actor)&.at_address
  end

  attribute :parent_author_name do |post|
    parent = post.parent
    PostSerializer.display_author_name(parent) if parent
  end

  # 저장 시 정제된 본문을 렌더 시점에 화면과 같은 규칙으로 한 번 더 정제한다(SEC-02).
  attribute :body_html do |post|
    helpers = ActionController::Base.helpers
    if post.blog?
      helpers.sanitize(post.body.to_s, scrubber: BlogBody::SCRUBBER)
    else
      helpers.sanitize(post.body.to_s, tags: HtmlSanitizable::ALLOWED_TAGS)
    end
  end

  attribute :summary do |post|
    post.blog_summary if post.blog?
  end

  attribute :tags do |post|
    post.tags.map(&:name)
  end

  attribute :article do |post|
    article = post.article
    { slug: article.to_param, title: article.display_title } if article
  end

  attribute :owned do |post|
    viewer = params[:viewer]
    viewer.present? && post.user_id == viewer.id
  end

  class << self
    #: (Post post) -> String
    def display_author_name(post)
      post.user&.name.presence || post.user&.username.presence || post.fedipub_actor&.name.presence || I18n.t("posts.post_card.unknown_author")
    end
  end
end
