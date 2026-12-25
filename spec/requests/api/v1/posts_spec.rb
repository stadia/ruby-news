# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../support/api_snapshots'
require_relative '../../../support/post_schema'

RSpec.describe 'Posts', type: :request do
  include ApiSnapshots
  include ActiveSupport::Testing::TimeHelpers

  around(:each, :api_snapshot_time) do |example|
    travel_to(Time.zone.parse('2026-11-29 12:00:00')) { example.run }
  end

  fixtures :users, :fedipub_actors, :articles, :sites

  def auth_token(user)
    post api_v1_auth_login_path, params: { user: { email: user.email, password: 'password' } }, as: :json
    response.headers['Authorization']
  end

  let(:root) { Post.create!(body: '<p>원글</p>', user: users(:john)) }

  path '/api/v1/posts/{slug}' do
    get '글 스레드 조회' do
      tags 'Posts'
      description <<~DESC
        짧은 글(블로그 제외)과 그 스레드를 반환합니다. 답글의 slug로 요청해도 원글(root) 기준 스레드를 줍니다.
        발행되고 삭제되지 않은 글만 보이며, 작성자는 자기 초안도 봅니다. 초안 답글은 스레드에 넣지 않습니다.
        로그인 상태면 liked·boosted·owned가 사용자 기준으로 채워집니다.
      DESC
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '글 slug'

      response '200', '스레드 반환 성공' do
        schema PostSchema::THREAD

        let(:root) { Post.find_by!(slug: 'thread-root') }
        let(:later) { Post.find_by!(slug: 'thread-later') }
        let(:same_time_first) { Post.find_by!(slug: 'thread-same-time-first') }
        let(:same_time_second) { Post.find_by!(slug: 'thread-same-time-second') }
        let(:remote_reply) { Post.find_by!(slug: 'thread-remote') }
        let(:remote_actor) { remote_reply.fedipub_actor }
        before { load_api_state('get_api_v1_posts_slug_thread') }
        let(:slug) { root.slug }

        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['can_reply']).to be(true)
          expect(body['root']).to include('id' => root.id, 'depth' => 0, 'permalink' => "/posts/#{root.slug}",
                                          'author_username' => 'john', 'author_actor_path' => nil,
                                          'author_name' => '존 도',
                                          'liked' => false, 'boosted' => false, 'owned' => false)
          expect(body['replies'].pluck('id')).to eq([ remote_reply.id, same_time_first.id, same_time_second.id, later.id ])
          remote = body['replies'].first
          expect(remote).to include('author_username' => nil, 'author_actor_path' => "/actors/#{remote_actor.id}",
                                    'author_name' => '원격 작성자',
                                    'author_address' => '@remote_writer@remote.example',
                                    'parent_id' => root.id, 'parent_author_name' => users(:john).name)
          expect(body['replies'].all? { |r| r['owned'] == false && r['liked'] == false }).to be(true)
          expect_api_snapshot(response, 'get_api_v1_posts_slug_thread')
        end
      end

      response '200', '짧은 글 본문 정제' do
        let(:slug) { root.slug }

        # before_save가 저장 시 먼저 정제하므로, 렌더 시점 sanitize를 검증하려고 콜백을 우회해 원본을 심는다.
        before { root.update_column(:body, '<p><strong>굵게</strong></p><script>alert(1)</script>') }

        run_test! do |response|
          html = JSON.parse(response.body).dig('root', 'body_html')
          expect(html).to include('<strong>굵게</strong>')
          expect(html).not_to include('<script')
        end
      end

      response '200', '본인 초안은 답글 불가로 보인다' do
        let(:Authorization) { auth_token(users(:john)) }
        let(:slug) { root.tap { |p| p.update!(status: :draft) }.slug }

        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['can_reply']).to be(false)
          expect(body['root']['owned']).to be(true)
        end
      end

      response '404', '볼 수 없는 글' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        context '남의 초안' do
          let(:Authorization) { auth_token(users(:jane)) }
          let(:slug) { root.tap { |p| p.update!(status: :draft) }.slug }

          run_test! { |response| expect(JSON.parse(response.body)).to eq('error' => 'not_found') }
        end

        context '초안 root의 발행된 자식' do
          let!(:draft_root) { Post.create!(body: '<p>비공개 초안 원글</p>', user: users(:john), status: :draft) }
          let!(:published_child) { Post.create!(body: '<p>발행된 답글</p>', user: users(:jane), parent: draft_root) }
          let(:slug) { published_child.slug }

          run_test! do |response|
            expect(JSON.parse(response.body)).to eq('error' => 'not_found')
            expect(response.body).not_to include('비공개 초안 원글')
          end
        end

        context '폐기된 글' do
          let(:slug) { root.tap(&:discard).slug }

          run_test!
        end

        context '블로그 slug' do
          let(:blog) { Post.published_blog.find_by!(slug: 'api-blog-thread') }
          let(:slug) { blog.slug }
          before { load_api_state('get_api_v1_posts_slug_not_found') }

          run_test! { |response| expect_api_snapshot(response, 'get_api_v1_posts_slug_not_found') }
        end
      end
    end

    delete '블로그 글 삭제' do
      tags 'Posts'
      description <<~DESC
        내가 쓴 블로그 글을 삭제합니다(soft delete). 경로에는 id나 slug를 씁니다.
        블로그가 아닌 글은 404, 남의 글은 403입니다.
      DESC
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '글 id 또는 slug'

      let!(:blog) do
        Post.create!(title: '긴 글', body: '<p>본문</p>', user: users(:john), post_type: :blog,
                     status: :published, published_at: Time.current, slug: 'api-delete-blog')
      end
      let(:slug) { blog.slug }

      response '200', '삭제 성공' do
        schema type: :object, properties: { id: { type: :integer } }, required: %w[id]

        let(:Authorization) { auth_token(users(:john)) }
        # 바깥 let!이 먼저 부르므로 상태도 여기서 넣는다.
        let(:blog) do
          load_api_state('delete_api_v1_posts_slug_success')
          Post.find_by!(slug: 'api-blog-thread')
        end

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('id' => blog.id)
          expect(blog.reload).to be_discarded
          expect(flash[:notice]).to be_nil
          expect_api_snapshot(response, 'delete_api_v1_posts_slug_success')
        end
      end

      response '200', 'id로도 삭제한다' do
        let(:Authorization) { auth_token(users(:john)) }
        let(:slug) { blog.id.to_s }

        run_test! { expect(blog.reload).to be_discarded }
      end

      response '403', '남의 글' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:Authorization) { auth_token(users(:john)) }
        let(:blog) do
          load_api_state('delete_api_v1_posts_slug_forbidden')
          Post.find_by!(slug: 'jane-blog-post')
        end

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('error' => 'forbidden')
          expect(blog.reload).not_to be_discarded
          expect_api_snapshot(response, 'delete_api_v1_posts_slug_forbidden')
        end
      end

      response '404', '블로그가 아닌 글 또는 남의 초안' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        context '블로그가 아닌 글' do
          let(:Authorization) { auth_token(users(:john)) }
          let(:root) { Post.find_by!(slug: 'thread-root') }
          let(:slug) { root.slug }
          before { load_api_state('delete_api_v1_posts_slug_not_found') }

          run_test! do |response|
            expect(root.reload).not_to be_discarded
            expect_api_snapshot(response, 'delete_api_v1_posts_slug_not_found')
          end
        end

        context '남의 초안 블로그' do
          let(:Authorization) { auth_token(users(:jane)) }
          let(:slug) { blog.tap { |p| p.update!(status: :draft) }.slug }

          run_test! do |response|
            expect(JSON.parse(response.body)).to eq('error' => 'not_found')
            expect(blog.reload).not_to be_discarded
          end
        end
      end

      response '401', '인증 실패' do
        let(:Authorization) { nil }

        run_test! { expect(blog.reload).not_to be_discarded }
      end
    end
  end

  path '/api/v1/posts' do
    post '글 작성' do
      tags 'Posts'
      description <<~DESC
        parent_id가 없으면 새 단문을 씁니다(멘션·태그 없음, 바로 발행). parent_id가 있으면 글 스레드에 답글을 씁니다(키를 넣었는데 null·빈 문자열이면 422 invalid_parent).
        답글은 직접 부모와 원글(root)이 발행·미폐기 상태가 아니면 404 not_found입니다.
        직접 부모와 원글은 공개이지만 중간 조상에 비공개 글이 있거나, 기사 댓글 스레드에서 깊이 제한(CommentThread::MAX_DEPTH) 또는 폐기 기사를 위반하면 422 invalid_parent입니다.
        원글에 기사가 있으면 답글도 그 기사를 잇고(comment 타입으로 저장), 본문에 부모 작성자 멘션이 없으면 앞에 붙입니다.
        새 글·답글은 기사 댓글 API와 합산해 시간당 20건까지 쓸 수 있습니다. 응답의 post는 스레드 조회 API의 항목과 같은 모양입니다.
      DESC
      consumes 'application/json'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :payload, in: :body, required: true, schema: {
        type: :object,
        properties: {
          post: {
            type: :object,
            properties: {
              body: { type: :string, description: 'HTML 본문' },
              parent_id: { type: :integer, description: '답글을 달 글 id. 생략하면 새 글을 쓴다' }
            },
            required: %w[body]
          }
        },
        required: %w[post]
      }

      let(:Authorization) { auth_token(users(:john)) }
      let(:payload) { { post: { body: '<p>답글</p>', parent_id: root.id } } }

      response '201', '글 작성 성공' do
        schema type: :object, properties: { post: PostSchema::ITEM }, required: %w[post]

        let(:root) { Post.find_by!(slug: 'thread-root') }
        before { load_api_state('post_api_v1_posts_reply_created') }

        run_test!(api_snapshot_time: true) do |response|
          item = JSON.parse(response.body)['post']
          expect(item).to include('parent_id' => root.id, 'depth' => 1, 'owned' => true, 'post_type' => 'short')
          created = Post.find(item['id'])
          expect(created).to have_attributes(user_id: users(:john).id, parent_id: root.id)
          expect(created.body).to include('@john')
          expect(item['slug']).to eq(created.slug)
          expect(item['permalink']).to eq("/posts/#{created.slug}")
          expect_api_snapshot(response, 'post_api_v1_posts_reply_created', redact: [ %w[post slug], %w[post permalink] ])
        end
      end

      response '201', '글 작성 성공' do
        schema type: :object, properties: { post: PostSchema::ITEM }, required: %w[post]

        let(:payload) { { post: { body: '<p>안녕</p>', tag_list: 'ruby' } } }
        before { load_api_state('post_api_v1_posts_created') }

        run_test!(api_snapshot_time: true) do |response|
          item = JSON.parse(response.body)['post']
          expect(item).to include('parent_id' => nil, 'post_type' => 'short', 'status' => 'published', 'owned' => true)
          expect(item['published_at']).to be_present
          created = Post.find(item['id'])
          expect(created.body.to_s).not_to include('@john')
          expect(created.tag_list).to be_empty
          expect(item['slug']).to eq(created.slug)
          expect(item['permalink']).to eq("/posts/#{created.slug}")
          expect_api_snapshot(response, 'post_api_v1_posts_created', redact: [ %w[post slug], %w[post permalink] ])
        end
      end

      response '401', '인증 실패' do
        let(:Authorization) { nil }

        context '새 글' do
          let(:payload) { { post: { body: '<p>안녕</p>' } } }

          run_test! { |response| expect_api_snapshot(response, 'post_api_v1_posts_unauthorized') }
        end

        context '답글' do
          run_test!
        end
      end

      response '400', '잘못된 요청 파라미터' do
        schema type: :object, properties: { error: { type: :string }, parameter: { type: :string } }, required: %w[error]

        context 'post가 객체가 아님' do
          let(:payload) { { post: 'not-an-object' } }

          run_test! { |response| expect_api_snapshot(response, 'post_api_v1_posts_missing_parameter') }
        end
      end

      response '422', '검증 실패 또는 답글 대상 오류' do
        schema anyOf: [ { '$ref' => '#/components/schemas/validation_failed' }, { '$ref' => '#/components/schemas/error' } ]

        context '빈 본문' do
          let(:payload) { { post: { body: '', parent_id: root.id } } }

          run_test! do |response|
            body = JSON.parse(response.body)
            expect(body['error']).to eq('validation_failed')
            expect(body['messages']).not_to be_empty
          end
        end

        context '새 글 빈 본문' do
          let(:payload) { { post: { body: '' } } }

          run_test! do |response|
            body = JSON.parse(response.body)
            expect(body['error']).to eq('validation_failed')
            expect(body['messages']).not_to be_empty
            expect_api_snapshot(response, 'post_api_v1_posts_blank_body')
          end
        end

        context '보이는 내용이 없는 본문(<p><br></p>) 답글' do
          let(:payload) { { post: { body: '<p><br></p>', parent_id: root.id } } }

          run_test! do |response|
            body = JSON.parse(response.body)
            expect(body['error']).to eq('validation_failed')
            expect(body['messages']).not_to be_empty
          end
        end

        context '보이는 내용이 없는 본문(<p><br></p>) 새 글' do
          let(:payload) { { post: { body: '<p><br></p>' } } }

          run_test! do |response|
            body = JSON.parse(response.body)
            expect(body['error']).to eq('validation_failed')
            expect(body['messages']).not_to be_empty
          end
        end

        context 'parent_id가 빈 문자열' do
          let(:payload) { { post: { body: '<p>안녕</p>', parent_id: '' } } }

          run_test! do |response|
            expect(JSON.parse(response.body)).to eq('error' => 'invalid_parent')
          end
        end

        context 'parent_id가 null' do
          let(:payload) { { post: { body: '<p>안녕</p>', parent_id: nil } } }

          run_test! do |response|
            expect(JSON.parse(response.body)).to eq('error' => 'invalid_parent')
            expect_api_snapshot(response, 'post_api_v1_posts_invalid_parent')
          end
        end

        context '조상 중 초안' do
          let(:payload) do
            middle = Post.create!(body: '<p>중간 초안</p>', user: users(:jane), parent: root, status: :draft)
            { post: { body: '<p>답글</p>', parent_id: Post.create!(body: '<p>자식</p>', user: users(:jane), parent: middle).id } }
          end

          run_test! { |response| expect(JSON.parse(response.body)).to eq('error' => 'invalid_parent') }
        end

        context '기사 댓글 깊이 제한 초과' do
          let(:payload) do
            article_root = Post.create!(body: '<p>기사 댓글</p>', user: users(:jane), article: articles(:ruby_article))
            depth_one = Post.create!(body: '<p>깊이 1</p>', user: users(:jane), parent: article_root, article: articles(:ruby_article))
            { post: { body: '<p>답글</p>', parent_id: depth_one.id } }
          end

          run_test! { |response| expect(JSON.parse(response.body)).to eq('error' => 'invalid_parent') }
        end
      end

      response '404', '발행되지 않은 원글' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        before { load_api_state('post_api_v1_posts_parent_not_found') }
        let(:child) do
          post = Post.visible.find_by!(slug: 'thread-later')
          expect(post.root).to be_draft
          post
        end
        let(:payload) { { post: { body: '<p>답글</p>', parent_id: child.id } } }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('error' => 'not_found')
          expect_api_snapshot(response, 'post_api_v1_posts_parent_not_found')
        end
      end

      response '429', '요청 한도 초과 (기사 댓글 API·단문 작성과 합산 시간당 20건)' do
        schema '$ref' => '#/components/schemas/rate_limited'

        before do
          # 로그인(auth_token)도 다른 키로 increment를 부르므로 기본 동작을 먼저 연다.
          allow(Rails.cache).to receive(:increment).and_call_original
          allow(Rails.cache).to receive(:increment).with("rate-limit:posts:#{users(:john).id}", 1, anything).and_return(21)
        end

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'rate_limited', 'message' => I18n.t('posts.rate_limit_exceeded'))
        end
      end
    end
  end

  describe 'POST /api/v1/posts 한도와 CSRF' do
    include Devise::Test::IntegrationHelpers

    fixtures :articles, :sites

    let(:headers) { { 'Authorization' => auth_token(users(:john)) } }

    def reply_to(target)
      post '/api/v1/posts', params: { post: { body: '<p>답글</p>', parent_id: target.id } }, headers:, as: :json
    end

    it '기사 댓글 API와 합산해 21번째 요청은 429다' do
      store = ActiveSupport::Cache::MemoryStore.new
      allow(Rails.cache).to receive(:increment) { |key, *args, **opts| store.increment(key, *args, **opts) }
      article = articles(:ruby_article)
      19.times do
        post "/api/v1/articles/#{article.slug}/posts", params: { post: { body: '<p>댓글</p>' } }, headers:, as: :json
        expect(response).to have_http_status(:created)
      end

      reply_to(root)
      expect(response).to have_http_status(:created)

      expect { reply_to(root) }.not_to change(Post, :count)
      expect(response).to have_http_status(:too_many_requests)
      expect(response.parsed_body['error']).to eq('rate_limited')
    end

    it '새 글도 답글과 합산해 한도를 센다' do
      store = ActiveSupport::Cache::MemoryStore.new
      allow(Rails.cache).to receive(:increment) { |key, *args, **opts| store.increment(key, *args, **opts) }
      19.times do
        reply_to(root)
        expect(response).to have_http_status(:created)
      end

      post '/api/v1/posts', params: { post: { body: '<p>새 글</p>' } }, headers:, as: :json
      expect(response).to have_http_status(:created)

      expect do
        post '/api/v1/posts', params: { post: { body: '<p>새 글</p>' } }, headers:, as: :json
      end.not_to change(Post, :count)
      expect(response).to have_http_status(:too_many_requests)
      expect(response.parsed_body['error']).to eq('rate_limited')
    end

    # 한도는 IP가 아니라 회원 단위로 센다(#1059). Cloudflare 엣지 IP를 공유하는 다른 회원은 막히지 않는다.
    it '한도는 회원별로 센다' do
      allow(Rails.cache).to receive(:increment) { |key, *| key.end_with?(":#{users(:john).id}") ? 21 : 1 }

      expect { post '/api/v1/posts', params: { post: { body: '<p>내 한도 초과</p>' } }, headers:, as: :json }
        .not_to change(Post, :count)
      expect(response).to have_http_status(:too_many_requests)

      reset!
      jane_headers = { 'Authorization' => auth_token(users(:jane)) }
      expect { post '/api/v1/posts', params: { post: { body: '<p>다른 회원</p>' } }, headers: jane_headers, as: :json }
        .to change(Post, :count).by(1)
    end

    it '관리자는 한도 카운터를 올리지 않는다' do
      post api_v1_auth_login_path, params: { user: { email: users(:admin).email, password: 'admin_password' } }, as: :json
      admin_headers = { 'Authorization' => response.headers['Authorization'] }
      expect(Rails.cache).not_to receive(:increment)

      expect { post '/api/v1/posts', params: { post: { body: '<p>관리자 글</p>' } }, headers: admin_headers, as: :json }
        .to change(Post, :count).by(1)
    end

    context 'CSRF 보호가 켜져 있을 때' do
      around do |example|
        original = ActionController::Base.allow_forgery_protection
        ActionController::Base.allow_forgery_protection = true
        example.run
      ensure
        ActionController::Base.allow_forgery_protection = original
      end

      it '폼 인코딩 POST는 거부한다' do
        sign_in users(:john)
        parent_id = root.id

        expect do
          post '/api/v1/posts', params: { post: { body: '<p>답글</p>', parent_id: } },
                                headers: { 'Content-Type' => 'application/x-www-form-urlencoded', 'Accept' => 'application/json' }
        end.not_to change(Post, :count)
        expect(response).to have_http_status(:unprocessable_entity)
      end
    end

    it '세션 쿠키로 블로그를 삭제해도 서버 세션 flash notice를 남기지 않는다' do
      sign_in users(:john)
      blog = Post.create!(title: '긴 글', body: '<p>본문</p>', user: users(:john), post_type: :blog,
                          status: :published, published_at: Time.current, slug: 'api-delete-flash-blog')

      delete "/api/v1/posts/#{blog.id}", as: :json

      expect(response).to have_http_status(:ok)
      expect(flash[:notice]).to be_nil
    end
  end
end
