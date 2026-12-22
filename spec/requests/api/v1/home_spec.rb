# frozen_string_literal: true
# rbs_inline: enabled

require 'swagger_helper'
require_relative '../../../support/api_snapshots'

RSpec.describe 'API V1 Home', type: :request do
  include ApiSnapshots
  include ActiveSupport::Testing::TimeHelpers

  around(:each, :api_snapshot_time) do |example|
    travel_to(Time.zone.parse('2026-11-29 12:00:00')) { example.run }
  end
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

  def add_comment(article, body: '<p>댓글</p>', user: users(:john), id: nil)
    Post.create!(id:, body:, user:, article:, post_type: :comment)
  end

  path '/api/v1/home' do
    get '홈 화면 데이터' do
      tags 'Home'
      description '홈(/)의 대표 기사, 대표 기사를 뺀 최신 기사, 최근 댓글을 한 번에 반환합니다. 로그인 상태면 liked/boosted가 사용자 기준으로 채워진다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]

      response '200', '홈 데이터 반환 성공' do
        schema home_schema

        before do
          fix_snapshot_article_times
          add_comment(articles(:ruby_article), id: 900_000_001)
        end

        run_test!(api_snapshot_time: true) do |response|
          body = response.parsed_body
          expect(body['featured']).not_to be_empty
          expect(body['recent_comments']).not_to be_empty
          expect(body['articles'].pluck('slug') & body['featured'].pluck('slug')).to be_empty
          expect(response.headers['Cache-Control'].to_s).not_to include('public')
          expect(response.headers['Set-Cookie']).to be_nil
          expect_api_snapshot(response, 'get_api_v1_home_with_comment')
        end
      end
    end
  end

  describe '내용' do
    include Devise::Test::IntegrationHelpers

    it '비로그인이면 liked·boosted가 false다', :api_snapshot_time do
      fix_snapshot_article_times
      get '/api/v1/home'

      items = response.parsed_body.values_at('featured', 'articles').flatten
      expect(items).not_to be_empty
      expect(items.pluck('liked', 'boosted').flatten.uniq).to eq([ false ])
      expect_api_snapshot(response, 'get_api_v1_home_anonymous')
    end

    it '로그인하면 사용자 기준 liked·boosted를 채운다', :api_snapshot_time do
      fix_snapshot_article_times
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
      expect_api_snapshot(response, 'get_api_v1_home_authenticated')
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

    it '댓글 발췌는 HTML 엔티티를 문자로 풀어 낸다' do
      add_comment(articles(:ruby_article), body: '<p>a && b "q" &lt;tag&gt;</p>')

      get '/api/v1/home'

      excerpt = response.parsed_body['recent_comments'].first['excerpt']
      expect(excerpt).to eq('a && b "q" <tag>')
    end

    it '대표·최신 기사가 없으면 빈 배열이다' do
      Article.update_all(deleted_at: Time.current)

      get '/api/v1/home'

      expect(response.parsed_body).to eq('featured' => [], 'articles' => [], 'recent_comments' => [])
      expect_api_snapshot(response, 'get_api_v1_home_empty')
    end

    describe '쿼리 수' do
      let(:sites_pool) { [ sites(:ruby_weekly), sites(:rails_blog), sites(:hacker_news_ruby) ] }
      let(:users_pool) { [ users(:john), users(:jane), users(:admin) ] }

      # HomeRecentArticles와 같은 모양으로 직접 넣어 대표(likers_count > 0)·최신 기사를 통제한다.
      def insert_articles(prefix, count, likers_count: 0)
        now = Time.current
        rows = Array.new(count) do |i|
          url = "https://#{prefix}.example/#{i}"
          { title: "#{prefix} #{i}", title_ko: "#{prefix} 기사 #{i}", url:, origin_url: url, host: "#{prefix}.example",
            slug: "#{prefix}-#{i}", published_at: now - i.minutes, created_at: now - i.minutes, updated_at: now,
            is_related: true, likers_count:, user_id: users_pool[i % 3].id, site_id: sites_pool[i % 3].id }
        end
        Article.insert_all!(rows)
        Article.where(slug: rows.pluck(:slug)).order(:created_at).to_a
      end

      def decorate(articles) # 태그와 썸네일을 붙인다(HomeFeed 기사는 without_toast라 다시 읽는다)
        articles.each do |article|
          record = Article.find(article.id)
          record.update!(tag_list: %w[ruby rails])
          attach_thumbnail(record)
        end
      end

      def remote_actor(name)
        url = "https://remote.example/users/#{name}"
        Fedipub::Actor.create!(username: name, federated_url: url, server: 'remote.example', local: false,
                               actor_type: 'Person', inbox_url: "#{url}/inbox", outbox_url: "#{url}/outbox")
      end

      def attach_avatar(user)
        File.open(Rails.root.join('public/apple-touch-icon.png')) do |image|
          user.avatar.attach(io: image, filename: 'avatar.png', content_type: 'image/png')
        end
      end

      def comment_on(article, user: nil, actor: nil)
        Post.create!(body: '<p>댓글</p>', user:, fedipub_actor: actor, article:, post_type: :comment)
      end

      def measure_home
        queries = capture_queries { get '/api/v1/home' }
        expect(response).to have_http_status(:ok)
        # preload는 id가 하나면 `= $1`, 여럿이면 `IN (...)`이라 데이터 양에 따라 모양이 갈린다. 같은 쿼리로 접어 센다.
        folded = queries.map do |sql|
          sql.gsub(/\$\d+/, '$n').gsub(/\$n(?:, \$n)+/, '$n')
            .gsub(/("(?:id|record_id|blob_id|taggable_id)") = \$n/, '\1 IN ($n)')
        end
        [ folded.tally, response.parsed_body ]
      end

      it '대표·최신 기사, 댓글과 작성자가 늘어도 쿼리 수가 같다' do
        Article.update_all(created_at: 3.days.ago) # 픽스처 기사를 대표·최신 창 밖으로 뺀다
        featured = insert_articles('feat', 3, likers_count: 1)
        latest = insert_articles('late', 9)
        # 변형 처리는 첫 호출에만 드는 파생 이미지 쿼리라 제외한다(원본 attachment·blob은 실제로 조회한다).
        variant = instance_double(ActiveStorage::VariantWithRecord, url: 'https://example.com/image.png')
        allow_any_instance_of(ActiveStorage::VariantWithRecord).to receive(:processed).and_return(variant)

        # 기준선: 모든 종류의 preload(태그·썸네일·아바타·원격 작성자)가 한 건씩은 실제로 일어나게 한다.
        decorate([ featured.first, latest.first ])
        attach_avatar(users(:john))
        comment_on(latest.first, user: users(:john))
        comment_on(latest.second, actor: remote_actor('base'))
        Like.create!(actor: users(:john).fedipub_actor, likeable: featured.first, created_at: Time.current)
        sign_in users(:john)
        get '/api/v1/home' # 첫 요청은 로그인 사용자 조회가 세션을 거치지 않으므로 측정 밖에서 한 번 거친다

        base_queries, base_body = measure_home

        # 확대: 대표 나머지·최신 기사에도 태그·썸네일을 붙이고(최신 14개가 24시간 안이라 전부 나온다),
        # 서로 다른 기사에 아바타 있는 사용자·없는 사용자·원격 작성자 댓글을 늘린다(총 9개, 상한 10개 이내).
        decorate(featured.drop(1) + latest.drop(1) + insert_articles('more', 5))
        more = Article.where('slug LIKE ?', 'more-%').order(:created_at).to_a
        attach_avatar(users(:jane))
        [ [ users(:jane), nil ], [ users(:admin), nil ], [ nil, remote_actor('a') ], [ nil, remote_actor('b') ] ].each_with_index do |(user, actor), i|
          comment_on(more[i], user:, actor:)
        end
        comment_on(featured.second, user: users(:jane))
        comment_on(featured.third, actor: remote_actor('c'))
        comment_on(latest.third, user: users(:john))

        scaled_queries, scaled_body = measure_home

        expect(base_body.transform_values(&:size)).to eq('featured' => 3, 'articles' => 9, 'recent_comments' => 2)
        expect(scaled_body.transform_values(&:size)).to eq('featured' => 3, 'articles' => 14, 'recent_comments' => 9)
        expect(scaled_body['featured'].pluck('thumbnail_url')).to all(be_present)
        expect(scaled_body['featured'].flat_map { it['tags'] }.uniq).to match_array(%w[ruby rails])
        expect(scaled_body['recent_comments'].pluck('article_url').uniq.size).to eq(9)
        expect(scaled_body['recent_comments'].pluck('author_avatar_url').compact).not_to be_empty
        expect(scaled_body['recent_comments'].pluck('author_host').compact).not_to be_empty
        expect(base_queries.select { |sql, _| sql.include?('FROM "likes"') }.values).to eq([ 1 ])
        expect(scaled_queries).to eq(base_queries)
      end
    end
  end
end
