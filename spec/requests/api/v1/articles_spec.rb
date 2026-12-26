# frozen_string_literal: true
# rbs_inline: enabled

require 'swagger_helper'
require_relative '../../../support/api_snapshots'
require_relative '../../../support/article_comment_schema'
require_relative '../../../support/article_item_schema'
require_relative '../../../support/home_recent_articles'

RSpec.describe 'API V1 Articles', type: :request do
  include ApiSnapshots
  include HomeRecentArticles
  include ActiveSupport::Testing::TimeHelpers

  around(:each, :api_snapshot_time) do |example|
    travel_to(Time.zone.parse('2026-11-29 12:00:00')) { example.run }
  end

  fixtures :articles, :users, :sites, :fedipub_actors

  def self.article_schema
    ArticleItemSchema::ITEM.deep_dup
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
        thumbnail_url: { type: :string, nullable: true, description: 'hero 변형(1200x675) URL. CDN 직접 URL을 만들 수 없으면 같은 출처 상대 경로' },
        thumbnail_card_url: { type: :string, nullable: true, description: 'card 변형(600x338) URL. srcset용' }
      ),
      required: base[:required]
    }
  end

  path '/api/v1/articles' do
    get '기사 목록 조회' do
      tags 'Articles'
      description '확인된(confirmed) 기사 목록을 페이지네이션과 함께 반환합니다. 홈에 먼저 노출되는 최근 관련 기사(최근 24시간 내 글, 9개 미만이면 최근 9개)를 제외합니다. 로그인 상태면 liked/boosted가 사용자 기준으로 채워진다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      page_parameter

      response '200', '기사 목록 반환 성공' do
        schema type: :object,
               properties: {
                 articles: { type: :array, items: article_schema },
                 pagination: pagination_schema
               },
               required: %w[articles pagination]

        before do
          fix_snapshot_article_times
          fill_home_with_recent_articles
        end

        run_test!(api_snapshot_time: true) do |response|
          body = JSON.parse(response.body)
          expect(body['articles'].pluck('slug')).not_to include(start_with('recent-article-'))
          item = body['articles'].find { |a| a['slug'] == 'ruby-3-4-features' }
          expect(item['display_title']).to eq('Ruby 3.4의 놀라운 새 기능들')
          expect(item['author_name']).to eq(sites(:ruby_weekly).name)
          expect(item['author_url']).to eq('https://rubyweekly.com')
          # SPA는 시각 문자열의 벽시계 값을 그대로 보이므로(I18n::format_time_short) 서버 시간대(+09:00)가 계약이다.
          expect(item['published_at']).to end_with('+09:00')
          expect(body['pagination']['count']).to eq(Article.kept.confirmed.related.where.not(host: HomeRecentArticles::HOST).count)
          expect_api_snapshot(response, 'get_api_v1_articles_index')
        end
      end
    end
  end

  path '/api/v1/articles' do
    post '기사 등록' do
      tags 'Articles'
      description <<~DESC
        URL로 기사를 등록합니다. 새로 등록하면 201과 slug를 주고, 등록자가 좋아요하며 요약 작업을 큐에 넣습니다.
        이미 살아 있는 기사와 겹치면 200과 그 기사의 slug를 줍니다. 422의 messages는 모든 오류 문구,
        fields.url은 url 필드 문구입니다. 회원별 시간당 5건, 전체 시간당 30건으로 제한합니다(관리자 면제).
      DESC
      consumes 'application/json'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :payload, in: :body, required: true, schema: {
        type: :object,
        properties: {
          article: { type: :object, properties: { url: { type: :string } }, required: %w[url] }
        },
        required: %w[article]
      }

      let(:Authorization) { auth_token(users(:john)) }

      response '201', '등록 성공' do
        schema type: :object,
               properties: { slug: { type: :string }, status: { type: :string, enum: %w[created] } },
               required: %w[slug status]

        let(:payload) { { article: { url: 'https://example.com/new-article' } } }

        before do
          allow(SafeHttp).to receive(:fetch).and_return(Struct.new(:body, :status, :headers).new('<html><title>Snapshot article</title></html>', 200, {}))
        end

        run_test! do |response|
          article = Article.find_by!(url: 'https://example.com/new-article')
          expect(response.parsed_body).to eq('slug' => article.slug, 'status' => 'created')
          expect(article.slug).to eq('snapshot-article')
          expect(users(:john).likes?(article)).to be(true)
          expect(ArticleJob).to have_been_enqueued.with(article.id)
          expect_api_snapshot(response, 'post_api_v1_articles_created')
        end
      end

      response '200', '이미 등록된 기사' do
        schema type: :object,
               properties: { slug: { type: :string }, status: { type: :string, enum: %w[exists] } },
               required: %w[slug status]

        let(:payload) { { article: { url: articles(:ruby_article).url } } }

        run_test! do |response|
          expect(response.parsed_body).to eq('slug' => articles(:ruby_article).slug, 'status' => 'exists')
          expect_api_snapshot(response, 'post_api_v1_articles_duplicate')
        end
      end

      response '422', '등록할 수 없는 URL' do
        schema '$ref' => '#/components/schemas/validation_failed'

        let(:payload) { { article: { url: '' } } }

        run_test! do |response|
          body = response.parsed_body
          expect(body['error']).to eq('validation_failed')
          expect(body.dig('fields', 'url')).not_to be_empty
          expect(body['messages']).not_to be_empty
          expect_api_snapshot(response, 'post_api_v1_articles_invalid_url')
        end
      end

      response '400', 'article 매개변수 없음' do
        schema type: :object,
               properties: { error: { type: :string, enum: %w[parameter_missing] }, parameter: { type: :string } },
               required: %w[error parameter]

        let(:payload) { { link: 'https://example.com/no-wrapper' } }

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'parameter_missing', 'parameter' => 'article')
          expect_api_snapshot(response, 'post_api_v1_articles_missing_parameter')
        end
      end

      response '401', '인증 실패' do
        let(:Authorization) { nil }
        let(:payload) { { article: { url: 'https://example.com/anonymous' } } }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_articles_unauthorized') }
      end

      response '429', '요청 한도 초과' do
        schema '$ref' => '#/components/schemas/rate_limited'

        let(:payload) { { article: { url: 'https://example.com/limited' } } }

        before { allow(Rails.cache).to receive(:increment).and_return(6) }

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'rate_limited', 'message' => I18n.t('posts.rate_limit_exceeded'))
          expect_api_snapshot(response, 'post_api_v1_articles_rate_limited')
        end
      end
    end
  end

  path '/api/v1/articles/search' do
    get '기사 검색' do
      tags 'Articles'
      description '전체 일치·일부 일치·의미 전용 순으로 기사를 페이지 번호로 반환합니다. 검색어는 앞뒤 공백을 다듬고 100자로 자릅니다. 결과가 없을 때만 suggestions에 비슷한 기사 제목과 태그를 담습니다. 범위를 넘는 페이지는 빈 articles와 실제 pages를 반환합니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :q, in: :query, schema: { type: :string }, required: true, description: '검색어'
      parameter name: :page, in: :query, schema: { type: :integer, minimum: 1, maximum: 4_294_967_295 }, required: false, description: '페이지 번호(1~4294967295 양의 정수, 그 밖의 값은 1)'

      response '200', '검색 결과 반환 성공' do
        schema type: :object,
               properties: {
                 articles: { type: :array, items: article_schema },
                 count: { type: :integer, description: '검색 후보 전체 수' },
                 page: { type: :integer },
                 pages: { type: :integer },
                 suggestions: { type: :array, items: { type: :string }, description: '결과가 없을 때의 추천 검색어(기사 제목)' }
               },
               required: %w[articles count page pages suggestions]

        let(:q) { 'ruby' }
        before { allow(Articles::HybridSearch).to receive(:neighbors).and_return(Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [ articles(:ruby_article).id ])) }

        run_test! do |response|
          body = response.parsed_body
          expect(body['articles'].pluck('slug')).to eq([ articles(:ruby_article).slug ])
          expect(body.slice('count', 'page', 'pages', 'suggestions')).to eq('count' => 1, 'page' => 1, 'pages' => 1, 'suggestions' => [])
        end
      end

      response '400', '검색어 없음' do
        schema type: :object,
               properties: { error: { type: :string }, parameter: { type: :string } },
               required: %w[error parameter]

        let(:q) { '   ' }

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'parameter_missing', 'parameter' => 'q')
          expect_api_snapshot(response, 'get_api_v1_articles_search_missing_query')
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

        before { load_api_state('get_api_v1_articles_others_index') }

        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_articles_others_index') }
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

        before { load_api_state('get_api_v1_articles_tag_keyword_index') }

        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_articles_tag_keyword_index') }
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
        before do
          fix_snapshot_article_times
          articles(:ruby_article).update_columns(summary_body: "## 성능 향상\n\nYJIT 개선")
        end
        run_test! do |response|
          article = JSON.parse(response.body)['article']
          expect(article['slug']).to eq('ruby-3-4-features')
          expect(article['introduction']).to eq('Ruby 3.4가 출시되었습니다.')
          expect(article['body_html']).to include('<h2', '성능 향상')
          expect(article['liked']).to be(false)
          expect(article).not_to have_key('comment_url')
          expect_api_snapshot(response, 'get_api_v1_articles_slug_detail')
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
        run_test! do |response|
          expect_api_snapshot(response, 'get_api_v1_articles_slug_not_found')
        end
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
        before { load_api_state('get_api_v1_articles_slug_similar_success') }

        run_test! do |response|
          slugs = JSON.parse(response.body)['articles'].map { |a| a['slug'] }
          expect(slugs).to include(articles(:youtube_ruby_talk).slug)
          expect(slugs).not_to include('ruby-3-4-features')
          expect_api_snapshot(response, 'get_api_v1_articles_slug_similar_success')
        end
      end

      response '404', '없거나 삭제된 기사' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:slug) { articles(:deleted_article).slug }
        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_articles_slug_similar_not_found') }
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
        before { load_api_state('get_api_v1_articles_slug_markdown_success') }

        run_test! do |response|
          expect(response.media_type).to eq('text/markdown')
          expect(response.body).to start_with("# #{articles(:ruby_article).display_title}\n")
          expect_api_snapshot(response, 'get_api_v1_articles_slug_markdown_success')
        end
      end

      # 오류 본문은 다른 API와 같은 JSON `{"error": "not_found"}`다(rescue_from).
      response '404', '없거나 삭제된 기사(JSON `{"error": "not_found"}`)' do
        let(:slug) { articles(:deleted_article).slug }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('error' => 'not_found')
          expect_api_snapshot(response, 'get_api_v1_articles_slug_markdown_not_found')
        end
      end
    end
  end

  path '/api/v1/articles/{slug}/posts' do
    get '기사 댓글 조회' do
      tags 'Articles'
      description <<~DESC
        기사 댓글을 화면 표시 순서(루트 최신순, 답글 오래된순)로 평탄화해 반환합니다.
        depth #{CommentThread::MAX_DEPTH}(루트의 직계 답글)까지만 포함합니다.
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
                   items: ArticleCommentSchema::ITEM
                 },
                 can_comment: { type: :boolean, description: '로그인 상태면 true. SPA는 작성 폼을, 아니면 로그인 안내를 보인다.' }
               },
               required: %w[posts can_comment]

        let(:slug) { articles(:ruby_article).slug }
        let(:comment) { Post.find(900_000_001) }
        before { load_api_state('get_api_v1_articles_slug_posts_success') }

        run_test! do |response|
          items = JSON.parse(response.body)['posts']
          item = items.find { |p| p['id'] == comment.id }
          expect(item['depth']).to eq(0)
          expect(item).not_to have_key('reply_url')
          # 비로그인: 작성·삭제·답글 모두 불가
          expect(JSON.parse(response.body)['can_comment']).to be(false)
          expect(item).to include('deletable' => false, 'replyable' => false)
          expect_api_snapshot(response, 'get_api_v1_articles_slug_posts_success')
        end
      end

      response '200', '로그인 사용자의 댓글 조회' do
        let(:slug) { articles(:ruby_article).slug }
        let(:Authorization) do
          post api_v1_auth_login_path, params: { user: { email: users(:john).email, password: 'password' } }, as: :json
          response.headers['Authorization']
        end
        let!(:mine) { Post.create!(body: '내 댓글', user: users(:john), article: articles(:ruby_article), post_type: :comment) }
        let!(:others_root) { Post.create!(body: '남의 루트', user: users(:jane), article: articles(:ruby_article), post_type: :comment) }
        let!(:reply) do
          Post.create!(body: '남의 답글', user: users(:jane), article: articles(:ruby_article), post_type: :comment, parent: mine)
        end
        let!(:my_reply) do
          Post.create!(body: '내 답글', user: users(:john), article: articles(:ruby_article), post_type: :comment, parent: others_root)
        end

        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['can_comment']).to be(true)
          by_id = body['posts'].index_by { |p| p['id'] }
          expect(by_id[mine.id]).to include('deletable' => true, 'replyable' => true)
          expect(by_id[others_root.id]).to include('deletable' => false, 'replyable' => true)
          expect(by_id[reply.id]).to include('deletable' => false, 'replyable' => false)
          expect(by_id[my_reply.id]).to include('deletable' => true, 'replyable' => false)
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
        end
      end

      response '200', '댓글 반환 성공' do
        let(:slug) { articles(:ruby_article).slug }

        def count_queries
          # rspec-rails 8.1.1부터 예제 전체가 한 executor 안에서 돌아 쿼리 캐시가 요청 사이에 남는다.
          ActiveRecord::Base.clear_query_caches_for_current_thread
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
          admin = users(:admin)
          [ john, jane, admin ].each { |user| attach_avatar(user) }

          # 기준 요청에도 아바타·원격 작성자·부모가 있어 각 preload의 고정 비용을 포함한다.
          # 부모 작성자와 다른 로컬 작성자도 둔다. 작성자가 부모 작성자뿐이면 preloader가 이미 읽은
          # User를 재사용해 users 조회가 하나 줄어 기준값이 낮게 잡힌다.
          root = add_comment(user: john)
          add_comment(actor: remote_actor('first'), parent: root)
          add_comment(user: jane)
          count_queries # 첫 요청의 스키마·라우트 로딩 쿼리를 측정에서 뺀다
          baseline = count_queries

          add_comment(user: admin)
          add_comment(actor: remote_actor('second'), parent: root)
          expect(count_queries).to eq(baseline)
        end
      end

      response '404', '없거나 삭제된 기사' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:slug) { articles(:deleted_article).slug }
        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_articles_slug_posts_not_found') }
      end
    end
  end

  describe '기사 목록 API 추가 케이스' do
    before { fill_home_with_recent_articles }

    it 'keyset 커서로 다음 페이지를 이어 동률 경계까지 순서대로 중복 없이 반환한다' do
      fix_snapshot_article_times
      # 홈 밖에 16개를 추가해 기본 15개 한도를 넘기고, 15~17번째에 같은 published_at을 둬 ID 타이브레이커를 검증한다.
      fixed = Time.zone.parse('2026-11-29 12:00:00')
      rows = Array.new(16) do |i|
        url = "https://older.example/#{i}"
        published_at = case i
        when 12..14 then fixed - 20.days
        when 15 then fixed - 21.days
        else fixed - (4 + i).days
        end
        { url:, origin_url: url, slug: "older-#{i}", title: "Older #{i}", title_ko: "이전 기사 #{i}",
          host: 'older.example', is_related: true, user_id: users(:john).id,
          published_at:, created_at: 4.days.ago, updated_at: fixed }
      end
      Article.insert_all!(rows)
      get '/api/v1/articles'
      expect(response).to have_http_status(:ok)
      first = response.parsed_body
      cursor = first.fetch('pagination').fetch('next_page')
      expect(cursor.is_a?(String) && !cursor.empty?).to be(true)

      get '/api/v1/articles', params: { page: cursor }
      expect(response).to have_http_status(:ok)
      second = response.parsed_body
      expect(second.dig('pagination', 'next_page')).to be_nil
      expect(second.dig('pagination', 'count')).to eq(first.dig('pagination', 'count'))
      first_slugs = first.fetch('articles').pluck('slug')
      second_slugs = second.fetch('articles').pluck('slug')
      slugs = first_slugs + second_slugs
      tied_slugs = Article.where(slug: %w[older-12 older-13 older-14]).order(id: :desc).pluck(:slug)
      expect(slugs.uniq.size).to eq(first.dig('pagination', 'count'))
      expect(slugs.size).to eq(slugs.uniq.size)
      expect(first_slugs.last).to eq(tied_slugs.first)
      expect(second_slugs.first(2)).to eq(tied_slugs.drop(1))
      expect(slugs).to eq(
        [ articles(:ruby_article).slug, articles(:korean_content_article).slug ] +
          (0..11).map { |i| "older-#{i}" } + tied_slugs + [ 'older-15' ]
      )
    end

    it '문자열로 저장된 핵심 요약도 단일 항목 배열로 반환한다' do
      source = articles(:ruby_article)
      source.update_columns(summary_key: '문자열 핵심 요약')
      get '/api/v1/articles'
      item = response.parsed_body['articles'].find { |article| article['slug'] == source.slug }
      expect(item.fetch('summary_key')).to eq([ '문자열 핵심 요약' ])
    end

    it 'search 파라미터는 무시한다' do
      get '/api/v1/articles'
      plain = response.parsed_body
      get '/api/v1/articles', params: { search: 'ruby' }
      expect(response.parsed_body).to eq(plain)
    end

    it '.jp 호스트에서는 목록의 핵심 항목과 표시 제목도 일본어 번역을 쓴다' do
      articles(:ruby_article).update_columns(summary_key_ja: [ '日本語の要点' ], title_ja: '日本語タイトル')
      host! 'ruby-news.jp'
      get '/api/v1/articles'
      item = response.parsed_body['articles'].find { |a| a['slug'] == 'ruby-3-4-features' }
      expect(item['summary_key']).to eq([ '日本語の要点' ])
      expect(item['display_title']).to eq('日本語タイトル')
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

  describe '검색 API 추가 케이스' do
    it 'q가 없으면 400이다' do
      get '/api/v1/articles/search'
      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body).to eq('error' => 'parameter_missing', 'parameter' => 'q')
    end

    it 'q가 배열이면 검색어가 아니라 400이다' do
      get '/api/v1/articles/search', params: { q: [ 'ruby' ] }
      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body).to eq('error' => 'parameter_missing', 'parameter' => 'q')
    end

    it '벡터 전용 후보의 순서를 그대로 따른다' do
      fix_snapshot_article_times
      a, b, c = articles(:ruby_article), articles(:korean_content_article), articles(:youtube_ruby_talk)
      c.update_columns(title_ko: '루비콘프 키노트') # 검색 후보는 확인된(title_ko 있는) 기사만이다.
      # id DESC([c, a, b])와 의도적으로 다른 순서([b, c, a])로 지정해 in_order_of 적용을 검증한다.
      allow(Articles::HybridSearch).to receive(:neighbors).and_return(Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [ b.id, c.id, a.id ]))

      get '/api/v1/articles/search', params: { q: 'vectoronlyprobe' }

      expect(response.parsed_body['articles'].pluck('slug')).to eq([ b.slug, c.slug, a.slug ])
      expect_api_snapshot(response, 'get_api_v1_articles_search_ranked')
    end

    it '키워드 일치 기사를 의미 전용 후보보다 앞에 둔다' do
      fix_snapshot_article_times
      ruby = articles(:ruby_article)
      korean = articles(:korean_content_article)
      allow(Articles::HybridSearch).to receive(:neighbors).and_return(
        Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [ korean.id, ruby.id ])
      )

      get '/api/v1/articles/search', params: { q: 'ruby' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.fetch('articles').pluck('slug')).to eq([ ruby.slug, korean.slug ])
      expect(response.parsed_body.slice('count', 'page', 'pages')).to eq('count' => 2, 'page' => 1, 'pages' => 1)
      expect_api_snapshot(response, 'get_api_v1_articles_search_keyword_before_semantic')
    end

    context '후보가 20개일 때' do
      before do
        fill_home_with_recent_articles(count: 20)
        allow(Articles::HybridSearch).to receive(:neighbors).and_return(Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: Article.where(host: HomeRecentArticles::HOST).order(:id).ids))
      end

      it '2페이지에 5건을 준다', :api_snapshot_time do
        get '/api/v1/articles/search', params: { q: 'vectoronlyprobe', page: 2 }
        second_response = response
        body = second_response.parsed_body
        expect(body['articles'].size).to eq(5)
        expect(body.slice('count', 'page', 'pages')).to eq('count' => 20, 'page' => 2, 'pages' => 2)

        get '/api/v1/articles/search', params: { q: 'vectoronlyprobe', page: 1 }
        first_page = response.parsed_body.fetch('articles').pluck('slug')
        second_page = body.fetch('articles').pluck('slug')
        expect(first_page + second_page).to eq(Array.new(20) { |i| "recent-article-#{i}" })
        expect(first_page & second_page).to be_empty
        expect_api_snapshot(second_response, 'get_api_v1_articles_search_second_page')
      end

      it '범위를 넘는 페이지는 빈 articles와 실제 pages를 주고 suggestions는 비운다' do
        allow(Articles::Search).to receive(:suggest)

        get '/api/v1/articles/search', params: { q: 'vectoronlyprobe', page: 999 }
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['articles']).to eq([])
        expect(response.parsed_body['pages']).to eq(2)
        expect(response.parsed_body['suggestions']).to eq([])
        expect(Articles::Search).not_to have_received(:suggest)
        expect_api_snapshot(response, 'get_api_v1_articles_search_out_of_range')
      end

      it '양의 u32 정수가 아닌 page는 1페이지다' do
        [ '0', '-1', 'abc', '2abc', ' 2', '4294967296' ].each do |page|
          get '/api/v1/articles/search', params: { q: 'vectoronlyprobe', page: }
          expect(response.parsed_body['page']).to eq(1)
          expect(response.parsed_body['articles'].size).to eq(15)
        end
      end

      it 'u32 최대 경계(4294967295)는 유효 페이지 번호로 처리해 범위 밖 응답을 준다' do
        get '/api/v1/articles/search', params: { q: 'vectoronlyprobe', page: '4294967295' }
        expect(response.parsed_body['page']).to eq(4_294_967_295)
        expect(response.parsed_body['articles']).to eq([])
        expect(response.parsed_body['count']).to eq(20)
        expect(response.parsed_body['pages']).to eq(2)
      end
    end

    it '결과가 없으면 suggest 값을 suggestions로 준다' do
      allow(Articles::HybridSearch).to receive(:neighbors).and_return(Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: []))
      allow(Articles::Search).to receive(:suggest).and_return([ '루비 3.4' ])

      get '/api/v1/articles/search', params: { q: 'rubby' }

      expect(response.parsed_body.slice('articles', 'suggestions')).to eq('articles' => [], 'suggestions' => [ '루비 3.4' ])
    end

    it '비로그인 응답의 liked와 boosted는 false다' do
      allow(Articles::HybridSearch).to receive(:neighbors).and_return(Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [ articles(:ruby_article).id ]))

      get '/api/v1/articles/search', params: { q: 'ruby' }

      expect(response.parsed_body['articles'].first.values_at('liked', 'boosted')).to eq([ false, false ])
    end
  end

  describe '등록 API 추가 케이스' do
    include Devise::Test::IntegrationHelpers

    let(:json_headers) { { 'Content-Type' => 'application/json', 'Accept' => 'application/json' } }

    before { sign_in users(:john) }

    def submit(url, headers: json_headers)
      post '/api/v1/articles', params: { article: { url: } }.to_json, headers:
    end

    def messages = response.parsed_body['messages']

    it '겹친 기사에 slug가 없으면 id를 slug 자리에 주고 좋아요·잡을 만들지 않는다' do
      existing = articles(:ruby_article)
      existing.update_columns(slug: nil)

      expect { submit existing.url }.not_to change(Like, :count)
      expect(ArticleJob).not_to have_been_enqueued

      expect(response.parsed_body).to eq('slug' => existing.id.to_s, 'status' => 'exists')
      get "/api/v1/articles/#{existing.id}"
      expect(response).to have_http_status(:ok)
    end

    it '폐기된 기사와 겹치면 좋아요·잡 없이 discarded_url 문구로 422다' do
      expect { submit articles(:deleted_article).url }.not_to change(Like, :count)
      expect(ArticleJob).not_to have_been_enqueued

      expect(response).to have_http_status(:unprocessable_content)
      expect(messages).to eq([ I18n.t('activerecord.errors.models.article.attributes.base.discarded_url') ])
    end

    it '겹친 기사를 찾지 못하면 submit_conflict 문구로 422다' do
      conflict = begin
        Article.transaction(requires_new: true) do
          articles(:ruby_article).update_columns(url: articles(:similar_article).url)
        end
      rescue ActiveRecord::RecordNotUnique => e
        e
      end
      original_new = Article.method(:new)
      allow(Article).to receive(:new) do |*args, **kwargs, &block|
        original_new.call(*args, **kwargs, &block).tap do |article|
          allow(article).to receive(:save).and_raise(conflict)
        end
      end

      submit 'https://example.com/vanished'

      expect(response).to have_http_status(:unprocessable_content)
      expect(messages).to eq([ I18n.t('activerecord.errors.models.article.attributes.base.submit_conflict') ])
    end

    it '저장 결과가 :discarded면 좋아요·잡 없이 discarded_url 문구로 422다' do
      allow(SafeHttp).to receive(:fetch).and_return(Struct.new(:body, :status, :headers).new('<html><title>Show HN: Filtered</title></html>', 200, {}))

      expect { submit 'https://example.com/show-hn' }.not_to change(Like, :count)
      expect(ArticleJob).not_to have_been_enqueued

      expect(response).to have_http_status(:unprocessable_content)
      expect(messages).to eq([ I18n.t('activerecord.errors.models.article.attributes.base.discarded_url') ])
    end

    it 'origin_url만 겹치면 항목명 없이 partial_duplicate 문구로 422다' do
      articles(:similar_article).update_columns(origin_url: 'https://example.com/partial')

      submit 'https://example.com/partial'

      expect(response).to have_http_status(:unprocessable_content)
      expect(messages).to eq([ I18n.t('activerecord.errors.models.article.attributes.base.partial_duplicate') ])
      expect(messages.join).not_to include(Article.human_attribute_name(:origin_url))
    end

    it '내부 네트워크 주소는 요청하지 않고 422다' do
      allow(SafeHttp).to receive(:fetch)

      expect { submit 'http://169.254.169.254/latest/meta-data' }.not_to change(Article, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(SafeHttp).not_to have_received(:fetch)
      expect(messages.join).to include('URL')
    end

    it 'article이 객체가 아니면 400이다' do
      post '/api/v1/articles', params: { article: 'x' }.to_json, headers: json_headers

      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body['error']).to eq('parameter_missing')
    end

    it 'url이 숫자·불리언 스칼라면 500 대신 422다' do
      [ 123, true ].each do |url|
        post '/api/v1/articles', params: { article: { url: } }.to_json, headers: json_headers

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body['error']).to eq('validation_failed')
      end
    end

    it 'url이 배열·해시면 500 대신 400이다' do
      [ [ 'x' ], { a: 1 } ].each do |url|
        post '/api/v1/articles', params: { article: { url: } }.to_json, headers: json_headers

        expect(response).to have_http_status(:bad_request)
        expect(response.parsed_body['error']).to eq('parameter_missing')
      end
    end

    it '비로그인이면 401이다' do
      sign_out users(:john)
      submit 'https://example.com/anonymous'
      expect(response).to have_http_status(:unauthorized)
    end

    context 'CSRF 보호가 켜져 있을 때' do
      around do |example|
        original = ActionController::Base.allow_forgery_protection
        ActionController::Base.allow_forgery_protection = true
        example.run
      ensure
        ActionController::Base.allow_forgery_protection = original
      end

      let(:submission_service) do
        instance_double(
          Articles::SubmissionService,
          call: Dry::Monads::Success(Articles::SubmissionService::Outcome.new(status: :exists, article: articles(:ruby_article)))
        )
      end

      before { allow(Articles::SubmissionService).to receive(:new).and_return(submission_service) }

      it '폼 인코딩 POST는 거부한다' do
        post '/api/v1/articles', params: { article: { url: articles(:ruby_article).url } },
                                 headers: { 'Content-Type' => 'application/x-www-form-urlencoded', 'Accept' => 'application/json' }
        expect(response).to have_http_status(:unprocessable_entity)
        expect(submission_service).not_to have_received(:call)
      end

      it 'JSON POST는 통과한다' do
        submit articles(:ruby_article).url
        expect(response).to have_http_status(:ok)
      end
    end

    context '레이트리밋' do
      let(:store) { ActiveSupport::Cache::MemoryStore.new }
      let(:keys) { [] }

      before do
        allow(Rails.cache).to receive(:increment) do |key, *args, **opts|
          keys << key
          store.increment(key, *args, **opts)
        end
        submission_service = instance_double(
          Articles::SubmissionService,
          call: Dry::Monads::Success(Articles::SubmissionService::Outcome.new(status: :exists, article: articles(:ruby_article)))
        )
        allow(Articles::SubmissionService).to receive(:new).and_return(submission_service)
      end

      it '같은 회원의 6번째 요청은 429다' do
        5.times { submit articles(:ruby_article).url }
        expect(response).to have_http_status(:ok)

        submit articles(:ruby_article).url

        expect(response).to have_http_status(:too_many_requests)
        expect(response.parsed_body).to eq('error' => 'rate_limited', 'message' => I18n.t('posts.rate_limit_exceeded'))
        # scope "articles"는 지운 HTML 등록과 공유하던 카운터 이름이다. 바꾸면 진행 중인 카운터가 초기화된다.
        expect(keys.uniq).to contain_exactly("rate-limit:articles:#{users(:john).id}", 'rate-limit:articles:global:all')
      end

      it '여러 회원 합산이 전체 상한에 이르면 다음 회원의 요청은 429다' do
        limit = RateLimiting::ARTICLE_CREATE_GLOBAL_LIMIT
        # 회원별 한도(시간당 5건) 아래로 나눠 보내 전체 상한만 걸리게 한다.
        limit.times do |index|
          sign_in rate_limit_user(index / 4) if (index % 4).zero?
          submit articles(:ruby_article).url
          expect(response).to have_http_status(:ok)
        end

        sign_in users(:jane)
        submit articles(:ruby_article).url

        expect(response).to have_http_status(:too_many_requests)
        expect(response.parsed_body['error']).to eq('rate_limited')
      end

      def rate_limit_user(index)
        User.create!(email: "global-limit-#{index}@example.com", username: "global_limit_#{index}", name: "Global #{index}",
                     password: 'password123', confirmed_at: Time.current)
      end

      it '관리자는 면제한다' do
        sign_in users(:admin)
        6.times { submit articles(:ruby_article).url }
        expect(response).to have_http_status(:ok)
        expect(keys).to be_empty
      end
    end
  end
end
