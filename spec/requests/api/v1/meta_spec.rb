# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../support/api_snapshots'

RSpec.describe 'API V1 Meta', type: :request do
  include ApiSnapshots

  fixtures :articles, :users, :sites, :fedipub_actors

  path '/api/v1/meta' do
    get 'SPA 경로 메타데이터' do
      tags 'Meta'
      description <<~DESC
        SPA 셸 HTML의 <head>에 넣을 경로별 메타데이터(meta 계약)입니다.
        셸 서빙 쪽은 이 값을 title, description, robots, canonical, OG 태그, JSON-LD script로 렌더링합니다.
        지원하는 경로: /, /articles, /others, /feed, /account/blog, /tag/{keyword}, /articles/{slug}, /posts/{slug}, /@{username}, /@{username}/{posts|comments|blog|boosts}, /@{username}/blog/{slug}. 그 밖의 경로나 없는 기사·볼 수 없는 글은 404입니다.
        블로그 글의 BlogPosting JSON-LD는 셸 HTML에만 있고 json_ld에는 없습니다. 한글 slug는 퍼센트 인코딩한 경로로 보냅니다.
        preload_image는 홈(/)의 대표 기사 첫 번째에 썸네일이 있을 때만 값이 있고, 셸은 이를 <link rel="preload" as="image">로 렌더링합니다.
        path의 쿼리스트링과 프래그먼트는 제거되어 canonical에 반영되지 않습니다. "/"로 시작하지 않거나 "//"를 포함하는 값(절대 URL 등)은 404입니다.
      DESC
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :path, in: :query, type: :string, required: true, description: 'SPA 경로 (예: /articles/ruby-3-4-features)'

      response '200', '메타데이터 반환 성공' do
        schema type: :object,
               properties: {
                 lang: { type: :string, description: '<html lang> 값' },
                 title: { type: :string },
                 description: { type: :string, nullable: true },
                 keywords: { type: :string, nullable: true },
                 robots: { type: :string, enum: [ 'index, follow', 'noindex, follow' ] },
                 canonical: { type: :string },
                 og: {
                   type: :object,
                   properties: {
                     type: { type: :string },
                     image: { type: :string, nullable: true },
                     published_time: { type: :string, nullable: true },
                     modified_time: { type: :string, nullable: true },
                     tag: { type: :array, items: { type: :string }, nullable: true }
                   },
                   required: %w[type]
                 },
                 json_ld: { type: :array, items: { type: :object } },
                 fediverse_creator: { type: :string, nullable: true, description: '프로필 경로의 fediverse:creator 값(@user@host). actor가 없거나 프로필이 아니면 null' },
                 preload_image: {
                   type: :object,
                   nullable: true,
                   properties: {
                     srcset: { type: :string },
                     sizes: { type: :string }
                   },
                   required: %w[srcset sizes]
                 }
               },
               required: %w[lang title robots canonical og json_ld preload_image fediverse_creator]

        let(:path) { '/articles/ruby-3-4-features' }
        before { load_api_state('get_api_v1_meta_article') }
        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['title']).to eq(articles(:ruby_article).display_title)
          expect(body['og']['type']).to eq('article')
          expect(body['canonical']).to end_with('/articles/ruby-3-4-features')
          expect(body['json_ld'].map { |j| j['@type'] }).to include('NewsArticle', 'BreadcrumbList')
          expect(body['json_ld']).to all(include('@context' => 'https://schema.org'))
          expect(body['preload_image']).to be_nil
          expect_api_snapshot(response, 'get_api_v1_meta_article')
        end
      end

      response '200', '메타데이터 반환 성공' do
        let(:path) { '/' }
        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['title']).to eq(I18n.t('home.index.title'))
          expect(body['og']['type']).to eq('website')
          expect(body['json_ld'].map { |j| j['@type'] }).to contain_exactly('WebSite', 'NewsMediaOrganization', 'ItemList')
          expect(body['json_ld']).to all(include('@context' => 'https://schema.org'))
          expect(body).to include('preload_image' => nil)
        end
      end

      response '200', '메타데이터 반환 성공' do
        let(:path) { '/articles' }
        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['og']['type']).to eq('website')
          expect(body['json_ld']).to eq([])
        end
      end

      response '400', 'path 누락' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]
        let(:path) { nil }
        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_meta_missing_path') }
      end

      response '404', 'SPA 경로가 아니거나 없는 기사' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]
        let(:path) { '/articles/no-such-article' }
        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_meta_not_found') }
      end
    end
  end

  describe 'GET /api/v1/meta 추가 케이스' do
    it '/articles 는 검색어가 있어도 제목만 주고 검색을 돌리지 않는다' do
      allow(Articles::HybridSearch).to receive(:neighbors)

      get '/api/v1/meta', params: { path: '/articles?search=ruby', search: 'ruby' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.slice('title', 'json_ld')).to eq('title' => I18n.t('articles.index.title'), 'json_ld' => [])
      expect(Articles::HybridSearch).not_to have_received(:neighbors)
    end

    it '/articles/new 는 비로그인이어도 제목만 준다' do
      get '/api/v1/meta', params: { path: '/articles/new' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['title']).to eq(I18n.t('articles.new.title'))
    end

    it '/feed 는 비로그인이어도 제목만 준다' do
      get '/api/v1/meta', params: { path: '/feed' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['title']).to eq(I18n.t('activities.feed.title'))
    end

    it '/login 은 로그인 제목만 준다' do
      get '/api/v1/meta', params: { path: '/login' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['title']).to eq(I18n.t('sessions.new.title'))
    end

    it '가입·비밀번호·확인 메일 재전송 경로는 제목만 준다' do
      {
        '/account/signup' => 'users.new.title',
        '/passwords/new' => 'passwords.new.heading',
        '/passwords/edit' => 'passwords.edit.heading',
        '/confirmation/new' => 'devise.confirmations.new.title'
      }.each do |path, key|
        get '/api/v1/meta', params: { path: }

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['title']).to eq(I18n.t(key))
      end
    end

    it '계정 편집·비밀번호 경로는 제목만 준다' do
      { '/account/edit' => 'users.edit.title', '/account/password' => 'users.password.title' }.each do |path, key|
        get '/api/v1/meta', params: { path: }

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['title']).to eq(I18n.t(key))
      end
    end

    it '/account/blog 는 비로그인이어도 제목만 준다' do
      get '/api/v1/meta', params: { path: '/account/blog' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['title']).to eq(I18n.t('posts.blog.manage_title'))
    end

    it '블로그 편집기 두 경로는 제목만 준다' do
      %w[/blog_posts/new /blog_posts/some-slug/edit].each do |path|
        get '/api/v1/meta', params: { path: }

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['title']).to eq(I18n.t('posts.blog.edit_title'))
      end
    end

    it '/about 은 셸과 같은 제목과 문서별 description을 준다' do
      get '/api/v1/meta', params: { path: '/about' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['title']).to eq('소개 | Ruby-News')
      expect(response.parsed_body['description']).to eq(I18n.t('home.about.description'))
    end

    it '/tag/ruby 는 태그명이 title에 들어간다' do
      get '/api/v1/meta', params: { path: '/tag/ruby' }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['title']).to include('ruby')
    end

    it '/ 는 대표 기사 썸네일이 있으면 preload_image를 준다' do
      article = Article.find(HomeFeed.featured.first.id)
      article.thumbnail.attach(io: Rails.root.join('public/apple-touch-icon.png').open, filename: 'hero.png', content_type: 'image/png')
      get '/api/v1/meta', params: { path: '/' }
      expect(response.parsed_body['preload_image']).to match(
        'srcset' => / 600w, \S+ 1200w\z/, 'sizes' => '(min-width: 1024px) 66vw, 100vw'
      )
    end

    it '/ 의 preload srcset은 홈 API 대표 기사 첫 번째의 card·hero URL과 같다' do
      article = Article.find(HomeFeed.featured.first.id)
      article.thumbnail.attach(io: Rails.root.join('public/apple-touch-icon.png').open, filename: 'hero.png', content_type: 'image/png')

      get '/api/v1/home'
      hero = response.parsed_body['featured'].first
      get '/api/v1/meta', params: { path: '/' }

      expect(response.parsed_body['preload_image']).to eq(
        'srcset' => "#{hero['thumbnail_card_url']} 600w, #{hero['thumbnail_url']} 1200w",
        'sizes' => '(min-width: 1024px) 66vw, 100vw'
      )
    end

    it '/ 는 기사가 없으면 ItemList 없이 WebSite·NewsMediaOrganization만 낸다' do
      Article.update_all(deleted_at: Time.current)

      get '/api/v1/meta', params: { path: '/' }

      expect(response.parsed_body['json_ld'].map { |j| j['@type'] }).to contain_exactly('WebSite', 'NewsMediaOrganization')
    end

    it '/others 는 200' do
      get '/api/v1/meta', params: { path: '/others' }
      expect(response).to have_http_status(:ok)
    end

    it 'SPA 경로가 아닌 알 수 없는 경로는 404' do
      %w[/totally/unknown/path /logout].each do |p|
        get '/api/v1/meta', params: { path: p }
        expect(response).to have_http_status(:not_found), p
      end
    end

    it 'path 누락은 400' do
      get '/api/v1/meta'
      expect(response).to have_http_status(:bad_request)
    end

    it '절대 URL이나 // 포함 path는 404' do
      [ 'https://evil.example/articles', '//evil.example/articles', '/articles//x' ].each do |p|
        get '/api/v1/meta', params: { path: p }
        expect(response).to have_http_status(:not_found), p
      end
    end

    it 'path의 쿼리스트링과 프래그먼트는 canonical에서 제거된다' do
      get '/api/v1/meta', params: { path: '/articles?x=1#top' }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['canonical']).to end_with('/articles')
    end

    it '.jp 호스트에서 일본어 번역 없는 기사는 noindex' do
      articles(:ruby_article).update!(title_ja: nil, summary_key_ja: nil)
      host! 'ruby-news.jp'
      get '/api/v1/meta', params: { path: '/articles/ruby-3-4-features' }
      expect(response.parsed_body['robots']).to eq('noindex, follow')
    end

    it '.jp 호스트에서 / 는 .jp 발행 주체 url을 낸다' do
      host! 'ruby-news.jp'
      get '/api/v1/meta', params: { path: '/' }
      org = response.parsed_body['json_ld'].find { |j| j['@type'] == 'NewsMediaOrganization' }
      expect(org['url']).to eq('https://ruby-news.jp')
    end

    it '잘못된 인코딩·제어문자 path는 500이 아니라 404' do
      %w[/articles/%FF /tag/%E3%81 /tag/%00x].each do |p|
        get '/api/v1/meta', params: { path: p }
        expect(response).to have_http_status(:not_found), p
      end
    end

    it 'format이 붙은 path는 404' do
      %w[/articles.json /articles/ruby-3-4-features.md].each do |p|
        get '/api/v1/meta', params: { path: p }
        expect(response).to have_http_status(:not_found), p
      end
    end

    it '끝 슬래시는 여러 개여도 제거되어 canonical에 남지 않는다' do
      %w[/articles/ /articles//].each do |p|
        get '/api/v1/meta', params: { path: p }
        expect(response).to have_http_status(:ok), p
        expect(response.parsed_body['canonical']).to end_with('/articles'), p
      end
    end

    # 셸과 같은 spa_meta_for를 쓰므로 클라이언트 이동에도 같은 설명이 간다(#1199).
    {
      '/' => [ 'layout.default_description', {} ],
      '/articles' => [ 'articles.index.description', {} ],
      '/others' => [ 'articles.others.description', {} ],
      '/tag/active_record' => [ 'articles.tagged.description', { tag: 'active_record' } ]
    }.each do |path, (key, options)|
      it "#{path}는 화면 고유 설명을 준다" do
        get '/api/v1/meta', params: { path: }

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['description']).to eq(I18n.t(key, **options))
      end
    end

    it '고유 설명이 없는 프로필 목록은 description이 null이다' do
      get '/api/v1/meta', params: { path: '/@john/blog' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['description']).to be_nil
    end

    it '삭제된 기사 path는 404' do
      get '/api/v1/meta', params: { path: "/articles/#{articles(:deleted_article).slug}" }
      expect(response).to have_http_status(:not_found)
    end

    it '블로그 path는 글 제목·article OG를 주고 BlogPosting은 셸에만 둔다' do
      blog = users(:john).posts.new(post_type: :blog, title: '발행된 긴 글', body: '<p>장문 본문</p>')
      blog.publish!

      # 브라우저 location.pathname처럼 퍼센트 인코딩한 경로다(한글 slug).
      get '/api/v1/meta', params: { path: "/@#{blog.user.username}/blog/#{ERB::Util.url_encode(blog.slug)}" }

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body['title']).to eq(blog.title)
      expect(body['description']).to eq('장문 본문')
      expect(body['og']).to include('type' => 'article', 'published_time' => blog.published_at.iso8601)
      expect(body['json_ld'].map { |j| j['@type'] }).not_to include('BlogPosting')
    end

    it '발행일이 비어 있는 발행 블로그도 200이고 published_time은 작성일이다' do
      blog = users(:john).posts.new(post_type: :blog, title: '발행일 없는 글', body: '<p>본문</p>')
      blog.publish!
      blog.update_columns(published_at: nil)

      get '/api/v1/meta', params: { path: "/@#{blog.user.username}/blog/#{ERB::Util.url_encode(blog.slug)}" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['title']).to eq(blog.title)
      expect(response.parsed_body['og']).to include('published_time' => blog.created_at.iso8601)
    end

    it '짧은 글 path는 글 제목을 준다' do
      short = Post.create!(body: '<p>단문</p>', user: users(:john))

      get '/api/v1/meta', params: { path: "/posts/#{short.slug}" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['title']).to eq(I18n.t('posts.show.title'))
    end

    it '긴 짧은 글 path도 description을 160자 안에서 자른다' do
      words = Array.new(60) { |i| "단어#{i}" }
      short = Post.create!(body: "<p>#{words.join(' ')}</p>", user: users(:john))

      get '/api/v1/meta', params: { path: "/posts/#{short.slug}" }

      expect(response).to have_http_status(:ok)
      description = response.parsed_body['description']
      expect(description.length).to be <= 160
      expect(description.length).to be > 140
      expect(description).to end_with('...')
    end

    it '앞쪽 공백 뒤 공백 없는 긴 CJK 본문은 160자 하드컷으로 폴백한다' do
      short = Post.create!(body: "<p>Ruby 3.4 #{'新機能' * 80}</p>", user: users(:john))

      get '/api/v1/meta', params: { path: "/posts/#{short.slug}" }

      expect(response).to have_http_status(:ok)
      description = response.parsed_body['description']
      expect(description.length).to eq(160)
      expect(description).to start_with('Ruby 3.4 新機能')
      expect(description).to end_with('...')
    end

    it '초안 블로그 path는 비로그인에게 404' do
      draft = Post.create!(title: '초안', body: '<p>초안</p>', user: users(:john), post_type: :blog, status: :draft, slug: 'meta-draft')

      get '/api/v1/meta', params: { path: "/@#{draft.user.username}/blog/#{draft.slug}" }

      expect(response).to have_http_status(:not_found)
    end

    it '프로필 path는 이름 제목과 fediverse_creator를 준다' do
      host = URI.parse(Fedipub.configuration.site_host).host

      get '/api/v1/meta', params: { path: '/@john' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('title' => "@john — #{users(:john).name}", 'fediverse_creator' => "@john@#{host}")
    end

    it '프로필 탭 path는 탭 제목을 준다' do
      get '/api/v1/meta', params: { path: '/@john/blog' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['title']).to eq("@john — #{I18n.t('profiles.activity_tabs.blog')}")
    end

    %w[likes followers following].each do |tab|
      it "본인 전용 탭 #{tab} path는 로그인 없이도 제목만 준다" do
        get '/api/v1/meta', params: { path: "/@john/#{tab}" }

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['title']).to eq("@john — #{I18n.t(tab, scope: 'profiles.activity_tabs')}")
      end
    end

    it 'actor가 없는 사용자 프로필은 fediverse_creator가 null이다' do
      users(:john).fedipub_actor.destroy!

      get '/api/v1/meta', params: { path: '/@john' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('fediverse_creator' => nil)
    end

    it '없는 사용자 프로필 path는 404' do
      get '/api/v1/meta', params: { path: '/@nonexistent_user_xyz' }
      expect(response).to have_http_status(:not_found)
    end

    it '프로필이 아닌 path는 fediverse_creator가 null이다' do
      get '/api/v1/meta', params: { path: '/others' }
      expect(response.parsed_body).to include('fediverse_creator' => nil)
    end

    it 'MAX_PATH_LENGTH를 넘는 path는 404' do
      get '/api/v1/meta', params: { path: "/tag/#{'a' * Api::V1::MetaController::MAX_PATH_LENGTH}" }
      expect(response).to have_http_status(:not_found)
    end
  end
end
