# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

require "schema_dot_org/news_article"
require "schema_dot_org/breadcrumb_list"
require "schema_dot_org/creative_work"

# SPA가 대체하는 경로의 <head> 메타데이터를 값 객체로 만든다.
# - SPA 셸(SpaController#show)은 ivar로 옮겨 기존 Layout::MetaTags /
#   Layout::StructuredData가 렌더링한다.
# - meta 계약 API(Api::V1::MetaController)는 JSON으로 직렬화한다.
# request·url helper·I18n이 필요해 함수 모듈이 아닌 컨트롤러 concern이다.
module SpaMeta
  include Pagy::Method
  include SpaPostMeta
  include SpaProfileMeta

  Page = Data.define(
    :title, :description, :keywords, :robots_noindex,
    :og_type, :og_image, :og_article, :news_article, :breadcrumbs,
    :extra_json_ld, :preload_image, :blog_posting, :fediverse_creator
  )
  # 셸 <head>의 <link rel="preload" as="image"> 값. SPA 히어로 <img>와 같은 srcset·sizes다.
  PreloadImage = Data.define(:srcset, :sizes)
  HERO_SIZES = "(min-width: 1024px) 66vw, 100vw"
  # 제목만 있는 셸의 I18n 키(description 없음; 로그인 전용 화면과 로그인·가입·재설정·확인·계정 편집 화면).
  TITLE_ONLY_PAGES = { "new" => "articles.new.title", "feed" => "activities.feed.title", "blog_manage" => "posts.blog.manage_title", "blog_new" => "posts.blog.edit_title", "blog_edit" => "posts.blog.edit_title",
                      "login" => "sessions.new.title", "signup" => "users.new.title", "password_new" => "passwords.new.heading", "password_edit" => "passwords.edit.heading", "confirmation_new" => "devise.confirmations.new.title", "account_edit" => "users.edit.title", "account_password" => "users.password.title", "oauth_signup" => "users.oauth_signup.heading" }.freeze
  # SPA는 page를 u32로 읽는다.
  SEARCH_PAGE_MAX = 4_294_967_295

  private

  # SPA 경로 하나에 대한 Page. 해당 없는 경로면 nil.
  # 기사·글 상세에서 글이 없거나 볼 수 없으면, 프로필에서 사용자가 없으면 ActiveRecord::RecordNotFound를 그대로 올린다.
  # 글 상세는 찾은 스레드를 @spa_post_thread에 남긴다(셸이 블로그 slug 표준 URL 301에 쓴다).
  # search·page는 셸만 넘긴다(검색 결과 ItemList). meta API는 검색을 돌리지 않는다.
  #: (String path, ?search: String?, ?page: untyped) -> SpaMeta::Page?
  def spa_meta_for(path, search: nil, page: nil)
    route = begin
      Rails.application.routes.recognize_path(path, method: :get)
    rescue ActionController::RoutingError
      return
    end
    action = spa_page_action(route)
    # .md·.json 같은 포맷 경로는 SPA가 대체하지 않는 별도 응답이다.
    return if action.nil? || route.key?(:format)

    id, keyword, username, slug = spa_route_values(route) || return

    return spa_listing_meta(t(TITLE_ONLY_PAGES.fetch(action))) if TITLE_ONLY_PAGES.key?(action)

    case action
    when "home" then spa_home_meta
    # 성공 여부는 쿼리 success로만 정한다(meta API는 쿼리를 받지 않아 실패 제목이다).
    when "oauth_result" then spa_listing_meta(OauthResult.page_title(provider: route[:provider], success: params[:success] == "true"))
    when "show" then spa_article_meta(Article.kept.friendly.find(id))
    when "index" then spa_index_meta(search, page)
    when "others" then spa_listing_meta(t("articles.others.title"), description: t("articles.others.description"))
    # 정적 문서는 문서마다 description이 다르다.
    when "about", "privacy_policy", "terms" then spa_listing_meta(t(:title, scope: [ :home, action ]), description: t(:description, scope: [ :home, action ]))
    when "tag" then spa_listing_meta(t("articles.tagged.title", tag: keyword), description: t("articles.tagged.description", tag: keyword))
    when "post", "blog_post" then spa_post_meta(spa_find_post_thread(id:, username:, slug:))
    when "profile" then spa_profile_meta(User.find_by!(username: username.to_s), tab: route[:tab])
    end
  end

  # recognize_path는 퍼센트 디코딩한 값을 바이너리로 돌려준다. 잘못된 UTF-8·제어문자는 DB/I18n에서 터지므로 nil로 거른다.
  #: (Hash[Symbol, untyped] route) -> Array[untyped]?
  def spa_route_values(route)
    values = route.values_at(:id, :keyword, :username, :slug).map { |v| v&.dup&.force_encoding(Encoding::UTF_8) }
    values unless values.compact.any? { |v| !v.valid_encoding? || v.match?(/[[:cntrl:]]/) }
  end

  # 기사 경로의 articles 액션 이름. SPA 셸 라우트(spa#show)는 spa_page로 같은 이름을 넘긴다.
  #: (Hash[Symbol, untyped] route) -> String?
  def spa_page_action(route)
    case route[:controller]
    when "spa" then route[:spa_page]
    when "articles" then route[:action]
    end
  end

  # @page_description은 nil이어도 항상 대입한다. Layout::MetaTags는 이 ivar가 있는지로 구분해
  # nil이면 description 태그를 내지 않고, 대입하지 않은 Rails 화면만 사이트 설명으로 폴백한다.
  #: (SpaMeta::Page page) -> void
  def assign_spa_meta(page)
    @robots_noindex = page.robots_noindex
    @page_title = page.title
    @page_description = page.description
    @page_keywords = page.keywords
    @og_type = page.og_type
    @og_image = page.og_image
    @og_article = page.og_article
    @news_article = page.news_article
    @breadcrumbs = page.breadcrumbs
  end

  # description이 nil이면 셸과 SPA 모두 description 태그를 내지 않는다. 화면 목적과 다른
  # 사이트 공통 설명을 반복해 붙이지 않기 위해서다(#1199). 홈만 사이트 설명을 쓴다.
  #: (String title, ?description: String?) -> SpaMeta::Page
  def spa_listing_meta(title, description: nil)
    Page.new(
      title:, description:, keywords: nil, robots_noindex: false,
      og_type: "website", og_image: nil, og_article: nil, news_article: nil, breadcrumbs: nil,
      extra_json_ld: [], preload_image: nil, blog_posting: nil, fediverse_creator: nil
    )
  end

  # 검색 셸의 Ruby-News 탭은 그 페이지 검색 결과를 ItemList로 낸다(/api/v1/articles/search와 같은 Articles::Search).
  # 범위 밖 페이지와 결과 0건은 ItemList를 내지 않는다.
  # ItemList는 부가 정보라 검색이 DB 오류로 실패해도 셸은 내보낸다(SPA가 오류와 재시도를 보여 준다).
  # 그 셸은 @spa_meta_degraded로 표시해 공개 캐시하지 않는다.
  #: (String? search, untyped page) -> SpaMeta::Page
  def spa_index_meta(search, page)
    meta = spa_listing_meta(t("articles.index.title"), description: t("articles.index.description"))
    return meta if search.nil? || params[:source] == "google"

    page = spa_search_page(page)
    articles = begin
      Articles::Search.index_html(search:, pagy: ->(rel) { pagy(:offset, rel, page:) }).articles
    rescue ActiveRecord::ActiveRecordError => e
      Rails.error.report(e, handled: true)
      @spa_meta_degraded = true
      return meta
    end
    return meta if articles.empty?

    meta.with(extra_json_ld: [ Articles::ItemListSchema.payload(name: t("articles.index.item_list_name"), urls: articles.map { article_url(it) }).to_h ])
  end

  # SPA parse_page와 같은 규칙: u32 범위의 1 이상 10진 정수 문자열만 페이지로 읽고 나머지는 1이다.
  # 두 쪽이 다르면 셸 ItemList와 화면이 서로 다른 페이지가 된다(예: "2abc").
  #: (untyped raw) -> Integer
  def spa_search_page(raw)
    page = raw.is_a?(String) && raw.match?(/\A\+?\d+\z/) ? raw.to_i : 1
    page.between?(1, SEARCH_PAGE_MAX) ? page : 1
  end

  # 홈 셸은 히어로 preload와 ItemList를 위해 응답할 때 홈 기사를 조회한다(/api/v1/home과 같은 HomeFeed).
  # WebSite·발행 주체·ItemList는 extra_json_ld로만 내보낸다(Layout::StructuredData는 news_article·breadcrumbs ivar만 렌더한다).
  #: () -> SpaMeta::Page
  def spa_home_meta
    featured = HomeFeed.featured
    articles = featured + HomeFeed.latest(excluding: featured.map(&:id))
    schemas = [ WebSiteSchema.for(base_url: request.base_url), PublisherSchema.for(Hosts.locale_for_host(request.host)) ]
    extra_json_ld = schemas.map { |o| { "@context" => "https://schema.org" }.merge(o.to_json_struct) }
    if articles.any?
      extra_json_ld << Articles::ItemListSchema.payload(name: t("home.index.item_list_name"), urls: articles.map { article_url(it) }).to_h
    end

    spa_listing_meta(t("home.index.title"), description: t("layout.default_description"))
      .with(extra_json_ld:, preload_image: spa_hero_preload(featured.first))
  end

  #: (Article? article) -> SpaMeta::PreloadImage?
  def spa_hero_preload(article)
    thumbnail = article&.thumbnail
    return unless thumbnail&.attached?

    card, hero = %i[card hero].map { Thumbnails.variant_url(thumbnail, it) }
    PreloadImage.new(srcset: "#{card} 600w, #{hero} 1200w", sizes: HERO_SIZES)
  end

  #: (Article article) -> SpaMeta::Page
  def spa_article_meta(article)
    title = article.display_title
    description = article.summary_key_preview
    tags = article.tags.map(&:name)
    og_image = rails_blob_url(article.thumbnail, disposition: "inline") if article.thumbnail.attached?
    og_article = {
      published_time: article.published_at&.iso8601,
      modified_time: article.updated_at.iso8601,
      tag: tags.presence
    }.compact

    Page.new(
      title:,
      description:,
      keywords: (tags.join(",") if tags.any?),
      # 현재 로케일(.jp=ja) 번역이 없으면 한국어 원문으로 폴백된 상태이므로,
      # 검색/AI에 "한국어를 일본어로" 노출하지 않도록 noindex 처리한다.
      robots_noindex: !article.available_in?(I18n.locale),
      og_type: "article",
      og_image:,
      og_article:,
      news_article: (spa_news_article_schema(article, title:, description:, og_image:, og_article:) if title.present?),
      breadcrumbs: SchemaDotOrg.make_breadcrumbs([
        { name: t("layout.nav.home"), url: root_url },
        { name: t("articles.index.heading"), url: articles_url },
        { name: title }
      ]),
      extra_json_ld: [],
      preload_image: nil,
      blog_posting: nil,
      fediverse_creator: nil
    )
  end

  #: (Article article, title: String, description: String?, og_image: String?, og_article: Hash[Symbol, untyped]) -> SchemaDotOrg::NewsArticle
  def spa_news_article_schema(article, title:, description:, og_image:, og_article:)
    # publisher(발행 주체)는 쿠키·사용자 로케일이 아니라 실제 요청 호스트로
    # 결정한다. in_language는 실제 렌더 콘텐츠 언어이므로 I18n.locale을 쓴다.
    publisher = PublisherSchema.for(Hosts.locale_for_host(request.host))
    attrs = {
      headline: title,
      description:,
      url: article_url(article),
      date_published: og_article[:published_time],
      date_modified: og_article[:modified_time],
      in_language: I18n.locale == :ja ? "ja-JP" : "ko-KR",
      is_based_on: article.url,
      translation_of_work: SchemaDotOrg::CreativeWork.new(url: article.url),
      # 음성 비서가 읽을 핵심 영역: 헤드라인(h1)과 본문 요약 블록(#article-detail-body, web/src/components/article_summary.rs)
      speakable: SchemaDotOrg::SpeakableSpecification.new(css_selector: [ "h1", "#article-detail-body" ]),
      author: publisher,
      publisher: publisher
    }
    attrs[:image] = og_image if og_image
    SchemaDotOrg::NewsArticle.new(**attrs)
  end
end
