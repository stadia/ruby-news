# frozen_string_literal: true
# rbs_inline: enabled

require 'swagger_helper'
require_relative '../../../support/home_recent_articles'

RSpec.describe 'API V1 Articles', type: :request do
  include HomeRecentArticles

  fixtures :articles, :users, :sites, :fedipub_actors

  def self.article_schema
    {
      type: :object,
      properties: {
        slug: { type: :string },
        title: { type: :string },
        title_ko: { type: :string, nullable: true },
        display_title: { type: :string, description: '현재 로케일의 표시 제목(번역이 없으면 한국어, 그다음 원제)' },
        author_name: { type: :string, nullable: true, description: '출처 사이트 이름(사이트가 없으면 호스트)' },
        author_url: { type: :string, nullable: true, description: '출처 사이트 주소. http(s)일 때만 값이 있다' },
        url: { type: :string },
        host: { type: :string },
        is_related: { type: :boolean },
        likers_count: { type: :integer },
        posts_count: { type: :integer },
        published_at: { type: :string, format: 'date-time', nullable: true },
        created_at: { type: :string, format: 'date-time' },
        updated_at: { type: :string, format: 'date-time' },
        summary_key: { type: :array, nullable: true, items: { type: :string }, description: '현재 로케일의 핵심 항목(번역이 없으면 한국어)' },
        tags: { type: :array, items: { type: :string } },
        liked: { type: :boolean },
        boosted: { type: :boolean },
        boosts_count: { type: :integer }
      },
      required: %w[slug title display_title url host is_related likers_count posts_count created_at updated_at tags liked boosted boosts_count]
    }
  end

  def self.pagination_schema
    {
      type: :object,
      properties: {
        page: { type: :string, nullable: true, description: 'keyset 페이지네이션 커서 (nullable)' },
        next_page: { type: :string, nullable: true, description: '다음 페이지 keyset 커서' },
        limit: { type: :integer },
        count: { type: :integer, description: '현재 조건에 맞는 페이지네이션 전 전체 기사 수' }
      },
      required: %w[limit count]
    }
  end

  def self.page_parameter
    parameter name: :page,
              in: :query,
              schema: { type: :string },
              required: false,
              description: '다음 페이지를 조회하려면 이전 응답의 pagination.next_page 값을 전달합니다.'
  end

  def self.article_detail_schema
    base = article_schema
    {
      type: :object,
      properties: base[:properties].merge(
        # 상세는 요약 전(미확인) 기사도 반환하므로 nullable 컬럼이 그대로 null로 나갈 수 있다.
        title: { type: :string, nullable: true },
        url: { type: :string, nullable: true },
        host: { type: :string, nullable: true },
        introduction: { type: :string, nullable: true },
        body_html: { type: :string, nullable: true, description: '서버에서 sanitize한 본문 HTML' },
        conclusion: { type: :string, nullable: true },
        comment_url: { type: :string, nullable: true, description: '최상위 댓글 작성 화면(같은 출처 상대 경로)' },
        thumbnail_url: { type: :string, nullable: true, description: 'hero 변형(1200x675) URL. CDN 직접 URL을 만들 수 없으면 같은 출처 상대 경로' },
        thumbnail_card_url: { type: :string, nullable: true, description: 'card 변형(600x338) URL. srcset용' }
      ),
      required: base[:required]
    }
  end

  path '/api/v1/articles' do
    get '기사 목록 조회' do
      tags 'Articles'
      description '확인된(confirmed) 기사 목록을 페이지네이션과 함께 반환합니다. 검색어가 없으면 홈에 먼저 노출되는 최근 관련 기사(최근 24시간 내 글, 9개 미만이면 최근 9개)를 제외합니다. 로그인 상태면 liked/boosted가 사용자 기준으로 채워진다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :search,
                in: :query,
                type: :string,
                required: false,
                description: '검색 키워드 (제목/내용 기반 풀텍스트 검색)'
      page_parameter

      response '200', '기사 목록 반환 성공' do
        schema type: :object,
               properties: {
                 articles: { type: :array, items: article_schema },
                 pagination: pagination_schema
               },
               required: %w[articles pagination]

        let(:search) { nil }
        before { fill_home_with_recent_articles }

        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['articles'].pluck('slug')).not_to include(start_with('recent-article-'))
          item = body['articles'].find { |a| a['slug'] == 'ruby-3-4-features' }
          expect(item['display_title']).to eq('Ruby 3.4의 놀라운 새 기능들')
          expect(item['author_name']).to eq(sites(:ruby_weekly).name)
          expect(item['author_url']).to eq('https://rubyweekly.com')
          # SPA는 시각 문자열의 벽시계 값을 그대로 보이므로(I18n::format_time_short) 서버 시간대(+09:00)가 계약이다.
          expect(item['published_at']).to end_with('+09:00')
          expect(body['pagination']['count']).to eq(Article.kept.confirmed.related.where.not(host: HomeRecentArticles::HOST).count)
        end
      end
    end
  end

  path '/api/v1/articles/others' do
    get '기타 기사 조회' do
      tags 'Articles'
      description '관련(is_related) 기사가 아닌 기사들을 페이지네이션과 함께 반환합니다. 로그인 상태면 liked/boosted가 사용자 기준으로 채워진다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      page_parameter

      response '200', '기타 기사 목록 반환 성공' do
        schema type: :object,
               properties: {
                 articles: { type: :array, items: article_schema },
                 pagination: pagination_schema
               },
               required: %w[articles pagination]

        run_test!
      end
    end
  end

  path '/api/v1/articles/tag/{keyword}' do
    get '태그로 기사 조회' do
      tags 'Articles'
      description '특정 태그 키워드가 포함된 기사 목록을 페이지네이션과 함께 반환합니다. 로그인 상태면 liked/boosted가 사용자 기준으로 채워진다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :keyword,
                in: :path,
                type: :string,
                required: true,
                description: '검색할 태그 키워드 (예: ruby, rails)'
      page_parameter

      response '200', '태그 기사 목록 반환 성공' do
        let(:keyword) { 'ruby' }
        schema type: :object,
               properties: {
                 articles: { type: :array, items: article_schema },
                 pagination: pagination_schema
               },
               required: %w[articles pagination]

        run_test!
      end
    end
  end

  path '/api/v1/articles/{slug}' do
    get '기사 상세 조회' do
      tags 'Articles'
      description 'AI 요약(핵심 항목·서론·본문 HTML·결론)을 포함한 기사 상세를 반환합니다. 요약 전(미확인) 기사도 반환하며 title·url·host는 null일 수 있습니다. 로그인 상태면 liked/boosted가 사용자 기준으로 채워진다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '기사 slug'

      response '200', '기사 상세 반환 성공' do
        schema type: :object,
               properties: { article: article_detail_schema },
               required: %w[article]

        let(:slug) { articles(:ruby_article).slug }
        before { articles(:ruby_article).update_columns(summary_body: "## 성능 향상\n\nYJIT 개선") }
        run_test! do |response|
          article = JSON.parse(response.body)['article']
          expect(article['slug']).to eq('ruby-3-4-features')
          expect(article['comment_url']).to eq('/articles/ruby-3-4-features/posts/new')
          expect(article['introduction']).to eq('Ruby 3.4가 출시되었습니다.')
          expect(article['body_html']).to include('성능 향상')
          expect(article['liked']).to be(false)
        end
      end

      response '200', '기사 상세 반환 성공' do
        let(:slug) { articles(:ruby_article).slug }
        before do
          articles(:ruby_article).update_columns(
            summary_body: "안전한 문단\n\n<script>alert(1)</script>\n\n<img src=x onerror=\"alert(2)\">\n\n[링크](javascript:alert(3))\n\n" \
                          '<iframe src="https://evil.example"></iframe><a href="#" onclick="alert(4)">클릭</a>'
          )
        end

        run_test! do |response|
          html = JSON.parse(response.body)['article']['body_html']
          expect(html).to include('안전한 문단')
          expect(html).not_to include('<script')
          expect(html).not_to include('onerror')
          expect(html).not_to include('javascript:')
          expect(html).not_to include('<iframe')
          expect(html).not_to include('onclick')
        end
      end

      response '200', '기사 상세 반환 성공' do
        let(:slug) { articles(:ruby_article).slug }
        before { articles(:ruby_article).update_columns(title: nil, url: nil, host: nil) }

        run_test! do |response|
          expect(JSON.parse(response.body)['article']['title']).to be_nil
        end
      end

      response '404', '없거나 삭제된 기사' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:slug) { articles(:deleted_article).slug }
        run_test!
      end
    end
  end

  path '/api/v1/articles/{slug}/similar' do
    get '유사 기사 조회' do
      tags 'Articles'
      description "임베딩 코사인 거리로 가까운 기사를 최대 #{Articles::Similar::DEFAULT_LIMIT}건 반환합니다. 임베딩이 없으면 빈 배열입니다. 페이지네이션은 없습니다."
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '기사 slug'

      response '200', '유사 기사 반환 성공' do
        schema type: :object,
               properties: { articles: { type: :array, items: article_schema } },
               required: %w[articles]

        let(:slug) { articles(:ruby_article).slug }
        before do
          vector = Array.new(3072, 0.0).tap { |v| v[0] = 1.0 }
          articles(:ruby_article).update_column(:embedding, vector)
          articles(:youtube_ruby_talk).update_columns(embedding: vector, title_ko: '유사 기사')
        end

        run_test! do |response|
          slugs = JSON.parse(response.body)['articles'].map { |a| a['slug'] }
          expect(slugs).to include(articles(:youtube_ruby_talk).slug)
          expect(slugs).not_to include('ruby-3-4-features')
        end
      end

      response '404', '없거나 삭제된 기사' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:slug) { articles(:deleted_article).slug }
        run_test!
      end
    end
  end

  path '/api/v1/articles/{slug}/markdown' do
    get '기사 마크다운 조회' do
      tags 'Articles'
      description '기사를 마크다운(text/markdown)으로 반환합니다. 요청 locale의 표시 제목·요약을 씁니다. SPA의 마크다운 복사가 씁니다.'
      produces 'text/markdown'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '기사 slug'

      response '200', '기사 마크다운 반환 성공' do
        schema type: :string

        let(:slug) { articles(:ruby_article).slug }

        run_test! do |response|
          expect(response.media_type).to eq('text/markdown')
          expect(response.body).to start_with("# #{articles(:ruby_article).display_title}\n")
        end
      end

      # 오류 본문은 다른 API와 같은 JSON `{"error": "not_found"}`다(rescue_from).
      response '404', '없거나 삭제된 기사(JSON `{"error": "not_found"}`)' do
        let(:slug) { articles(:deleted_article).slug }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('error' => 'not_found')
        end
      end
    end
  end

  path '/api/v1/articles/{slug}/posts' do
    get '기사 댓글 조회' do
      tags 'Articles'
      description <<~DESC
        기사 댓글을 화면 표시 순서(루트 최신순, 답글 오래된순)로 평탄화해 반환합니다.
        HTML 화면과 같이 depth #{CommentThread::MAX_DEPTH}(루트의 직계 답글)까지만 포함합니다.
        reply_url은 답글을 달 수 있는 루트 댓글에만 있으며, 답글 폼이 있는 댓글 스레드 화면(같은 출처 상대 경로)입니다.
        로그인 상태면 liked/boosted가 사용자 기준으로 채워진다. 페이지네이션 없음(기사의 모든 댓글).
      DESC
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '기사 slug'

      response '200', '댓글 반환 성공' do
        schema type: :object,
               properties: {
                 posts: {
                   type: :array,
                   items: {
                     type: :object,
                     properties: {
                       id: { type: :integer },
                       slug: { type: :string, nullable: true },
                       body: { type: :string, description: '저장 시 정제된 본문' },
                       body_html: { type: :string, description: 'HTML 화면과 같은 규칙으로 렌더링 시점에 다시 sanitize한 본문. SPA는 이 값을 렌더링한다.' },
                       post_type: { type: :string, enum: %w[comment] },
                       status: { type: :string, nullable: true },
                       created_at: { type: :string, format: 'date-time' },
                       updated_at: { type: :string, format: 'date-time' },
                       likes_count: { type: :integer },
                       boosts_count: { type: :integer },
                       liked: { type: :boolean },
                       boosted: { type: :boolean },
                       author_name: { type: :string, nullable: true },
                       author_host: { type: :string, nullable: true },
                       author_avatar_url: { type: :string, nullable: true },
                       article_slug: { type: :string, nullable: true },
                       parent_slug: { type: :string, nullable: true },
                       boosted_by: { type: :string, nullable: true },
                       media_attachments: {
                         type: :array,
                         items: {
                           type: :object,
                           properties: {
                             url: { type: :string },
                             mediaType: { type: :string, nullable: true },
                             name: { type: :string, nullable: true }
                           },
                           required: %w[url]
                         }
                       },
                       depth: { type: :integer, description: "들여쓰기 단계. 0(루트) ~ #{CommentThread::MAX_DEPTH}" },
                       reply_url: { type: :string, nullable: true, description: '루트 댓글의 스레드 화면(답글 폼 포함). 답글이거나 slug가 없으면 null' }
                     },
                     required: %w[id body body_html post_type created_at updated_at likes_count boosts_count liked boosted media_attachments depth]
                   }
                 }
               },
               required: %w[posts]

        let(:slug) { articles(:ruby_article).slug }
        let!(:comment) do
          Post.create!(body: '기사 댓글', user: users(:john), article: articles(:ruby_article), post_type: :comment)
        end

        run_test! do |response|
          items = JSON.parse(response.body)['posts']
          item = items.find { |p| p['id'] == comment.id }
          expect(item['depth']).to eq(0)
          expect(item['reply_url']).to start_with('/posts/')
        end
      end

      response '200', '댓글 반환 성공' do
        let(:slug) { articles(:ruby_article).slug }
        let!(:comment) do
          Post.create!(body: '댓글', user: users(:john), article: articles(:ruby_article), post_type: :comment)
        end

        # before_save가 저장 시 먼저 정제하므로, 렌더 시점 sanitize를 검증하려고 콜백을 우회해 원본을 심는다.
        before do
          comment.update_column(:body, '<p>안전</p><script>alert(1)</script><img src=x onerror="alert(2)">' \
                                       '<iframe src="https://evil.example"></iframe><h1>제목</h1>' \
                                       '<a href="javascript:alert(3)" onclick="alert(4)">링크</a>')
        end

        run_test! do |response|
          html = JSON.parse(response.body)['posts'].find { |p| p['id'] == comment.id }['body_html']
          expect(html).to include('안전')
          %w[<script onerror <iframe <h1 javascript: onclick].each { |bad| expect(html).not_to include(bad) }
        end
      end

      response '200', '댓글 반환 성공' do
        let(:slug) { articles(:ruby_article).slug }
        let!(:old_root) do
          Post.create!(body: '옛 루트', user: users(:john), article: articles(:ruby_article), post_type: :comment)
        end
        let!(:new_root) do
          Post.create!(body: '새 루트', user: users(:john), article: articles(:ruby_article), post_type: :comment)
        end
        let!(:reply) do
          Post.create!(body: '답글', user: users(:john), article: articles(:ruby_article),
                       post_type: :comment, parent: old_root)
        end
        let!(:nested) do
          Post.create!(body: '답글의 답글', user: users(:jane), article: articles(:ruby_article),
                       post_type: :comment, parent: reply)
        end
        let!(:discarded) do
          Post.create!(body: '삭제된 댓글', user: users(:john), article: articles(:ruby_article), post_type: :comment)
        end

        before do
          old_root.update_column(:created_at, 2.days.ago)
          new_root.update_column(:created_at, 1.day.ago)
          discarded.update_column(:deleted_at, Time.current)
        end

        # 기사의 댓글 전체를 단언한다: 삭제된 댓글과 HTML이 숨기는 depth 2 댓글이 섞이면 실패한다.
        run_test! do |response|
          items = JSON.parse(response.body)['posts']
          expect(items.map { |p| p['id'] }).to eq([ new_root.id, old_root.id, reply.id ])
          expect(items.map { |p| p['depth'] }).to eq([ 0, 0, 1 ])
          expect(items.map { |p| p['reply_url'].present? }).to eq([ true, true, false ])
        end
      end

      response '200', '댓글 반환 성공' do
        let(:slug) { articles(:ruby_article).slug }

        def count_queries
          count = 0
          counter = ->(*, payload) { count += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) || payload[:cached] }
          ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { get "/api/v1/articles/#{slug}/posts" }
          expect(response).to have_http_status(:ok)
          count
        end

        def attach_avatar(user)
          File.open(Rails.root.join('public/apple-touch-icon.png')) do |image|
            user.avatar.attach(io: image, filename: 'avatar.png', content_type: 'image/png')
          end
        end

        def remote_actor(username)
          url = "https://remote.example/users/#{username}"
          Fedipub::Actor.create!(username:, federated_url: url, server: 'remote.example', local: false,
                                 actor_type: 'Person', inbox_url: "#{url}/inbox", outbox_url: "#{url}/outbox")
        end

        def add_comment(user: nil, actor: nil, parent: nil)
          Post.create!(body: '댓글', user:, fedipub_actor: actor, article: articles(:ruby_article),
                       post_type: :comment, parent:)
        end

        it '아바타가 있는 로컬 작성자와 원격 작성자가 늘어도 쿼리 수가 같다' do
          # 원본 avatar attachment/blob은 실제로 조회하고, 파생 이미지 처리에 드는 쿼리만 제외한다.
          variant = instance_double(ActiveStorage::VariantWithRecord, url: 'https://example.com/avatar.png')
          allow_any_instance_of(ActiveStorage::VariantWithRecord).to receive(:processed).and_return(variant)

          john = users(:john)
          jane = users(:jane)
          [ john, jane ].each { |user| attach_avatar(user) }

          # 기준 요청에도 아바타·원격 작성자·부모가 있어 각 preload의 고정 비용을 포함한다.
          root = add_comment(user: john)
          add_comment(actor: remote_actor('first'), parent: root)
          count_queries # 첫 요청의 스키마·라우트 로딩 쿼리를 측정에서 뺀다
          baseline = count_queries

          add_comment(user: jane)
          add_comment(actor: remote_actor('second'), parent: root)
          expect(count_queries).to eq(baseline)
        end
      end

      response '404', '없거나 삭제된 기사' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:slug) { articles(:deleted_article).slug }
        run_test!
      end
    end
  end

  describe '기사 목록 API 추가 케이스' do
    before { fill_home_with_recent_articles }

    it '문자열로 저장된 핵심 요약도 단일 항목 배열로 반환한다' do
      source = articles(:ruby_article)
      source.update_columns(summary_key: '문자열 핵심 요약')
      get '/api/v1/articles'
      item = response.parsed_body['articles'].find { |article| article['slug'] == source.slug }
      expect(item.fetch('summary_key')).to eq([ '문자열 핵심 요약' ])
    end

    it '검색 결과의 count는 검색 필터를 따른다' do
      get '/api/v1/articles', params: { search: '검색에일치하는기사가없음' }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch('pagination').fetch('count')).to eq(0)
    end
    it '.jp 호스트에서는 목록의 핵심 항목과 표시 제목도 일본어 번역을 쓴다' do
      articles(:ruby_article).update_columns(summary_key_ja: [ '日本語の要点' ], title_ja: '日本語タイトル')
      host! 'ruby-news.jp'
      get '/api/v1/articles'
      item = response.parsed_body['articles'].find { |a| a['slug'] == 'ruby-3-4-features' }
      expect(item['summary_key']).to eq([ '日本語の要点' ])
      expect(item['display_title']).to eq('日本語タイトル')
    end

    it '검색 후보가 있으면 count에 해당 기사만 포함한다' do
      article = articles(:ruby_article)
      allow(Articles::HybridSearch).to receive(:run).and_return([ article.id ])

      get '/api/v1/articles', params: { search: 'ruby' }

      expect(response.parsed_body.fetch('pagination').fetch('count')).to eq(1)
      expect(response.parsed_body.fetch('articles').pluck('slug')).to eq([ article.slug ])
    end

    it '사이트가 없으면 작성자 이름은 기사 호스트로 폴백한다' do
      article = articles(:ruby_article)
      article.update_columns(site_id: nil)

      get '/api/v1/articles'

      item = response.parsed_body.fetch('articles').find { |entry| entry['slug'] == article.slug }
      expect(item.values_at('author_name', 'author_url')).to eq([ article.host, nil ])
    end

    it '태그 목록의 count는 태그 필터를 따른다' do
      articles(:ruby_article).update!(tag_list: [ 'counttag' ])
      get '/api/v1/articles/tag/counttag'
      expect(response.parsed_body['pagination']['count']).to eq(1)
    end

    it '사이트 주소가 http(s)가 아니면 author_url은 null이다' do
      sites(:ruby_weekly).update_columns(base_uri: 'ftp://rubyweekly.com')
      get '/api/v1/articles'
      item = response.parsed_body['articles'].find { |a| a['slug'] == 'ruby-3-4-features' }
      expect(item['author_url']).to be_nil
    end
  end

  describe '기사 상세 API 추가 케이스' do
    include Devise::Test::IntegrationHelpers

    it '섬네일이 있으면 hero·card 변형 URL을 준다' do
      png = Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==')
      articles(:ruby_article).thumbnail.attach(io: StringIO.new(png), filename: 'thumb.png', content_type: 'image/png')
      get "/api/v1/articles/#{articles(:ruby_article).slug}"
      article = response.parsed_body['article']
      expect(article['thumbnail_url']).to start_with('/')
      expect(article['thumbnail_card_url']).to start_with('/')
      expect(article['thumbnail_url']).not_to eq(article['thumbnail_card_url'])
    end

    it '변형할 수 없는 섬네일은 원본 경로로 폴백한다' do
      article = articles(:ruby_article)
      article.thumbnail.attach(io: StringIO.new('<svg xmlns="http://www.w3.org/2000/svg"/>'),
                               filename: 'thumb.svg', content_type: 'image/svg+xml', identify: false)

      get "/api/v1/articles/#{article.slug}"

      expect(response).to have_http_status(:ok)
      urls = response.parsed_body.fetch('article').values_at('thumbnail_url', 'thumbnail_card_url')
      expect(urls).to eq([ rails_blob_path(article.thumbnail, only_path: true) ] * 2)
    end

    it '섬네일이 없으면 변형 URL은 null이다' do
      get "/api/v1/articles/#{articles(:ruby_article).slug}"
      expect(response.parsed_body['article'].values_at('thumbnail_url', 'thumbnail_card_url')).to eq([ nil, nil ])
    end

    it '.jp 호스트에서는 핵심 항목도 일본어 번역을 쓴다' do
      articles(:ruby_article).update_columns(summary_key_ja: [ '日本語の要点' ])
      host! 'ruby-news.jp'
      get "/api/v1/articles/#{articles(:ruby_article).slug}"
      expect(response.parsed_body['article']['summary_key']).to eq([ '日本語の要点' ])
    end

    it '.jp 호스트에서는 마크다운 제목과 핵심 항목도 현지화한다' do
      article = articles(:ruby_article)
      article.update_columns(title_ja: '日本語タイトル', summary_key_ja: [ '日本語の要点' ])
      host! 'ruby-news.jp'
      get "/api/v1/articles/#{article.slug}/markdown"

      expect(response.media_type).to eq('text/markdown')
      expect(response.body).to start_with("# 日本語タイトル\n")
      expect(response.body).to include('日本語の要点')
    end

    it '쿠키 세션으로 로그인하면 상세의 liked가 사용자 기준이다' do
      sign_in users(:john)
      slug = articles(:ruby_article).slug
      get "/api/v1/articles/#{slug}"
      expect(response.parsed_body['article']['liked']).to be(false)

      post "/api/v1/articles/#{slug}/like", params: '{}', headers: { 'Content-Type' => 'application/json' }
      get "/api/v1/articles/#{slug}"
      expect(response.parsed_body['article']['liked']).to be(true)
    end
  end
end
