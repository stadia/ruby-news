# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'API V1 Articles', type: :request do
  fixtures :articles, :users, :sites, :fedipub_actors

  def self.article_schema
    {
      type: :object,
      properties: {
        slug: { type: :string },
        title: { type: :string },
        title_ko: { type: :string, nullable: true },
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
      required: %w[slug title url host is_related likers_count posts_count created_at updated_at tags liked boosted boosts_count]
    }
  end

  def self.pagination_schema
    {
      type: :object,
      properties: {
        page: { type: :string, nullable: true, description: 'keyset 페이지네이션 커서 (nullable)' },
        next_page: { type: :string, nullable: true, description: '다음 페이지 keyset 커서' },
        limit: { type: :integer }
      },
      required: %w[limit]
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
        display_title: { type: :string },
        introduction: { type: :string, nullable: true },
        body_html: { type: :string, nullable: true, description: '서버에서 sanitize한 본문 HTML' },
        conclusion: { type: :string, nullable: true },
        thumbnail_url: { type: :string, nullable: true, description: '같은 출처 상대 경로(rails_blob_path)' }
      ),
      required: base[:required] + %w[display_title]
    }
  end

  path '/api/v1/articles' do
    get '기사 목록 조회' do
      tags 'Articles'
      description '확인된(confirmed) 기사 목록을 페이지네이션과 함께 반환합니다.'
      produces 'application/json'
      security []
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
        run_test!
      end
    end
  end

  path '/api/v1/articles/others' do
    get '기타 기사 조회' do
      tags 'Articles'
      description '관련(is_related) 기사가 아닌 기사들을 페이지네이션과 함께 반환합니다.'
      produces 'application/json'
      security []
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
      description '특정 태그 키워드가 포함된 기사 목록을 페이지네이션과 함께 반환합니다.'
      produces 'application/json'
      security []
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
      description 'AI 요약(핵심 항목·서론·본문 HTML·결론)을 포함한 기사 상세를 반환합니다.'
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
          expect(article['introduction']).to eq('Ruby 3.4가 출시되었습니다.')
          expect(article['body_html']).to include('성능 향상')
          expect(article['liked']).to be(false)
        end
      end

      response '200', '본문 HTML은 sanitize된다' do
        let(:slug) { articles(:ruby_article).slug }
        before do
          articles(:ruby_article).update_columns(
            summary_body: "안전한 문단\n\n<script>alert(1)</script>\n\n<img src=x onerror=\"alert(2)\">\n\n[링크](javascript:alert(3))"
          )
        end

        run_test! do |response|
          html = JSON.parse(response.body)['article']['body_html']
          expect(html).to include('안전한 문단')
          expect(html).not_to include('<script')
          expect(html).not_to include('onerror')
          expect(html).not_to include('javascript:')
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
      description '임베딩 코사인 거리로 가까운 기사를 최대 4건 반환합니다. 임베딩이 없으면 빈 배열입니다.'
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

      response '404', '없는 기사' do
        let(:slug) { 'no-such-article' }
        run_test!
      end
    end
  end

  path '/api/v1/articles/{slug}/posts' do
    get '기사 댓글 조회' do
      tags 'Articles'
      description <<~DESC
        기사 댓글을 화면 표시 순서(루트 최신순, 답글 오래된순)로 평탄화해 반환합니다.
        depth는 들여쓰기 단계, reply_url은 답글 작성 화면(같은 출처 상대 경로)입니다.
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
                       body: { type: :string },
                       created_at: { type: :string, format: 'date-time' },
                       likes_count: { type: :integer },
                       liked: { type: :boolean },
                       author_name: { type: :string, nullable: true },
                       author_avatar_url: { type: :string, nullable: true },
                       depth: { type: :integer },
                       reply_url: { type: :string, nullable: true }
                     },
                     required: %w[id body created_at depth liked likes_count]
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

      response '404', '없는 기사' do
        let(:slug) { 'no-such-article' }
        run_test!
      end
    end
  end
end
