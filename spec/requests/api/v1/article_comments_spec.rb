# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../support/api_snapshots'
require_relative '../../../support/article_comment_schema'

RSpec.describe 'Article comments', type: :request do
  include ApiSnapshots
  include ActiveSupport::Testing::TimeHelpers

  around(:each, :api_snapshot_time) do |example|
    travel_to(Time.zone.parse('2026-11-29 12:00:00')) { example.run }
  end

  fixtures :users, :articles, :sites, :fedipub_actors

  def auth_token(user)
    post api_v1_auth_login_path, params: { user: { email: user.email, password: 'password' } }, as: :json
    response.headers['Authorization']
  end

  let(:article) { articles(:ruby_article) }
  let(:slug) { article.slug }

  def comment_on(target, user:, parent: nil)
    Post.create!(body: '<p>댓글</p>', user:, article: target, post_type: :comment, parent:)
  end

  path '/api/v1/articles/{slug}/posts' do
    post '기사 댓글 작성' do
      tags 'Articles'
      description <<~DESC
        기사에 댓글을 씁니다. parent_id를 주면 그 댓글의 답글이 됩니다.
        답글은 같은 기사의 루트 댓글에만 달 수 있습니다(depth #{CommentThread::MAX_DEPTH}까지).
        body는 HTML이며 저장 시 정제됩니다. 응답의 post는 댓글 조회 API의 항목과 같은 모양입니다.
      DESC
      consumes 'application/json'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '기사 slug'
      parameter name: :payload, in: :body, schema: {
        type: :object,
        properties: {
          post: {
            type: :object,
            properties: {
              body: { type: :string, description: 'HTML 본문' },
              parent_id: { type: :integer, nullable: true, description: '답글을 달 루트 댓글 id' }
            },
            required: %w[body]
          }
        },
        required: %w[post]
      }

      response '201', '댓글 또는 답글 작성 성공' do
        schema type: :object,
               properties: { post: ArticleCommentSchema::ITEM },
               required: %w[post]

        let(:Authorization) { auth_token(users(:john)) }
        let(:payload) { { post: { body: '<p>새 댓글</p><script>alert(1)</script><img src=x onerror="alert(2)">' } } }
        before { load_api_state('post_api_v1_articles_slug_posts_created') }

        run_test!(api_snapshot_time: true) do |response|
          item = JSON.parse(response.body)['post']
          created = Post.find(item['id'])
          expect(created).to have_attributes(article_id: article.id, user_id: users(:john).id, parent_id: nil)
          expect(created).to be_comment
          expect(created.body).not_to include('<script', 'onerror')
          expect(item['body_html']).to include('새 댓글')
          expect(item['body_html']).not_to include('<script', 'onerror')
          expect(item).to include('depth' => 0, 'deletable' => true, 'replyable' => true)
          expect(item).not_to have_key('reply_url')
          expect(item['slug']).to eq(created.slug)
          expect(item['permalink']).to eq("/posts/#{created.slug}")
          expect_api_snapshot(response, 'post_api_v1_articles_slug_posts_created', redact: [ %w[post slug], %w[post permalink] ])
        end
      end

      response '201', '댓글 또는 답글 작성 성공' do
        before { load_api_state('post_api_v1_articles_slug_posts_reply_created') }
        let(:Authorization) { auth_token(users(:john)) }
        let(:root) { Post.find_by!(slug: 'jane-article-comment') }
        let(:payload) { { post: { body: '<p>답글</p>', parent_id: root.id } } }

        run_test!(api_snapshot_time: true) do |response|
          item = JSON.parse(response.body)['post']
          created = Post.find(item['id'])
          expect(created.parent_id).to eq(root.id)
          expect(item).to include('depth' => 1, 'replyable' => false)
          expect(item['slug']).to eq(created.slug)
          expect(item['permalink']).to eq("/posts/#{created.slug}")
          expect_api_snapshot(response, 'post_api_v1_articles_slug_posts_reply_created', redact: [ %w[post slug], %w[post permalink] ])
        end
      end

      response '422', '유효성 검사 실패 또는 답글 대상 오류 (validation_failed / invalid_parent)' do
        schema anyOf: [ { '$ref' => '#/components/schemas/validation_failed' }, { '$ref' => '#/components/schemas/error' } ]

        let(:Authorization) { auth_token(users(:john)) }
        let(:payload) { { post: { body: '<p> </p>' } } }

        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['error']).to eq('validation_failed')
          expect(body['messages']).not_to be_empty
          expect_api_snapshot(response, 'post_api_v1_articles_slug_posts_blank_body')
        end
      end

      response '422', '유효성 검사 실패 또는 답글 대상 오류 (validation_failed / invalid_parent)' do
        schema anyOf: [ { '$ref' => '#/components/schemas/validation_failed' }, { '$ref' => '#/components/schemas/error' } ]
        let(:Authorization) { auth_token(users(:john)) }
        before { load_api_state('post_api_v1_articles_slug_posts_invalid_parent') }
        let(:reply) { Post.where(article_id: article.id, depth: 1).find_by!(slug: 'article-comment-reply') }
        let(:payload) { { post: { body: '<p>깊은 답글</p>', parent_id: reply.id } } }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq('invalid_parent')
          expect(Post.where(parent_id: reply.id)).to be_empty
          expect_api_snapshot(response, 'post_api_v1_articles_slug_posts_invalid_parent')
        end
      end

      response '422', '유효성 검사 실패 또는 답글 대상 오류 (validation_failed / invalid_parent)' do
        schema anyOf: [ { '$ref' => '#/components/schemas/validation_failed' }, { '$ref' => '#/components/schemas/error' } ]
        let(:Authorization) { auth_token(users(:john)) }
        let!(:other) { comment_on(articles(:youtube_ruby_talk), user: users(:john)) }
        let(:payload) { { post: { body: '<p>엉뚱한 답글</p>', parent_id: other.id } } }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq('invalid_parent')
        end
      end

      response '422', '유효성 검사 실패 또는 답글 대상 오류 (validation_failed / invalid_parent)' do
        schema anyOf: [ { '$ref' => '#/components/schemas/validation_failed' }, { '$ref' => '#/components/schemas/error' } ]
        let(:Authorization) { auth_token(users(:john)) }
        let!(:discarded_root) { comment_on(article, user: users(:john)).tap(&:discard!) }
        let(:payload) { { post: { body: '<p>삭제된 부모 답글</p>', parent_id: discarded_root.id } } }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq('invalid_parent')
        end
      end

      response '422', '유효성 검사 실패 또는 답글 대상 오류 (validation_failed / invalid_parent)' do
        schema anyOf: [ { '$ref' => '#/components/schemas/validation_failed' }, { '$ref' => '#/components/schemas/error' } ]
        let(:Authorization) { auth_token(users(:john)) }
        let(:payload) { { post: { body: '<p>배열 parent_id</p>', parent_id: [ 1 ] } } }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']).to eq('invalid_parent')
        end
      end

      response '400', '잘못된 요청 파라미터' do
        let(:Authorization) { auth_token(users(:john)) }
        let(:payload) { { post: 'not-an-object' } }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_articles_slug_posts_missing_parameter') }
      end

      response '429', '요청 한도 초과 (API 댓글 및 단문 작성 합산 시간당 20건)' do
        schema '$ref' => '#/components/schemas/rate_limited'

        let(:Authorization) { auth_token(users(:john)) }
        let(:payload) { { post: { body: '<p>한도 초과</p>' } } }

        before do
          # 로그인(auth_token)도 다른 키로 increment를 부르므로 기본 동작을 먼저 연다.
          allow(Rails.cache).to receive(:increment).and_call_original
          allow(Rails.cache).to receive(:increment).with("rate-limit:posts:#{users(:john).id}", 1, anything).and_return(21)
        end

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'rate_limited', 'message' => I18n.t('posts.rate_limit_exceeded'))
        end
      end

      response '401', '인증 실패' do
        let(:Authorization) { nil }
        let(:payload) { { post: { body: '<p>익명</p>' } } }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_articles_slug_posts_unauthorized') }
      end

      response '404', '없는 기사' do
        let(:Authorization) { auth_token(users(:john)) }
        let(:slug) { 'no-such-article' }
        let(:payload) { { post: { body: '<p>댓글</p>' } } }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_articles_slug_posts_not_found') }
      end
    end
  end

  path '/api/v1/articles/{slug}/posts/{id}' do
    delete '기사 댓글 삭제' do
      tags 'Articles'
      description '내가 쓴 댓글을 삭제합니다. 답글도 함께 삭제됩니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '기사 slug'
      parameter name: :id, in: :path, type: :integer, required: true, description: '댓글 id'

      let!(:comment) { comment_on(article, user: users(:john)) }
      let(:id) { comment.id }

      response '200', '삭제 성공' do
        schema type: :object, properties: { id: { type: :integer } }, required: %w[id]

        let(:Authorization) { auth_token(users(:john)) }
        # 바깥 let!이 먼저 부르므로 상태도 여기서 넣는다.
        let(:comment) do
          load_api_state('delete_api_v1_articles_slug_posts_id_success')
          Post.find_by!(slug: 'article-comment')
        end
        let!(:reply) { Post.find_by!(slug: 'article-comment-reply') }

        run_test! do |response|
          expect(Post.exists?(comment.id)).to be(false)
          expect(Post.exists?(reply.id)).to be(false)
          expect_api_snapshot(response, 'delete_api_v1_articles_slug_posts_id_success')
        end
      end

      response '404', '없는 댓글 또는 이미 삭제된 댓글(다른 기사 포함)' do
        let(:Authorization) { auth_token(users(:john)) }

        before { comment.destroy! }

        run_test!
      end

      response '403', '남의 댓글' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:Authorization) { auth_token(users(:john)) }
        let(:comment) do
          load_api_state('delete_api_v1_articles_slug_posts_id_forbidden')
          Post.find_by!(slug: 'jane-article-comment')
        end

        run_test! do |response|
          expect(Post.kept.exists?(comment.id)).to be(true)
          expect_api_snapshot(response, 'delete_api_v1_articles_slug_posts_id_forbidden')
        end
      end

      response '404', '없는 댓글 또는 이미 삭제된 댓글(다른 기사 포함)' do
        let(:Authorization) { auth_token(users(:john)) }
        let(:slug) { articles(:youtube_ruby_talk).slug }
        let(:comment) do
          load_api_state('delete_api_v1_articles_slug_posts_id_not_found')
          Post.find_by!(slug: 'article-comment')
        end

        run_test! { |response| expect_api_snapshot(response, 'delete_api_v1_articles_slug_posts_id_not_found') }
      end

      response '401', '인증 실패' do
        let(:Authorization) { nil }

        run_test!
      end
    end
  end
end
