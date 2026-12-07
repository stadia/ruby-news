# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

require "schema_dot_org/blog_posting"

# SpaMeta의 글 상세(/posts/:id, /@user/blog/:slug) 부분. SpaMeta가 include한다.
module SpaPostMeta
  # BlogPosting articleBody에 넣는 본문 텍스트 상한.
  BLOG_ARTICLE_BODY_LENGTH = 500
  # meta description 문자 수 상한(160자). 연합우주 요약(BLOG_SUMMARY_LENGTH)과 따로 둔다.
  DESCRIPTION_LENGTH = 160
  # 공백이 앞쪽에만 있는 CJK 본문이 극단적으로 짧게 잘리지 않도록 단어 경계 최소 길이를 둔다.
  DESCRIPTION_MIN_LENGTH = 80

  private

  # 찾은 스레드를 @spa_post_thread에 남긴다(셸이 블로그 slug 표준 URL 301에 쓴다).
  # 없거나 볼 수 없으면 ActiveRecord::RecordNotFound.
  #: (id: String?, username: String?, slug: String?) -> PostThreads::Loaded
  def spa_find_post_thread(id:, username:, slug:)
    @spa_post_thread = if id
      PostThreads.find_short(slug: id, viewer: current_user)
    else
      PostThreads.find_blog(username: username.to_s, slug: slug.to_s, viewer: current_user)
    end
  end

  # 글 상세. 짧은 글은 제목과 본문 발췌, 블로그는 article OG(원격 인스턴스 프리뷰 카드용)에 BlogPosting을 더한다.
  # 초안 미리보기(작성자 본인)는 noindex이고 BlogPosting을 내지 않는다.
  # .jp(ja)의 한국어 전용 블로그 글은 열람은 유지하되 noindex, follow로 .dev 원본만 검색 노출되게 한다(#1198).
  # 본문이 비어 있으면 description을 내지 않는다(사이트 공통 설명을 붙이지 않는다, #1199).
  #: (PostThreads::Loaded loaded) -> SpaMeta::Page
  def spa_post_meta(loaded)
    post = loaded.post
    root = loaded.root
    base_title = root.blog? ? (root.title.presence || t("posts.show.title")) : t("posts.show.title")
    korean_only_ja = post.korean_only_blog? && I18n.locale == :ja
    robots_noindex = !post.published? || korean_only_ja
    # 본문 평문은 한 번만 만들어 짧은 글 발췌·블로그 요약·BlogPosting 본문에 함께 쓴다.
    plain_text = post.blog_plain_text
    description = spa_post_description(plain_text)
    meta = spa_listing_meta(base_title, description: description.presence).with(robots_noindex:)
    return meta unless post.blog?

    og_image = spa_blog_og_image(post)
    og_article = {
      # 발행일이 비어 있으면 SPA 화면처럼 작성일로 대신한다(BlogPosting은 datePublished가 필수다).
      published_time: (post.published_at || post.created_at).iso8601,
      modified_time: post.updated_at.iso8601,
      tag: post.tag_list.presence
    }.compact
    meta.with(
      title: post.title.presence || meta.title,
      description:,
      og_type: "article",
      og_image:,
      og_article:,
      blog_posting: (spa_blog_posting_schema(post, plain_text:, description:, og_image:, og_article:, korean_only_ja:) if post.published?)
    )
  end

  # shortcut: 공백이 드문 CJK 본문은 단어 경계 결과가 DESCRIPTION_MIN_LENGTH 미만이면 157자 하드컷으로 폴백한다.
  #: (String plain_text) -> String
  def spa_post_description(plain_text)
    return plain_text if plain_text.length <= DESCRIPTION_LENGTH

    by_word = plain_text.truncate(DESCRIPTION_LENGTH, separator: " ")
    by_word.length >= DESCRIPTION_MIN_LENGTH ? by_word : plain_text.truncate(DESCRIPTION_LENGTH)
  end

  # 본문 첫 이미지를 카드 썸네일로 쓴다. 없으면 레이아웃 기본 이미지로 폴백한다.
  #: (Post post) -> String?
  def spa_blog_og_image(post)
    src = Nokogiri::HTML5.fragment(post.body.to_s).at_css("img")&.[]("src")
    return if src.blank?

    URI.join(request.base_url, src).to_s
  rescue URI::Error
    nil
  end

  #: (Post post, plain_text: String, description: String, og_image: String?, og_article: Hash[Symbol, untyped], korean_only_ja: bool) -> SchemaDotOrg::BlogPosting?
  def spa_blog_posting_schema(post, plain_text:, description:, og_image:, og_article:, korean_only_ja:)
    user = post.user
    return unless user

    attrs = {
      headline: post.title,
      description:,
      article_body: plain_text.truncate(BLOG_ARTICLE_BODY_LENGTH),
      url: user_profile_blog_post_url(username: user.username, slug: post),
      date_published: og_article[:published_time],
      date_modified: og_article[:modified_time],
      in_language: (I18n.locale != :ja || korean_only_ja) ? "ko-KR" : "ja-JP",
      author: SchemaDotOrg::Person.new(name: user.name.presence || user.username, url: user_profile_url(user)),
      publisher: PublisherSchema.for(Hosts.locale_for_host(request.host))
    }
    attrs[:image] = og_image if og_image
    SchemaDotOrg::BlogPosting.new(**attrs)
  end
end
