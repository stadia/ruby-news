# frozen_string_literal: true
# rbs_inline: enabled

require 'swagger_helper'

RSpec.describe 'API V1 Home', type: :request do
  fixtures :articles, :users, :sites, :fedipub_actors, :tags

  def self.home_schema
    {
      type: :object,
      properties: {
        featured: {
          type: :array,
          description: '대표 기사(최대 3개). 기사 목록 필드에 hero·card 썸네일 URL을 더한다.',
          items: featured_schema
        },
        articles: { type: :array, description: '대표 기사를 뺀 최신 기사', items: article_schema },
        recent_comments: {
          type: :array,
          description: '삭제되지 않은 기사에 달린 최신 댓글(최대 10개)',
          items: {
            type: :object,
            properties: {
              id: { type: :integer },
              excerpt: { type: :string, description: '태그를 뺀 본문 앞 80자' },
              created_at: { type: :string, format: 'date-time' },
              author_name: { type: :string, nullable: true },
              author_host: { type: :string, nullable: true },
              author_avatar_url: { type: :string, nullable: true },
              article_url: { type: :string, nullable: true, description: '댓글이 달린 기사 경로(같은 출처 상대 경로)' }
            },
            required: %w[id excerpt created_at author_name author_host author_avatar_url article_url]
          }
        }
      },
      required: %w[featured articles recent_comments]
    }
  end

  def self.article_schema
    {
      type: :object,
      properties: {
        slug: { type: :string },
        title: { type: :string },
        title_ko: { type: :string, nullable: true },
        display_title: { type: :string },
        author_name: { type: :string, nullable: true },
        author_url: { type: :string, nullable: true },
        url: { type: :string },
        host: { type: :string },
        is_related: { type: :boolean },
        likers_count: { type: :integer },
        posts_count: { type: :integer },
        published_at: { type: :string, format: 'date-time', nullable: true },
        created_at: { type: :string, format: 'date-time' },
        updated_at: { type: :string, format: 'date-time' },
        summary_key: { type: :array, nullable: true, items: { type: :string } },
        tags: { type: :array, items: { type: :string } },
        liked: { type: :boolean },
        boosted: { type: :boolean },
        boosts_count: { type: :integer }
      },
      required: %w[slug title display_title url host is_related likers_count posts_count created_at updated_at tags liked boosted boosts_count]
    }
  end

  def self.featured_schema
    base = article_schema
    {
      type: :object,
      properties: base[:properties].merge(
        thumbnail_url: { type: :string, nullable: true, description: 'hero 변형(1200x675) URL' },
        thumbnail_card_url: { type: :string, nullable: true, description: 'card 변형(600x338) URL. srcset용' }
      ),
      required: base[:required] + %w[thumbnail_url thumbnail_card_url]
    }
  end

  def capture_queries
    queries = []
    callback = lambda do |_name, _start, _finish, _id, payload|
      sql = payload[:sql]
      queries << sql if sql && payload[:name] != 'SCHEMA'
    end
    ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') { yield }
    queries
  end

  # HomeFeed 기사는 without_toast라 본문이 없어 저장 가능한 레코드로 다시 읽어 붙인다.
  def attach_thumbnail(article)
    png = Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==')
    Article.find(article.id).thumbnail.attach(io: StringIO.new(png), filename: "#{article.slug}.png", content_type: 'image/png')
  end

  def add_comment(article, body: '<p>댓글</p>', user: users(:john))
    Post.create!(body:, user:, article:, post_type: :comment)
  end

  path '/api/v1/home' do
    get '홈 화면 데이터' do
      tags 'Home'
      description '홈(/)의 대표 기사, 대표 기사를 뺀 최신 기사, 최근 댓글을 한 번에 반환합니다. 로그인 상태면 liked/boosted가 사용자 기준으로 채워진다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]

      response '200', '홈 데이터 반환 성공' do
        schema home_schema

        before { add_comment(articles(:ruby_article)) }

        run_test! do |response|
          body = response.parsed_body
          expect(body['featured']).not_to be_empty
          expect(body['recent_comments']).not_to be_empty
          expect(body['articles'].pluck('slug') & body['featured'].pluck('slug')).to be_empty
        end
      end
    end
  end

  describe '내용' do
    include Devise::Test::IntegrationHelpers

    it '비로그인이면 liked·boosted가 false다' do
      get '/api/v1/home'

      items = response.parsed_body.values_at('featured', 'articles').flatten
      expect(items).not_to be_empty
      expect(items.pluck('liked', 'boosted').flatten.uniq).to eq([ false ])
    end

    it '로그인하면 사용자 기준 liked·boosted를 채운다' do
      user = users(:john)
      featured = HomeFeed.featured.first
      Like.create!(actor: user.fedipub_actor, likeable: featured, created_at: Time.current)
      Boost.create!(actor: user.fedipub_actor, boostable: featured)
      sign_in user

      get '/api/v1/home'

      slug = featured.slug
      item = response.parsed_body.values_at('featured', 'articles').flatten.find { |a| a['slug'] == slug }
      expect(item).to include('liked' => true, 'boosted' => true)
      others = response.parsed_body.values_at('featured', 'articles').flatten.reject { |a| a['slug'] == slug }
      expect(others.pluck('liked')).to all(be(false))
    end

    it '썸네일이 있으면 hero·card URL을, 없으면 null을 낸다' do
      featured = HomeFeed.featured
      attach_thumbnail(featured.first)

      get '/api/v1/home'

      items = response.parsed_body['featured'].index_by { |a| a['slug'] }
      with = items.fetch(featured.first.slug)
      expect(with['thumbnail_url']).to be_present
      expect(with['thumbnail_card_url']).to be_present
      others = items.except(featured.first.slug).values
      expect(others).not_to be_empty
      expect(others.pluck('thumbnail_url', 'thumbnail_card_url').flatten).to all(be_nil)
    end

    it '댓글 발췌는 태그를 빼고 80자로 자른다' do
      article = articles(:ruby_article)
      add_comment(article, body: "<p>#{'가' * 100}</p>")

      get '/api/v1/home'

      comment = response.parsed_body['recent_comments'].first
      expect(comment['excerpt'].length).to eq(80)
      expect(comment['excerpt']).not_to include('<')
      expect(comment['excerpt']).to end_with('...')
      expect(comment).to include(
        'author_name' => users(:john).full_name,
        'article_url' => "/articles/#{article.slug}"
      )
    end

    it '대표·최신 기사가 없으면 빈 배열이다' do
      Article.update_all(deleted_at: Time.current)

      get '/api/v1/home'

      expect(response.parsed_body).to eq('featured' => [], 'articles' => [], 'recent_comments' => [])
    end

    it 'liked 조회와 썸네일·댓글 작성자 로딩을 기사 수와 무관한 쿼리로 끝낸다' do
      user = users(:john)
      Like.create!(actor: user.fedipub_actor, likeable: articles(:ruby_article), created_at: Time.current)
      HomeFeed.featured.each { |a| attach_thumbnail(a) }
      add_comment(articles(:ruby_article))
      add_comment(articles(:ruby_article), user: users(:jane))
      sign_in user
      get '/api/v1/home' # 변형 처리(variant 레코드 생성)는 첫 요청에서만 일어나므로 측정 밖에서 끝낸다

      queries = capture_queries { get '/api/v1/home' }

      expect(response).to have_http_status(:ok)
      expect(queries.grep(/"likes"/).size).to eq(1)
      # 주요·보충 대표 기사 조회와 작성자 아바타가 각각 배치 preload로 읽는 횟수의 상한이다. 대표 기사 3개를 기사별로 읽으면 넘는다.
      expect(queries.grep(/FROM "active_storage_blobs"/).size).to be <= 4
      expect(queries.grep(/FROM "active_storage_attachments"/).size).to be <= 8
      # 기사 작성자는 주요·보충 조회가 한 번씩, 댓글 작성자(john·jane)는 IN 한 번으로 읽는다(current_user 조회는 LIMIT가 붙어 제외된다).
      expect(queries.grep(/FROM "users" WHERE "users"\."id" = \$1\z/).size).to be <= 2
      expect(queries.grep(/FROM "users" WHERE "users"\."id" IN/).size).to eq(1)
    end
  end
end
