# frozen_string_literal: true
# rbs_inline: enabled

require "test_helper"

class SpaControllerTest < ActionDispatch::IntegrationTest
  test "기사 상세는 SPA 셸에 기사 meta와 JSON-LD를 주입한다" do
    get "/articles/#{articles(:ruby_article).slug}"

    assert_response :success
    assert_includes response.body, %(src="/spa-assets/news-spa-test.js")
    assert_select "title", articles(:ruby_article).display_title
    assert_select %(meta[property="og:type"][content="article"])
    assert_match(/"@type":\s*"NewsArticle"/, response.body)
    refute_includes response.body, "<!--HEAD-->"
  end

  test "제목의 백슬래시 시퀀스를 치환 패턴으로 해석하지 않는다" do
    title = %q(C:\path \' \0 \\ end)
    article = articles(:ruby_article)
    article.update_columns(title_ko: title)

    get "/articles/#{article.slug}"

    assert_response :success
    assert_select "title", title
    assert_select %(meta[property="og:title"][content=?]), title
  end

  test "셸의 viewport는 하나만 남는다" do
    get "/articles"

    assert_select %(meta[name="viewport"]), count: 1
  end

  # 목록마다 목적에 맞는 설명을 내고, 고유 설명이 없는 화면은 사이트 공통 설명을 붙이지 않는다(#1199).
  { "ruby-news.dev" => :ko, "ruby-news.jp" => :ja }.each do |host, locale|
    test "#{locale} 홈은 사이트 설명을 유지한다" do
      host! host
      HomeFeed.stub(:featured, []) { HomeFeed.stub(:latest, []) { get "/" } }

      assert_select 'meta[name="description"]', count: 1
      assert_select 'meta[name="description"][content=?]', I18n.t("layout.default_description", locale:)
    end

    {
      "/articles" => [ "articles.index.description", {} ],
      "/others" => [ "articles.others.description", {} ],
      "/tag/active_record" => [ "articles.tagged.description", { tag: "active_record" } ]
    }.each do |path, (key, options)|
      test "#{locale} #{path}는 목록 고유 설명을 낸다" do
        host! host
        get path

        expected = I18n.t(key, locale:, **options)

        assert_not_equal I18n.t("layout.default_description", locale:), expected
        assert_select 'meta[name="description"]', count: 1
        assert_select 'meta[name="description"][content=?]', expected
        assert_select 'meta[property="og:description"][content=?]', expected
      end
    end

    test "#{locale} 작성자 블로그 목록은 공통 설명을 붙이지 않는다" do
      host! host
      get "/@john/blog"

      assert_select 'meta[name="description"]', count: 0
      assert_select 'meta[property="og:description"]', count: 0
      assert_select 'meta[name="twitter:description"]', count: 0
    end
  end

  test "기사 상세는 기사 요약을 설명으로 낸다" do
    article = articles(:ruby_article)
    get "/articles/#{article.slug}"

    assert_select 'meta[name="description"]', count: 1
    assert_select 'meta[name="description"][content=?]', article.summary_key_preview
  end

  test "html lang을 요청 locale로 바꾼다" do
    host! "ruby-news.jp"
    get "/articles"

    assert_includes response.body, %(<html lang="ja">)
  end

  test "셸은 요청 호스트에 맞는 방문 계측 태그를 렌더링한다" do
    {
      "ruby-news.dev" => "GT-NBXPFCDJ",
      "RUBY-NEWS.DEV" => "GT-NBXPFCDJ",
      "ruby-news.jp" => "GT-MR4H3BPD"
    }.each do |host, id|
      host! host
      get "/articles"

      assert_select "script[src=?]", "https://www.googletagmanager.com/gtag/js?id=#{id}"
      assert_includes response.body, "gtag('config', '#{id}')"
    end
  end

  test "로컬·미리보기·별칭 호스트 셸에서는 운영 Google 태그를 로드하지 않는다" do
    %w[localhost www.ruby-news.dev preview.ruby-news.dev].each do |host|
      host! host
      get "/articles"

      assert_response :success
      assert_select 'script[src*="googletagmanager.com"]', count: 0
      refute_includes response.body, "gtag('config'"
    end
  end

  test "번역이 없는 일본어 기사 셸은 noindex를 설정한다" do
    host! "ruby-news.jp"
    article = articles(:ruby_article)
    article.update_columns(title_ja: nil, summary_key_ja: nil, summary_body_ja: nil)

    get article_path(article)

    assert_response :success
    assert_select 'meta[name="robots"][content="noindex, follow"]'
  end

  test "목록·others·태그 경로를 셸로 응답한다" do
    [ "/articles", "/others", "/tag/ruby", "/tag/ruby-3.4" ].each do |path|
      get path

      assert_response :success, path
      assert_includes response.body, "news-spa-test.js", path
    end
  end

  test "검색어가 있는 목록도 SPA 셸이 응답한다" do
    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [])) do
      get "/articles", params: { search: "ruby" }
    end

    assert_response :success
    assert_includes response.body, "news-spa-test.js"
    refute_includes response.body, "<!--HEAD-->"
    assert_select "title", I18n.t("articles.index.title")
  end

  test "검색 셸은 그 페이지 검색 결과로 ItemList JSON-LD를 낸다" do
    ids = [ articles(:korean_content_article).id, articles(:ruby_article).id ]

    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: ids)) do
      get "/articles", params: { search: "itemlistprobe" }
    end

    item_list = item_list_json_ld

    assert_equal I18n.t("articles.index.item_list_name"), item_list["name"]
    assert_equal ids.map { article_url(Article.find(it)) }, item_list["itemListElement"].pluck("url")
  end

  test "전문 검색 107건은 동점이어도 API와 검색 셸에서 같은 순서로 끝까지 탐색한다" do
    ids = insert_search_candidates(count: 107)
    # 동일 발행일(id 동점 정렬)과 발행일 NULL(NULLS LAST)을 섞어 페이지 경계 일치를 검증한다.
    Article.where(id: ids.first(5)).update_all(published_at: Time.utc(2026, 1, 1))
    Article.where(id: ids.last(3)).update_all(published_at: nil)
    term = "paginationprobe"
    PgSearch::Document.insert_all!(ids.map { |id| { searchable_type: "Article", searchable_id: id, content: term } })
    PgSearch::Document.where(content: term).update_all("tsvector_content_tsearch = to_tsvector('korean', content)")

    RubyLLM.stub(:embed, ->(*) { raise StandardError, "offline" }) do
      seen = (1..8).flat_map do |page|
        get "/api/v1/articles/search", params: { q: term, page: }
        result = response.parsed_body
        slugs = result["articles"].pluck("slug")

        assert_response :success
        assert_equal 107, result["count"]
        assert_equal 8, result["pages"]
        assert_equal page == 8 ? 2 : 15, slugs.size

        get "/articles", params: { search: term, page: }

        assert_equal slugs.map { |slug| article_url(slug) }, item_list_json_ld["itemListElement"].pluck("url")
        slugs
      end
      expected = Article.where(id: ids).order(Arel.sql("published_at DESC NULLS LAST"), id: :desc).pluck(:slug)

      assert_equal expected.values_at(50, 100), seen.values_at(50, 100)
      assert_equal expected, seen

      get "/api/v1/articles/search", params: { q: term, page: 9 }

      assert_equal({ "count" => 107, "pages" => 8, "articles" => [] }, response.parsed_body.slice("count", "pages", "articles"))

      get "/articles", params: { search: term, page: 9 }

      assert_nil item_list_json_ld
    end
  end

  test "검색 셸의 ItemList는 page 매개변수의 페이지 기사다" do
    ids = insert_search_candidates(count: 20)

    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: ids)) do
      # 벡터 전용 결과에 ruby_article_doc이 섞이지 않게 한다.
      get "/articles", params: { search: "itemlistprobe", page: 2 }
    end

    assert_equal ids.last(5).map { article_url(Article.find(it)) }, item_list_json_ld["itemListElement"].pluck("url")
  end

  test "숫자가 아닌 page는 1페이지, 범위 밖 page는 ItemList가 없다" do
    ids = insert_search_candidates(count: 20)

    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: ids)) do
      # SPA parse_page와 같은 규칙이다: "2abc"·" 2"·"0"·u32를 넘는 수는 모두 1페이지다.
      [ "abc", "2abc", " 2", "0", "4294967296" ].each do |page|
        get "/articles", params: { search: "itemlistprobe", page: }

        assert_response :success
        assert_equal ids.first(15).map { article_url(Article.find(it)) }, item_list_json_ld["itemListElement"].pluck("url"), page
      end

      get "/articles", params: { search: "itemlistprobe", page: 999 }

      assert_response :success
      assert_nil item_list_json_ld
    end
  end

  test "Google 탭 검색 셸과 결과가 없는 검색 셸에는 ItemList가 없다" do
    Articles::HybridSearch.stub(:neighbors, ->(**) { flunk "Google 탭은 검색을 돌리지 않는다" }) do
      get "/articles", params: { search: "ruby", source: "google" }
    end

    assert_response :success
    assert_nil item_list_json_ld

    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [])) do
      get "/articles", params: { search: "missingprobe" }
    end

    assert_response :success
    assert_nil item_list_json_ld
  end

  test "공백뿐인 검색어는 일반 목록 셸이다" do
    Articles::HybridSearch.stub(:neighbors, ->(**) { flunk "빈 검색어는 검색을 돌리지 않는다" }) do
      [ "", "  " ].each do |search|
        get "/articles", params: { search: }

        assert_response :success
        assert_includes response.body, "news-spa-test.js"
        assert_nil item_list_json_ld
      end
    end
  end

  test "배열 검색어는 검색어가 아니라 일반 목록 셸이다" do
    Articles::HybridSearch.stub(:neighbors, ->(**) { flunk "배열 검색어로 검색을 돌리지 않는다" }) do
      get "/articles", params: { search: [ "ruby" ] }
    end

    assert_response :success
    assert_nil item_list_json_ld
  end

  test "검색이 DB 오류로 실패해도 ItemList 없는 셸을 내고 공개 캐시하지 않는다" do
    Articles::HybridSearch.stub(:neighbors, ->(**) { raise ActiveRecord::StatementInvalid, "canceling statement due to statement timeout" }) do
      get "/articles", params: { search: "ruby" }
    end

    assert_response :success
    assert_includes response.body, "news-spa-test.js"
    assert_nil item_list_json_ld
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test "flash가 있는 검색 셸은 공개 캐시하지 않는다" do
    sign_in_as users(:john)
    delete user_registration_path

    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [])) do
      get "/articles", params: { search: "ruby" }
    end

    assert_response :success
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test "비로그인 검색 셸은 공개 캐시하고 로그인 검색 셸은 공개 캐시하지 않는다" do
    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [])) do
      get "/articles", params: { search: "ruby" }

      assert_includes response.body, "news-spa-test.js"
      assert_includes response.headers["Cache-Control"], "public"
      assert_includes response.headers["Cache-Control"], "max-age=300"
      assert_includes response.headers["Vary"].to_s, "Cookie"
      assert_nil response.headers["Set-Cookie"]

      get "/articles", params: { search: "ruby", source: "google" }

      assert_includes response.headers["Cache-Control"], "public"

      sign_in_as users(:john)
      get "/articles", params: { search: "ruby" }

      refute_includes response.headers["Cache-Control"].to_s, "public"
    end
  end

  test "검색어 없는 목록 셸은 공개 캐시하지 않는다" do
    get "/articles"

    assert_response :success
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test "로그인한 사용자의 기사 등록 경로는 SPA 셸을 공개 캐시 없이 응답한다" do
    sign_in_as users(:john)
    get "/articles/new"

    assert_response :success
    assert_includes response.body, %(src="/spa-assets/news-spa-test.js")
    assert_select "title", I18n.t("articles.new.title")
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test "비로그인 기사 등록 경로는 로그인 화면으로 보내고 돌아올 경로를 저장한다" do
    get "/articles/new"

    assert_redirected_to new_user_session_path
    assert_equal "/articles/new", session["user_return_to"]
  end

  test "로그인한 사용자의 피드 경로는 SPA 셸을 공개 캐시 없이 응답한다" do
    sign_in_as users(:john)
    get "/feed"

    assert_response :success
    assert_includes response.body, %(src="/spa-assets/news-spa-test.js")
    assert_select "title", I18n.t("activities.feed.title")
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test "비로그인 피드 경로는 로그인 화면으로 보내고 돌아올 경로를 저장한다" do
    get "/feed"

    assert_redirected_to new_user_session_path
    assert_equal "/feed", session["user_return_to"]
  end

  test "로그인한 사용자의 블로그 관리 경로는 SPA 셸을 공개 캐시 없이 응답한다" do
    sign_in_as users(:john)
    get "/account/blog"

    assert_response :success
    assert_includes response.body, %(src="/spa-assets/news-spa-test.js")
    assert_select "title", I18n.t("posts.blog.manage_title")
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test "비로그인 블로그 관리 경로는 로그인 화면으로 보내고 돌아올 경로를 저장한다" do
    get "/account/blog"

    assert_redirected_to new_user_session_path
    assert_equal "/account/blog", session["user_return_to"]
  end

  test "로그인한 사용자의 블로그 새 글 경로는 SPA 셸을 공개 캐시 없이 응답한다" do
    sign_in_as users(:john)

    [ new_blog_post_path, new_blog_post_path(draft_key: "x") ].each do |path|
      get path

      assert_response :success
      assert_includes response.body, %(src="/spa-assets/news-spa-test.js")
      assert_select "title", I18n.t("posts.blog.edit_title")
      refute_includes response.headers["Cache-Control"].to_s, "public"
    end
  end

  test "본인 블로그 글 편집 경로는 SPA 셸을 공개 캐시 없이 응답한다" do
    sign_in_as users(:john)
    get edit_blog_post_path(posts(:blog_draft))

    assert_response :success
    assert_includes response.body, %(src="/spa-assets/news-spa-test.js")
    assert_select "title", I18n.t("posts.blog.edit_title")
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test "남의 블로그 글 편집 경로는 피드로 돌려보내고 alert를 남긴다" do
    sign_in_as users(:jane)
    get edit_blog_post_path(posts(:blog_draft))

    assert_redirected_to feed_path
    assert_equal I18n.t("posts.blog.forbidden"), flash[:alert]
  end

  test "한글 slug 편집 경로도 대소문자·NFD가 다른 slug로 글을 찾는다" do
    sign_in_as users(:john)
    draft = posts(:blog_draft)
    draft.update!(title: "Ruby 관리", body: "<p>본문</p>")
    draft.publish!

    get "/blog_posts/#{ERB::Util.url_encode("RUBY-관리".unicode_normalize(:nfd))}/edit"

    assert_response :success
  end

  test "휴지통 글의 편집 경로는 404다" do
    sign_in_as users(:john)
    posts(:blog_draft).discard

    get edit_blog_post_path(posts(:blog_draft))

    assert_response :not_found
  end

  test "없는 slug의 편집 경로는 404다" do
    sign_in_as users(:john)
    get "/blog_posts/no-such-slug/edit"

    assert_response :not_found
  end

  test "비로그인 블로그 편집기 경로는 로그인 화면으로 보내고 돌아올 경로를 저장한다" do
    [ new_blog_post_path, edit_blog_post_path(posts(:blog_draft)) ].each do |path|
      get path

      assert_redirected_to new_user_session_path
      assert_equal path, session["user_return_to"]
    end
  end

  test "Rails 블로그 편집기의 쓰기 라우트는 더 이상 없다(저장·발행은 /api/v1/blog_posts)" do
    [ [ :post, "/blog_posts" ], [ :patch, "/blog_posts/x" ], [ :patch, "/blog_posts/x/publish" ] ].each do |verb, path|
      assert_raises(ActionController::RoutingError, "#{verb} #{path}") do
        Rails.application.routes.recognize_path(path, method: verb)
      end
    end
  end

  test "기사 마크다운 응답은 기존 경로를 유지한다" do
    get "/articles/#{articles(:ruby_article).slug}.md"

    assert_response :success
    assert_equal "text/markdown", response.media_type
  end

  test "확장자 없이 Markdown을 요청해도 기존 표현을 반환한다" do
    get article_path(articles(:ruby_article)), headers: { "Accept" => "text/markdown" }

    assert_response :success
    assert_equal "text/markdown", response.media_type
  end

  test "셸 파일이 없으면 요청에 대해 빌드 안내와 함께 실패한다" do
    SpaController.stub(:shell_path, Rails.root.join("tmp/no-such-spa-index.html")) do
      error = assert_raises(SpaController::ShellError) { get "/articles" }

      assert_match(/trunk build/, error.message)
    end
  end

  test "셸 HEAD 마커가 없으면 부분 HTML을 반환하지 않는다" do
    SpaController.stub(:shell_path, StringIO.new("<html><head></head><body></body></html>")) do
      error = assert_raises(SpaController::ShellError) { get "/articles" }

      assert_includes error.message, "<!--HEAD-->"
    end
  end

  # 첫 진입에서 SPA가 config.json을 따로 받기 전까지 "로딩 중"을 그리지 않도록 셸에 설정을 싣는다(#1279).
  test "셸 head에 spa-config meta로 SPA 설정을 내린다" do
    get "/articles"

    assert_response :success
    content = css_select(%(head meta[name="spa-config"])).sole["content"]

    assert_equal JSON.parse(file_fixture("spa_config.json").read), JSON.parse(content)
    refute_includes response.body, "<루비>"
  end

  # 헤더가 /account 응답 전에 계정 항목 자리를 맞게 잡도록 로그인 여부만 알린다(공개 캐시는 비로그인 요청의 셸뿐이다).
  test "로그인한 요청의 셸에만 spa-session meta를 싣고 공개 캐시하지 않는다" do
    get "/"

    assert_select %(meta[name="spa-session"]), count: 0
    assert_includes response.headers["Cache-Control"], "public"

    sign_in users(:john)
    get "/"

    assert_equal "user", css_select(%(head meta[name="spa-session"])).sole["content"]
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test "SPA 설정 파일이 없으면 spa-config meta를 내지 않고 경고를 남긴다" do
    warnings = []

    Rails.logger.stub(:warn, ->(message) { warnings << message }) do
      SpaController.stub(:config_path, Rails.root.join("tmp/no-such-spa-config.json")) do
        get "/articles"
      end
    end

    assert_response :success
    assert_select %(meta[name="spa-config"]), count: 0
    assert_match(/no-such-spa-config\.json/, warnings.join("\n"))
  end

  # 설정은 부가 정보라 어떤 읽기 오류도 셸 응답을 500으로 만들지 않는다. SPA가 config.json을 직접 받는다.
  test "SPA 설정을 읽다 다른 시스템 오류가 나도 셸을 응답하고 meta만 뺀다" do
    unreadable = Object.new
    def unreadable.read = raise(Errno::EACCES, "spa config")

    SpaController.stub(:config_path, unreadable) do
      get "/articles"
    end

    assert_response :success
    assert_select %(meta[name="spa-config"]), count: 0
  end

  test "운영에서는 SPA 설정을 프로세스당 한 번만 읽는다" do
    reads = 0
    counting = Object.new
    counting.define_singleton_method(:read) do
      reads += 1
      '{"api_base":"/api/v1"}'
    end
    SpaController.remove_instance_variable(:@config_json) if SpaController.instance_variable_defined?(:@config_json)

    Rails.env.stub(:production?, true) do
      SpaController.stub(:config_path, counting) do
        2.times { assert_equal '{"api_base":"/api/v1"}', SpaController.config_json }
      end
    end

    assert_equal 1, reads
  ensure
    SpaController.remove_instance_variable(:@config_json) if SpaController.instance_variable_defined?(:@config_json)
  end

  test "SPA 설정이 JSON이 아니면 spa-config meta를 내지 않는다" do
    SpaController.stub(:config_path, StringIO.new("{")) do
      get "/articles"
    end

    assert_response :success
    assert_select %(meta[name="spa-config"]), count: 0
  end

  test "셸에 html lang 속성이 없으면 locale을 적용할 수 없어 실패한다" do
    SpaController.stub(:shell_path, StringIO.new("<html><head><!--HEAD--></head><body></body></html>")) do
      error = assert_raises(SpaController::ShellError) { get "/articles" }

      assert_includes error.message, "<html lang="
    end
  end

  test "삭제된 기사는 404" do
    get article_path(articles(:deleted_article))

    assert_response :not_found
  end

  test "잘못 인코딩된 기사 경로와 제어문자 태그는 셸을 반환하지 않는다" do
    get "/articles/%FF"

    assert_response :bad_request

    get "/tag/%00"

    assert_response :not_found
  end

  test "태그에 포함된 마크업을 제목에서 이스케이프한다" do
    get "/tag/%3Cscript%3E"

    assert_response :success
    # meta-tags 2.25부터 <title>에서 태그를 제거한다. 제목에 raw 태그가 없고 og:title은 이스케이프되면 된다.
    assert_no_match(/<script>/, css_select("title").text)
    assert_includes response.body, "&lt;script&gt;"
  end

  test "없는 기사는 404" do
    get "/articles/no-such-article"

    assert_response :not_found
  end

  test "루트는 홈 셸을 응답한다" do
    get root_path

    assert_response :success
    assert_includes response.body, "news-spa-test.js"
    assert_select "title", I18n.t("home.index.title")
  end

  test "홈 셸은 남은 flash를 지워 다음 Rails 화면에 나타나지 않게 한다" do
    sign_in_as users(:john)
    delete user_registration_path

    assert_redirected_to root_path

    get root_path

    assert_response :success

    get new_user_registration_path

    assert_response :success
    assert_empty flash
    refute_includes response.body, "계정이 삭제되었습니다."
  end

  test "flash가 있으면 셸 head에 spa-flash meta로 내린다" do
    sign_in_as users(:john)
    delete user_registration_path

    get root_path

    assert_response :success
    content = css_select(%(head meta[name="spa-flash"])).sole["content"]

    assert_equal [ { "type" => "notice", "message" => "계정이 삭제되었습니다." } ], JSON.parse(content)
  end

  test "flash가 없으면 spa-flash meta를 내지 않는다" do
    get root_path

    assert_response :success
    assert_select %(meta[name="spa-flash"]), count: 0
  end

  test "spa-flash meta는 따옴표·꺾쇠·앰퍼샌드를 속성 이스케이프하고 JSON으로 원문을 복원한다" do
    original = %(<b>"a" & 'b'</b>)

    SpaFlash.stub(:messages, [ SpaFlash::Message.new(type: "alert", message: original) ]) do
      get root_path
    end

    assert_response :success
    assert_equal [ { "type" => "alert", "message" => original } ], JSON.parse(css_select(%(meta[name="spa-flash"])).sole["content"])
    refute_includes response.body, "<b>"
  end

  test "Array 메시지는 쉼표로 잇고 빈 메시지는 뺀다" do
    flash_hash = ActionDispatch::Flash::FlashHash.new
    flash_hash[:alert] = %w[첫째 둘째]
    flash_hash[:notice] = ""
    flash_hash[:warning] = "주의"

    assert_equal(
      [ SpaFlash::Message.new(type: "alert", message: "첫째, 둘째"), SpaFlash::Message.new(type: "warning", message: "주의") ],
      SpaFlash.messages(flash_hash)
    )
  end

  test "flash가 있는 홈 셸은 공개 캐시하지 않는다" do
    sign_in_as users(:john)
    delete user_registration_path

    get root_path

    assert_response :success
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test "flash가 없는 비로그인 홈 셸은 Set-Cookie 없이 공개 캐시한다" do
    get root_path

    assert_includes response.headers["Cache-Control"], "public"
    assert_includes response.headers["Cache-Control"], "max-age=300"
    assert_includes response.headers["Vary"].to_s, "Cookie"
    assert_nil response.headers["Set-Cookie"]
  end

  test "검색어가 붙은 루트도 홈 셸이다" do
    get "/", params: { search: "ruby" }

    assert_response :success
    assert_includes response.body, "news-spa-test.js"
  end

  test "루트 셸은 WebSite·NewsMediaOrganization·ItemList JSON-LD를 한 번씩 낸다" do
    get root_path

    assert_response :success
    assert_equal 1, response.body.scan(/"@type":\s*"WebSite"/).size
    assert_equal 1, response.body.scan(/"@type":\s*"NewsMediaOrganization"/).size
    assert_equal 1, response.body.scan(/"@type":\s*"ItemList"/).size
    assert_match(/"@type":\s*"SearchAction"/, response.body)
    assert_includes response.body, "search_term_string"
  end

  test "대표 기사 썸네일이 있으면 히어로 preload 링크를 낸다" do
    article = Article.find(HomeFeed.featured.first.id) # without_toast로 읽은 레코드는 저장할 수 없다
    article.thumbnail.attach(io: Rails.root.join("public/apple-touch-icon.png").open, filename: "hero.png", content_type: "image/png")

    get root_path

    assert_response :success
    link = css_select(%(link[rel="preload"][as="image"][fetchpriority="high"])).sole

    assert_match(/\A\S+ 600w, \S+ 1200w\z/, link["imagesrcset"])
    assert_equal "(min-width: 1024px) 66vw, 100vw", link["imagesizes"]
  end

  test "썸네일이 없으면 preload 링크가 없다" do
    get root_path

    assert_response :success
    assert_select %(link[rel="preload"][as="image"]), count: 0
  end

  test "로그인 루트 셸은 공개 캐시하지 않는다" do
    sign_in_as users(:john)
    get root_path

    assert_response :success
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test "루트 JSON 요청은 406이다" do
    get root_path, as: :json

    assert_response :not_acceptable
  end

  # config.x(Configuration::Custom)의 미설정 키는 nil이 아니라 빈 OrderedOptions(truthy)를 돌려준다.
  # 테스트 밖(development·production)에서 기본 public 경로로 떨어지는지 아래 두 테스트로 고정한다.
  test "SPA 설정 경로 설정이 없으면 public/spa-assets/config.json을 쓴다" do
    unset = Rails::Application::Configuration::Custom.new

    Rails.configuration.stub(:x, -> { unset }) do
      assert_equal Rails.public_path.join("spa-assets/config.json"), SpaController.config_path
    end
  end

  test "셸 경로 설정이 없으면 public/spa-assets/index.html을 쓴다" do
    unset = Rails::Application::Configuration::Custom.new

    Rails.configuration.stub(:x, -> { unset }) do
      assert_equal Rails.public_path.join("spa-assets/index.html"), SpaController.shell_path
    end
  end

  # 짧은 글은 고유 설명을 낼 수 있어 본문 발췌를 쓴다(SNS·연합우주 링크 카드, #1199).
  test "짧은 글은 본문 발췌를 설명으로 낸다" do
    post = posts(:short_with_article)
    get post_path(post)

    assert_select 'meta[name="description"]', count: 1
    assert_select 'meta[name="description"][content=?]', post.blog_plain_text
    assert_select 'meta[property="og:description"][content=?]', post.blog_plain_text
  end

  { "/feed" => "피드", "/articles/new" => "기사 등록", "/account/blog" => "블로그 관리", "/blog_posts/new" => "블로그 새 글" }.each do |path, label|
    test "로그인 전용 #{label} 셸은 공통 설명을 붙이지 않는다" do
      sign_in_as users(:john)
      get path

      assert_select 'meta[name="description"]', count: 0
      assert_select 'meta[property="og:description"]', count: 0
    end
  end

  test "description을 정하지 않은 Rails 화면은 사이트 설명으로 폴백한다" do
    get lookup_actors_path

    assert_select 'meta[name="description"][content=?]', I18n.t("layout.default_description")
  end

  test "짧은 글은 SPA 셸에 글 제목을 넣고 공개 캐시하지 않는다" do
    get post_path(posts(:short_with_article))

    assert_response :success
    assert_includes response.body, "news-spa-test.js"
    assert_select "title", I18n.t("posts.show.title")
    assert_no_match(/"@type":\s*"BlogPosting"/, response.body)
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test "블로그 답글 주소에서도 root 블로그의 페이지 제목을 유지한다" do
    blog = posts(:blog_published)
    reply = Post.create!(body: "<p>블로그 답글</p>", user: users(:jane), parent: blog)

    get post_path(reply)

    assert_response :success
    assert_select "title", blog.title
  end

  test "블로그 경로의 짧은 글과 짧은 글 경로의 블로그는 404다" do
    get post_path(posts(:blog_published))

    assert_response :not_found
  end

  test "없는 글은 404다" do
    get "/posts/no-such-post"

    assert_response :not_found
  end

  # Rails 글 상세(posts#show)를 지웠으므로 점이 든 경로는 어떤 라우트에도 닿지 않는다.
  test "점이 든 글 경로는 404다" do
    slug = posts(:short_with_article).slug
    %w[json html md].each do |ext|
      get "/posts/#{slug}.#{ext}"

      assert_response :not_found
    end
  end

  # 검색 결과 스니펫 상한(160자)을 넘지 않게 연합우주 요약(280자)과 따로 자른다(OpenSEO meta-description-too-long).
  test "긴 블로그 글의 설명은 160자 안에서 단어 경계로 자른다" do
    blog = posts(:blog_published)
    words = Array.new(80) { |i| "단어#{i}" }
    blog.update!(body: "<p>#{words.join(' ')}</p>")

    get user_profile_blog_post_path(username: blog.user.username, slug: blog)

    description = css_select('meta[name="description"]').sole["content"]
    body = description.delete_suffix("...")

    assert_operator description.length, :<=, 160
    assert_operator description.length, :>, 140
    assert_equal words.first(body.split.size).join(" "), body, "단어 중간에서 자르지 않는다: #{description}"
    assert_equal description, css_select('meta[property="og:description"]').sole["content"]
  end

  test "앞쪽에만 공백이 있는 긴 CJK 본문은 단어 경계가 너무 짧으면 160자 하드컷으로 폴백한다" do
    blog = posts(:blog_published)
    blog.update!(body: "<p>Ruby 3.4 #{'新機能' * 80}</p>")

    get user_profile_blog_post_path(username: blog.user.username, slug: blog)

    description = css_select('meta[name="description"]').sole["content"]

    assert_equal 160, description.length
    assert description.start_with?("Ruby 3.4 新機能")
    assert description.end_with?("...")
  end

  test "블로그 셸은 글 제목·article OG를 넣고 공개 캐시하지 않는다" do
    blog = posts(:blog_published)
    # 공백 없는 본문은 157자 + "..." 하드컷 폴백으로 고정된다.
    blog.update!(body: %(<p>#{"가" * 600}</p><img src="/uploads/cover.png">))

    get user_profile_blog_post_path(username: blog.user.username, slug: blog)

    assert_response :success
    assert_select "title", blog.title
    assert_select %(meta[property="og:type"][content="article"])
    assert_select %(meta[property="og:description"][content=?]), "#{"가" * 157}..."
    assert_select %(meta[property="og:image"][content="http://www.example.com/uploads/cover.png"])
    assert_select %(meta[property="article:published_time"][content=?]), blog.published_at.iso8601
    assert_select 'meta[name="robots"][content="noindex, follow"]', count: 0
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test "블로그 셸의 BlogPosting은 작성자·표준 URL·본문 앞부분을 담는다" do
    blog = posts(:blog_published)
    blog.update!(body: %(<p>#{"가" * 600}</p><img src="/uploads/cover.png">))

    get user_profile_blog_post_path(username: blog.user.username, slug: blog)

    posting = css_select(%(script[type="application/ld+json"])).map { JSON.parse(it.text) }.find { it["@type"] == "BlogPosting" }

    assert_equal blog.title, posting["headline"]
    assert_equal blog.user.name, posting.dig("author", "name")
    assert_equal user_profile_url(blog.user), posting.dig("author", "url")
    assert_equal blog.published_at.iso8601, posting["datePublished"]
    assert_equal user_profile_blog_post_url(username: blog.user.username, slug: blog), posting["url"]
    assert_equal "http://www.example.com/uploads/cover.png", posting["image"]
    assert_operator posting["articleBody"].length, :<=, 500
    assert posting["articleBody"].start_with?("가가가")
  end

  test "발행일이 비어 있는 발행 블로그도 셸이 200이고 BlogPosting은 created_at을 발행일로 쓴다" do
    blog = posts(:blog_published)
    blog.update_columns(published_at: nil)

    get user_profile_blog_post_path(username: blog.user.username, slug: blog)

    assert_response :success
    posting = css_select(%(script[type="application/ld+json"])).map { JSON.parse(it.text) }.find { it["@type"] == "BlogPosting" }

    assert_equal blog.created_at.iso8601, posting["datePublished"]
  end

  test "블로그 BlogPosting 본문은 문단 경계를 공백으로 나눈다" do
    blog = posts(:blog_published)
    blog.update_columns(body: "<p>안녕하십니까?</p><p>오늘</p>")

    get user_profile_blog_post_path(username: blog.user.username, slug: blog)

    posting = css_select(%(script[type="application/ld+json"])).map { JSON.parse(it.text) }.find { it["@type"] == "BlogPosting" }

    assert_equal "안녕하십니까? 오늘", posting["articleBody"]
  end

  test "블로그 제목의 </script>는 BlogPosting JSON-LD를 벗어나지 않는다" do
    blog = posts(:blog_published)
    blog.update_columns(title: "</script><script>alert(1)</script>")

    get user_profile_blog_post_path(username: blog.user.username, slug: blog)

    assert_response :success
    refute_includes response.body, "<script>alert(1)"
  end

  test "표기가 다른 블로그 slug는 표준 URL로 301 보낸다" do
    post = users(:john).posts.new(post_type: :blog, title: "Ruby 소식", body: "<p>본문</p>")
    post.publish!

    get "/@john/blog/#{ERB::Util.url_encode('RUBY-소식')}"

    assert_response :moved_permanently
    assert_redirected_to "http://www.example.com/@john/blog/#{ERB::Util.url_encode('ruby-소식')}"
  end

  test "NFD 한글 블로그 slug는 표준 NFC URL로 301 보낸다" do
    post = users(:john).posts.new(post_type: :blog, title: "한글 소식", body: "<p>본문</p>")
    post.publish!

    get "/@john/blog/#{ERB::Util.url_encode('한글-소식'.unicode_normalize(:nfd))}"

    assert_response :moved_permanently
    assert_redirected_to "http://www.example.com/@john/blog/#{ERB::Util.url_encode('한글-소식')}"
  end

  test "퍼센트 인코딩한 한글 표준 slug는 셸로 응답한다" do
    post = users(:john).posts.new(post_type: :blog, title: "한글 제목, 그리고 Rails!", body: "<p>본문</p>")
    post.publish!

    get "/@john/blog/#{ERB::Util.url_encode('한글-제목-그리고-rails')}"

    assert_response :success
    assert_select "title", "한글 제목, 그리고 Rails!"
  end

  test "제목을 바꿔도 처음 slug로 셸을 응답한다" do
    post = users(:john).posts.new(post_type: :blog, title: "원래 제목", body: "<p>본문</p>")
    post.publish!
    post.update!(title: "수정한 제목")

    get user_profile_blog_post_path(username: "john", slug: "원래-제목")

    assert_response :success
    assert_select "title", "수정한 제목"
  end

  test "없는 블로그·다른 사용자 경로·폐기 글·남의 초안은 404다" do
    blog = posts(:blog_published)
    draft = posts(:blog_draft)
    sign_in users(:jane)

    get "/@john/blog/no-such-blog"

    assert_response :not_found
    get user_profile_blog_post_path(username: "jane", slug: blog)

    assert_response :not_found
    get user_profile_blog_post_path(username: draft.user.username, slug: draft)

    assert_response :not_found
    blog.discard!
    get user_profile_blog_post_path(username: blog.user.username, slug: blog)

    assert_response :not_found
  end

  test "본인 초안 블로그는 noindex 셸이고 BlogPosting이 없다" do
    draft = posts(:blog_draft)
    sign_in draft.user

    get user_profile_blog_post_path(username: draft.user.username, slug: draft)

    assert_response :success
    assert_select 'meta[name="robots"][content="noindex, follow"]'
    assert_no_match(/"@type":\s*"BlogPosting"/, response.body)
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test ".jp에서 한국어 전용 블로그 글은 열람을 유지하되 noindex, follow와 ko-KR 언어 표기를 적용한다" do
    host! "ruby-news.jp"
    blog = posts(:blog_published)

    get user_profile_blog_post_path(username: blog.user.username, slug: blog)

    assert_response :success
    assert_select 'meta[name="robots"][content="noindex, follow"]'
    assert_includes response.body, %("inLanguage":"ko-KR")
  end

  test ".dev에서 한국어 전용 블로그 글은 noindex 없이 색인 가능하다" do
    host! "ruby-news.dev"
    blog = posts(:blog_published)

    get user_profile_blog_post_path(username: blog.user.username, slug: blog)

    assert_response :success
    assert_select 'meta[name="robots"]', count: 0
    assert_includes response.body, %("inLanguage":"ko-KR")
  end

  test ".jp에서 일본어 블로그 글에는 noindex를 적용하지 않는다" do
    host! "ruby-news.jp"
    blog = Post.create!(
      user: users(:john),
      title: "Ruby 3.4の新機能まとめ",
      body: "<p>日本語のブログ記事です。</p>",
      post_type: :blog,
      status: :published,
      published_at: 1.day.ago,
      slug: "ruby-3-4-ja-blog"
    )

    get user_profile_blog_post_path(username: blog.user.username, slug: blog)

    assert_response :success
    assert_select 'meta[name="robots"]', count: 0
    assert_includes response.body, %("inLanguage":"ja-JP")
  end

  test "프로필과 공개 탭 4개는 SPA 셸을 공개 캐시 없이 응답한다" do
    user = users(:john)

    get "/@john"

    assert_response :success
    assert_includes response.body, "news-spa-test.js"
    assert_select "title", "@john — #{user.name}"
    refute_includes response.headers["Cache-Control"].to_s, "public"

    %w[posts comments blog boosts].each do |tab|
      get "/@john/#{tab}"

      assert_response :success
      assert_select "title", "@john — #{I18n.t(tab, scope: "profiles.activity_tabs")}"
      refute_includes response.headers["Cache-Control"].to_s, "public"
    end
  end

  test "없는 사용자 프로필은 404, 점 든 username은 200이다" do
    get "/@nonexistent_user_xyz"

    assert_response :not_found

    User.create!(email: "dot-spa@example.com", username: "ruby.kr", name: "Dot", password: "password123", confirmed_at: Time.current)
    get "/@ruby.kr"

    assert_response :success
    assert_select "title", "@ruby.kr — Dot"
  end

  test "actor가 있으면 fediverse:creator meta를 내고 없으면 내지 않는다" do
    host = URI.parse(Fedipub.configuration.site_host).host

    get "/@john/blog"

    assert_select %(meta[name="fediverse:creator"][content=?]), "@john@#{host}"

    users(:john).fedipub_actor.destroy!
    get "/@john"

    assert_response :success
    assert_select %(meta[name="fediverse:creator"]), count: 0
  end

  test "본인은 본인 전용 탭 3개에서 SPA 셸을 응답받는다" do
    sign_in users(:john)

    %w[likes followers following].each do |tab|
      get "/@john/#{tab}"

      assert_response :success
      assert_includes response.body, "news-spa-test.js"
      assert_select "title", "@john — #{I18n.t(tab, scope: "profiles.activity_tabs")}"
    end
  end

  test "비로그인이 본인 전용 탭에 가면 로그인 화면으로 보내고 돌아올 경로를 저장한다" do
    %w[likes followers following].each do |tab|
      get "/@john/#{tab}"

      assert_redirected_to new_user_session_path
      assert_equal "/@john/#{tab}", session[:user_return_to]
    end
  end

  test "남이 본인 전용 탭에 가면 프로필 셸로 돌아가 spa-flash로 알림을 받는다" do
    sign_in users(:jane)

    %w[likes followers following].each do |tab|
      get "/@john/#{tab}"

      assert_redirected_to user_profile_base_path(username: "john")
      follow_redirect!

      assert_response :success
      assert_includes css_select(%(meta[name="spa-flash"])).first["content"], "본인만 볼 수 있습니다"
    end
  end

  test "공개 프로필의 tab=likes 쿼리는 본인 전용 탭으로 오인하지 않는다" do
    get "/@john?tab=likes"

    assert_response :success
    assert_includes response.body, "news-spa-test.js"
  end

  test "존재하지 않는 사용자의 본인 전용 탭은 로그인한 사용자에게 404다" do
    sign_in users(:john)

    get "/@nonexistent_user_xyz/likes"

    assert_response :not_found
  end

  STATIC_DOCS = {
    "/about" => [ "소개 | Ruby-News", "Ruby-News는 Ruby·Rails 생태계 소식을 AI 보조 번역으로 매일 한국어로 제공하는 기술 뉴스 집약 서비스입니다." ],
    "/privacy-policy" => [ "개인정보처리방침 | Ruby-News", "Ruby-News 개인정보처리방침 — 수집하는 개인정보의 항목, 이용 목적, 보유 기간 등을 안내합니다." ],
    "/terms" => [ "서비스 약관 | Ruby-News", "Ruby-News 서비스 이용약관 — 서비스 이용 조건 및 회원의 권리와 의무를 안내합니다." ]
  }.freeze

  STATIC_DOCS.each do |path, (title, description)|
    test "#{path}는 SPA 셸에 기존 제목·설명을 넣고 비로그인 응답을 공개 캐시한다" do
      get path

      assert_response :success
      assert_includes response.body, %(src="/spa-assets/news-spa-test.js")
      assert_select "title", title
      assert_select "meta[name=description][content=?]", description
      refute_match(/"@type":\s*"WebSite"/, response.body)
      assert_includes response.headers["Cache-Control"], "public"
    end
  end

  test "정적 문서 셸은 로그인 응답을 공개 캐시하지 않는다" do
    sign_in_as users(:john)
    get about_path

    assert_response :success
    refute_includes response.headers["Cache-Control"].to_s, "public"
  end

  test "로그인 셸은 제목과 CSRF meta, 설정된 OAuth provider만 싣고 공개 캐시하지 않는다" do
    original = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    Configs::GoogleOauth.stub(:configured?, true) do
      Configs::AppleOauth.stub(:configured?, true) do
        Configs::GithubOauth.stub(:configured?, false) do
          get new_user_session_path
        end
      end
    end

    assert_response :success
    assert_includes response.body, "news-spa-test.js"
    assert_select "title", I18n.t("sessions.new.title")
    assert_select "meta[name=csrf-token]", count: 1
    assert_select "meta[name=csrf-param]", count: 1
    providers = JSON.parse(css_select("meta[name=spa-oauth]").first["content"])

    assert_equal [ { "provider" => "google_oauth2", "url" => user_google_oauth2_omniauth_authorize_path },
                   { "provider" => "apple", "url" => user_apple_omniauth_authorize_path } ], providers
    refute_includes response.headers["Cache-Control"].to_s, "public"
  ensure
    ActionController::Base.allow_forgery_protection = original
  end

  test "다른 셸에는 csrf-token과 spa-oauth meta가 없다" do
    original = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    get about_path

    assert_response :success
    assert_select "meta[name=csrf-token]", count: 0
    assert_select "meta[name=spa-oauth]", count: 0
  ensure
    ActionController::Base.allow_forgery_protection = original
  end

  test "로그인 상태의 로그인 셸은 홈으로 보낸다" do
    sign_in_as users(:john)
    get new_user_session_path

    assert_redirected_to root_url
  end

  # 가입·비밀번호 재설정·확인 메일 재전송 화면(8단계 B). 헬퍼 이름은 Devise 메일러·실패 앱이 쓰므로 그대로다.
  {
    "/account/signup" => [ "users.new.title", :new_user_registration_path ],
    "/passwords/new" => [ "passwords.new.heading", :new_user_password_path ],
    "/passwords/edit?reset_password_token=tok" => [ "passwords.edit.heading", :edit_user_password_path ],
    "/confirmation/new" => [ "devise.confirmations.new.title", :new_user_confirmation_path ]
  }.each do |path, (title_key, helper)|
    test "#{path.split('?').first} 셸은 제목과 함께 200이고 공개 캐시하지 않는다" do
      get path

      assert_response :success
      assert_includes response.body, "news-spa-test.js"
      assert_select "title", I18n.t(title_key)
      assert_equal path.split("?").first, public_send(helper)
      refute_includes response.headers["Cache-Control"].to_s, "public"
    end
  end

  test "로그인 상태의 가입·비밀번호 요청·새 비밀번호 셸은 홈으로 보내고 확인 재전송 셸은 연다" do
    sign_in_as users(:john)

    [ "/account/signup", "/passwords/new", "/passwords/edit?reset_password_token=tok" ].each do |path|
      get path

      assert_redirected_to root_url, path
    end

    get "/confirmation/new"

    assert_response :success
  end

  # 계정 편집·비밀번호 화면(8단계 C). 헬퍼 이름은 Rails 헤더 메뉴와 계정 API links.settings가 쓰므로 그대로다.
  {
    "/account/edit" => [ "users.edit.title", :edit_user_registration_path ],
    "/account/password" => [ "users.password.title", :account_password_path ]
  }.each do |path, (title_key, helper)|
    test "#{path} 셸은 비로그인이면 로그인으로 보낸다" do
      get path

      assert_redirected_to new_user_session_path
      assert_equal path, public_send(helper)
    end

    test "#{path} 셸은 제목과 csrf meta와 함께 200이고 no-store다" do
      original = ActionController::Base.allow_forgery_protection
      ActionController::Base.allow_forgery_protection = true
      sign_in_as users(:john)
      get path

      assert_response :success
      assert_includes response.body, "news-spa-test.js"
      assert_select "title", I18n.t(title_key)
      assert_select "meta[name=csrf-token]", count: 1
      assert_select "meta[name=spa-oauth]", count: 0
      assert_equal "no-store", response.headers["Cache-Control"]
    ensure
      ActionController::Base.allow_forgery_protection = original
    end
  end

  # OAuth 가입 마무리·연동 결과 화면(8단계 D). 헬퍼 이름은 OmniAuth 콜백과 Slack·Discord 컨트롤러가 쓰므로 그대로다.
  test "OAuth 가입 마무리 셸은 세션에 가입 정보가 있으면 제목과 함께 200이고 no-store다" do
    payload = { "provider" => "apple", "uid" => "apple-123", "email" => "new-user@example.com" }
    Configs::AppleOauth.stub(:configured?, true) do
      OauthAccounts::Callbacks.stub(:handle_callback, OauthAccounts::Callbacks::CompleteSignup.new(signup_payload: payload)) do
        OmniAuth.config.test_mode = true
        OmniAuth.config.mock_auth[:apple] = OmniAuth::AuthHash.new(provider: "apple", uid: "apple-123")
        get user_apple_omniauth_callback_path
      end
    end

    get new_user_oauth_registration_path

    assert_equal "/account/oauth-signup", new_user_oauth_registration_path
    assert_response :success
    assert_includes response.body, "news-spa-test.js"
    assert_select "title", I18n.t("users.oauth_signup.heading")
    assert_equal "no-store", response.headers["Cache-Control"]
  ensure
    OmniAuth.config.test_mode = false
    OmniAuth.config.mock_auth[:apple] = nil
  end

  test "OAuth 가입 마무리 셸은 세션에 가입 정보가 없으면 로그인으로 보내고 안내한다" do
    get new_user_oauth_registration_path

    assert_redirected_to new_user_session_path
    assert_equal I18n.t("users.oauth_signup.session_missing"), flash[:alert]
  end

  test "Rails의 OAuth 가입 처리 라우트는 없다" do
    assert_raises(ActionController::RoutingError) { Rails.application.routes.recognize_path("/account/oauth-signup", method: "POST") }
  end

  test "연동 성공 결과 셸은 성공 제목을 낸다" do
    get oauth_result_path(provider: "slack", success: "true")

    assert_equal "/slack/result?success=true", oauth_result_path(provider: "slack", success: "true")
    assert_response :success
    assert_includes response.body, "news-spa-test.js"
    title = I18n.t("oauth.result.success_title", provider: "Slack")

    assert_select "title", I18n.t("oauth.result.page_title", title:)
  end

  test "연동 실패 결과 셸은 실패 제목을 낸다" do
    get oauth_result_path(provider: "discord", success: "false", error: "x")

    assert_response :success
    title = I18n.t("oauth.result.failure_title", provider: "Discord")

    assert_select "title", I18n.t("oauth.result.page_title", title:)
  end

  test "success 쿼리가 없으면 연동 결과 셸은 실패 제목이다" do
    get oauth_result_path(provider: "slack")

    assert_response :success
    title = I18n.t("oauth.result.failure_title", provider: "Slack")

    assert_select "title", I18n.t("oauth.result.page_title", title:)
  end

  test "slack·discord 외 provider의 결과 경로는 404다" do
    get "/foo/result"

    assert_response :not_found
  end

  test "Rails의 계정 수정 처리 라우트는 없고 계정 삭제만 남는다" do
    %w[PATCH PUT POST].each do |verb|
      assert_raises(ActionController::RoutingError, "#{verb} /account") { Rails.application.routes.recognize_path("/account", method: verb) }
    end
    assert_equal({ controller: "users/registrations", action: "destroy" }, Rails.application.routes.recognize_path("/account", method: "DELETE"))
  end

  test "토큰 없는 새 비밀번호 셸은 로그인으로 보내고 안내한다" do
    get "/passwords/edit"

    assert_redirected_to new_user_session_path
    assert_equal I18n.t("devise.passwords.no_token"), flash[:alert]
  end

  test "Rails의 가입·비밀번호·확인 메일 처리 라우트는 없다" do
    { "/account" => "POST", "/passwords" => "POST", "/confirmation" => "POST" }.each do |path, verb|
      assert_raises(ActionController::RoutingError, "#{verb} #{path}") { Rails.application.routes.recognize_path(path, method: verb) }
    end
    assert_raises(ActionController::RoutingError) { Rails.application.routes.recognize_path("/passwords", method: "PUT") }
  end

  test "return_to의 같은 출처 경로·쿼리·앵커는 세션 로그인 뒤 redirect_to로 돌아온다" do
    get new_user_session_path, params: { return_to: "/articles?page=2#c1" }
    post api_v1_auth_login_path, params: { user: { email: users(:john).email, password: "password" }, session_only: true }, as: :json

    assert_response :success
    assert_equal "/articles?page=2#c1", response.parsed_body["redirect_to"]
  end

  test "return_to가 외부 주소나 위험한 값이면 redirect_to는 홈이다" do
    [ "//evil.example", "/\\evil", "https://evil.example", "/a\nb" ].each do |target|
      reset!
      get new_user_session_path, params: { return_to: target }
      post api_v1_auth_login_path, params: { user: { email: users(:john).email, password: "password" }, session_only: true }, as: :json

      assert_equal "/", response.parsed_body["redirect_to"], target.inspect
    end
  end

  test "로그인이 필요한 셸의 비로그인 접근은 로그인으로 보내고 로그인 뒤 원래 경로로 돌려보낸다" do
    get feed_path

    assert_redirected_to new_user_session_path

    post api_v1_auth_login_path, params: { user: { email: users(:john).email, password: "password" }, session_only: true }, as: :json

    assert_equal "/feed", response.parsed_body["redirect_to"]
  end

  test "로그아웃은 DELETE만 받는다" do
    sign_in_as users(:john)

    assert_raises(ActionController::RoutingError) { Rails.application.routes.recognize_path("/logout", method: :get) }

    delete destroy_user_session_path

    assert_redirected_to root_path
    get account_password_path

    assert_redirected_to new_user_session_path
  end

  test "POST /login은 더 이상 없다" do
    assert_raises(ActionController::RoutingError) { Rails.application.routes.recognize_path("/login", method: :post) }
  end

  private

  # ItemList가 셸 응답에서 나왔는지 먼저 확인한다.
  def item_list_json_ld
    assert_includes response.body, "news-spa-test.js"
    css_select(%(script[type="application/ld+json"])).map { JSON.parse(it.text) }.find { it["@type"] == "ItemList" }
  end

  # 검색 후보(확인된 기사) count개를 만들어 id를 돌려준다.
  def insert_search_candidates(count:)
    now = Time.current
    rows = Array.new(count) do |i|
      url = "https://search.example/articles/#{i}"
      { title: "검색 글 #{i}", title_ko: "검색 기사 #{i}", url:, origin_url: url, host: "search.example",
        slug: "search-article-#{i}", published_at: now - i.minutes, is_related: true,
        user_id: users(:john).id, created_at: now, updated_at: now }
    end
    Article.insert_all!(rows, returning: :id).rows.flatten
  end
end
