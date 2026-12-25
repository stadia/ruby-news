# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../support/api_snapshots'

RSpec.describe 'BlogPosts', type: :request do
  include ApiSnapshots
  include ActiveSupport::Testing::TimeHelpers

  around(:each, :api_snapshot_time) do |example|
    travel_to(Time.zone.parse('2026-11-29 12:00:00')) { example.run }
  end

  fixtures :users, :fedipub_actors

  def create_blog(user:, slug:, title: '긴 글', status: :draft, **attrs)
    published_at = Time.current if status == :published
    Post.create!(title:, body: '<p>본문</p>', user:, post_type: :blog, status:, published_at:, slug:, **attrs)
  end

  # HTTP 비교와 같은 상태를 넣고 그 안의 글을 돌려준다. 바깥 let!이 먼저 부르므로 상태도 여기서 넣는다.
  def snapshot_blog(name, slug)
    load_api_state(name)
    Post.find_by!(slug:)
  end

  let(:john) { users(:john) }
  let(:jane) { users(:jane) }
  let(:Authorization) { auth_token(john) }

  item_schema = {
    type: :object,
    properties: {
      id: { type: :string, description: 'slug' },
      title: { type: :string, description: '초안은 빈 문자열일 수 있음' },
      status: { type: :string, enum: %w[draft published] },
      published_at: { type: :string, format: 'date-time', nullable: true },
      updated_at: { type: :string, format: 'date-time' },
      permalink: { type: :string, nullable: true, description: '발행되고 삭제되지 않은 글의 공개 주소' }
    },
    required: %w[id title status published_at updated_at permalink]
  }
  id_schema = { type: :object, properties: { id: { type: :string } }, required: %w[id] }
  error_schema = { type: :object, properties: { error: { type: :string } }, required: %w[error] }

  path '/api/v1/blog_posts' do
    get '내 블로그 글 관리 목록' do
      tags 'BlogPosts'
      description <<~DESC
        내 블로그 글을 초안(수정 최신순)·발행(발행 최신순)·휴지통(수정 최신순)으로 나눠 돌려줍니다.
        휴지통에는 삭제한 초안과 발행 글이 모두 들어갑니다.
      DESC
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]

      response '200', '목록 반환 성공' do
        schema type: :object,
               properties: {
                 drafts: { type: :array, items: item_schema },
                 published: { type: :array, items: item_schema },
                 trash: { type: :array, items: item_schema }
               },
               required: %w[drafts published trash]

        before { load_api_state('get_api_v1_blog_posts_list') }

        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['drafts'].pluck('id')).to eq(%w[bp-new-draft bp-old-draft])
          expect(body['published'].pluck('id')).to eq(%w[bp-new-pub bp-old-pub])
          expect(body['trash'].pluck('id')).to eq(%w[bp-trashed-draft bp-trashed])
          expect(body['drafts'].first).to include('title' => '', 'status' => 'draft', 'published_at' => nil, 'permalink' => nil)
          expect(body['published'].first).to include('status' => 'published', 'permalink' => '/@john/blog/bp-new-pub')
          expect(body['published'].first['published_at']).to be_present
          expect(body['trash'].pluck('permalink')).to all(be_nil)
          expect_api_snapshot(response, 'get_api_v1_blog_posts_list')
        end
      end

      response '401', '인증 실패' do
        schema error_schema
        let(:Authorization) { nil }

        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_blog_posts_unauthorized') }
      end
    end
  end

  editor_schema = {
    type: :object,
    properties: {
      id: { type: :string, description: 'slug' },
      title: { type: :string, description: '저장값 그대로(없으면 빈 문자열)' },
      body: { type: :string, description: '편집기에 넣을 HTML(이미지 figure는 lexxy 첨부로 바뀐다)' },
      tag_list: { type: :array, items: { type: :string } },
      status: { type: :string, enum: %w[draft published] },
      permalink: { type: :string, description: '초안도 /@username/blog/slug' }
    },
    required: %w[id title body tag_list status permalink]
  }
  validation_failed_schema = { '$ref' => '#/components/schemas/validation_failed' }
  parameter_missing_schema = {
    type: :object,
    properties: { error: { type: :string, enum: %w[parameter_missing] }, parameter: { type: :string } },
    required: %w[error parameter]
  }
  post_payload_schema = {
    type: :object,
    properties: {
      post: { type: :object, properties: { title: { type: :string }, body: { type: :string } } }
    }
  }
  create_post_payload_schema = post_payload_schema.merge(required: %w[post])

  path '/api/v1/blog_posts' do
    post '블로그 초안 생성' do
      tags 'BlogPosts'
      description <<~DESC
        편집기에서 처음 저장할 때 초안(blog 타입)을 만듭니다. 제목이 비면 "제목 없는 초안" 문구가 들어갑니다.
        허용 파라미터는 `title`, `body`입니다. `post`가 `title`·`body` 중 하나 이상을 담은 객체가 아니면 400입니다.
      DESC
      consumes 'application/json'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :payload, in: :body, required: true, schema: create_post_payload_schema

      let(:payload) { { post: { title: '', body: '<p>새 본문</p>' } } }

      response '201', '생성 성공' do
        schema type: :object,
               properties: { id: { type: :string }, saved_at: { type: :string } },
               required: %w[id saved_at]

        run_test!(api_snapshot_time: true) do |response|
          json = JSON.parse(response.body)
          created = Post.blog.find_by!(slug: json['id'])
          expect(created).to have_attributes(user_id: john.id, status: 'draft', title: I18n.t('posts.blog.untitled_draft'))
          expect(json['saved_at']).to be_a(String)
          expect_api_snapshot(response, 'post_api_v1_blog_posts_created', redact: [ %w[id] ])
        end
      end

      # 제목을 채워 넣어 지금 검증으로는 닿지 않는다. 저장이 실패하면 오류 목록을 422로 준다.
      response '422', '검증 실패' do
        schema validation_failed_schema
        before do
          allow_any_instance_of(Post).to receive(:save) do |post|
            post.errors.add(:base, '저장 실패')
            false
          end
        end

        run_test! { |response| expect(response.parsed_body).to include('error' => 'validation_failed', 'messages' => [ '저장 실패' ]) }
      end

      response '400', 'post 파라미터 없음' do
        schema parameter_missing_schema
        let(:payload) { {} }

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'parameter_missing', 'parameter' => 'post')
          expect_api_snapshot(response, 'post_api_v1_blog_posts_missing_parameter')
        end
      end

      response '401', '인증 실패' do
        let(:Authorization) { nil }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_blog_posts_unauthorized') }
      end
    end
  end

  path '/api/v1/blog_posts/{slug}' do
    get '블로그 편집기용 글 조회' do
      tags 'BlogPosts'
      description '내 블로그 글(초안·발행, 휴지통 제외)을 편집기에 넣을 값으로 돌려줍니다. 남의 글은 403, 휴지통·없는 글은 404입니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '글 slug'

      let!(:blog) do
        create_blog(user: john, slug: 'bp-edit', title: '편집 글')
          .tap { |p| p.update_columns(body: '<figure><img src="/a.png" alt="설명"><figcaption>설명</figcaption></figure>') }
      end
      let(:slug) { blog.slug }

      response '200', '조회 성공' do
        schema editor_schema
        let(:blog) { snapshot_blog('get_api_v1_blog_posts_slug_editor', 'bp-edit') }

        run_test! do |response|
          json = JSON.parse(response.body)
          expect(json).to include('id' => 'bp-edit', 'title' => '편집 글', 'tag_list' => [], 'status' => 'draft',
                                  'permalink' => '/@john/blog/bp-edit')
          expect(json['body']).to eq(BlogBody.editor_value(blog.body))
          expect(json['body']).to include('<action-text-attachment')
          expect_api_snapshot(response, 'get_api_v1_blog_posts_slug_editor')
        end

        context '태그가 있는 발행 글' do
          let!(:blog) { create_blog(user: john, slug: 'bp-edit-pub', status: :published, tag_list: %w[ruby rails]) }

          run_test! do |response|
            json = JSON.parse(response.body)
            expect(json['status']).to eq('published')
            expect(json['tag_list']).to contain_exactly('ruby', 'rails')
          end
        end
      end

      response '403', '남의 글' do
        schema error_schema
        let(:blog) { snapshot_blog('get_api_v1_blog_posts_slug_forbidden', 'bp-jane') }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('error' => 'forbidden')
          expect_api_snapshot(response, 'get_api_v1_blog_posts_slug_forbidden')
        end
      end

      response '404', '휴지통 글 또는 없는 글' do
        schema error_schema
        let(:blog) { snapshot_blog('get_api_v1_blog_posts_slug_not_found', 'bp-undel') }

        run_test! do |response|
          expect_api_snapshot(response, 'get_api_v1_blog_posts_slug_not_found')
        end
      end

      response '401', '인증 실패' do
        let(:Authorization) { nil }
        let(:blog) { snapshot_blog('get_api_v1_blog_posts_slug_unauthorized', 'bp-edit') }

        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_blog_posts_slug_unauthorized') }
      end
    end

    patch '블로그 글 저장(자동저장)' do
      tags 'BlogPosts'
      description '제목·본문을 저장합니다(발행 여부는 바꾸지 않음). 검증 실패는 422, `post`가 `title`·`body` 중 하나 이상을 담은 객체가 아니면 400, 남의 글은 403, 휴지통 글은 404입니다.'
      consumes 'application/json'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '글 slug'
      parameter name: :payload, in: :body, required: true, schema: create_post_payload_schema

      let!(:blog) { create_blog(user: john, slug: 'bp-upd', title: '이전 제목') }
      let(:slug) { blog.slug }
      let(:payload) { { post: { title: '새 제목', body: '<p>새 본문</p>' } } }

      response '200', '저장 성공' do
        schema type: :object,
               properties: { id: { type: :string }, saved_at: { type: :string }, permalink: { type: :string } },
               required: %w[id saved_at permalink]
        let(:blog) { snapshot_blog('patch_api_v1_blog_posts_slug_updated', 'bp-upd') }

        run_test!(api_snapshot_time: true) do |response|
          json = JSON.parse(response.body)
          expect(json).to include('id' => 'bp-upd', 'permalink' => '/@john/blog/bp-upd')
          expect(json['saved_at']).to be_a(String)
          expect(blog.reload).to have_attributes(title: '새 제목', body: '<p>새 본문</p>')
          expect_api_snapshot(response, 'patch_api_v1_blog_posts_slug_updated')
        end
      end

      response '422', '검증 실패(제목·본문이 모두 빈 초안)' do
        schema validation_failed_schema
        let(:payload) { { post: { title: '', body: '' } } }
        let(:blog) { snapshot_blog('patch_api_v1_blog_posts_slug_blank_draft', 'bp-upd') }

        run_test! do |response|
          expect(response.parsed_body['messages']).to eq([ I18n.t('posts.blog.errors.blank_draft') ])
          expect(blog.reload.title).to eq('이전 제목')
          expect_api_snapshot(response, 'patch_api_v1_blog_posts_slug_blank_draft')
        end
      end

      response '403', '남의 글' do
        schema error_schema
        let(:blog) { snapshot_blog('patch_api_v1_blog_posts_slug_forbidden', 'bp-jane') }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('error' => 'forbidden')
          expect(blog.reload.title).to eq('이전 제목')
          expect_api_snapshot(response, 'patch_api_v1_blog_posts_slug_forbidden')
        end
      end

      response '404', '휴지통 글' do
        schema error_schema
        let(:blog) { snapshot_blog('patch_api_v1_blog_posts_slug_not_found', 'bp-undel') }

        run_test! do |response|
          expect(blog.reload.title).to eq('이전 제목')
          expect_api_snapshot(response, 'patch_api_v1_blog_posts_slug_not_found')
        end
      end

      response '400', 'post 파라미터 없음' do
        schema parameter_missing_schema
        let(:payload) { {} }
        let(:blog) { snapshot_blog('patch_api_v1_blog_posts_slug_missing_parameter', 'bp-upd') }

        run_test! do |response|
          expect(blog.reload.title).to eq('이전 제목')
          expect_api_snapshot(response, 'patch_api_v1_blog_posts_slug_missing_parameter')
        end
      end
    end
  end

  path '/api/v1/blog_posts/{slug}/publish' do
    patch '블로그 글 발행' do
      tags 'BlogPosts'
      description <<~DESC
        초안을 발행합니다. `post`가 없거나 빈 값(`""`·`null`·`[]`·`{}`)이면 저장값으로 발행하고, 그 밖에는 `title`·`body` 중 하나 이상을 담은 객체여야 하며(아니면 400) 그 값을 먼저 반영합니다.
        slug는 첫 발행에서 바뀔 수 있어 `permalink`는 발행 뒤 기준입니다. 제목이나 본문이 비면 422, 남의 글은 403, 휴지통 글은 404입니다.
      DESC
      consumes 'application/json'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '글 slug'
      parameter name: :payload, in: :body, required: false, schema: post_payload_schema

      let!(:blog) { create_blog(user: john, slug: 'bp-pub', title: '이전 제목') }
      let(:slug) { blog.slug }
      let(:payload) { { post: { title: '발행할 제목', body: '<p>발행 본문</p>' } } }

      response '200', '발행 성공' do
        schema type: :object,
               properties: { id: { type: :string }, permalink: { type: :string } },
               required: %w[id permalink]
        let(:blog) { snapshot_blog('patch_api_v1_blog_posts_slug_publish_published', 'bp-pub') }

        run_test!(api_snapshot_time: true) do |response|
          json = JSON.parse(response.body)
          blog.reload
          expect(blog).to be_published
          expect(blog.title).to eq('발행할 제목')
          expect(json['permalink']).to eq("/@john/blog/#{ERB::Util.url_encode(blog.to_param)}")
          expect(json['id']).to eq(blog.to_param)
          expect_api_snapshot(response, 'patch_api_v1_blog_posts_slug_publish_published')
        end
      end

      response '422', '검증 실패(빈 제목)' do
        schema validation_failed_schema
        let(:payload) { { post: { title: '', body: '<p>본문</p>' } } }
        let(:blog) { snapshot_blog('patch_api_v1_blog_posts_slug_publish_blank_title', 'bp-pub') }

        run_test! do |response|
          expect(response.parsed_body['messages']).to be_present
          expect(blog.reload).to be_draft
          expect_api_snapshot(response, 'patch_api_v1_blog_posts_slug_publish_blank_title')
        end
      end

      response '403', '남의 글' do
        schema error_schema
        let(:blog) { snapshot_blog('patch_api_v1_blog_posts_slug_publish_forbidden', 'bp-jane') }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('error' => 'forbidden')
          expect(blog.reload).to be_draft
          expect_api_snapshot(response, 'patch_api_v1_blog_posts_slug_publish_forbidden')
        end
      end

      response '404', '휴지통 글' do
        schema error_schema
        let(:blog) { snapshot_blog('patch_api_v1_blog_posts_slug_publish_not_found', 'bp-undel') }

        run_test! do |response|
          expect_api_snapshot(response, 'patch_api_v1_blog_posts_slug_publish_not_found')
        end
      end

      response '400', 'post가 title·body를 담은 객체가 아님' do
        schema parameter_missing_schema
        let(:payload) { { post: '발행' } }
        let(:blog) { snapshot_blog('patch_api_v1_blog_posts_slug_publish_missing_parameter', 'bp-pub') }

        run_test! do |response|
          expect(blog.reload).to be_draft
          expect_api_snapshot(response, 'patch_api_v1_blog_posts_slug_publish_missing_parameter')
        end
      end
    end
  end

  path '/api/v1/blog_posts/{slug}' do
    delete '블로그 글 삭제(휴지통으로)' do
      tags 'BlogPosts'
      description '내 블로그 글을 휴지통으로 보냅니다(soft delete). 이미 휴지통에 있거나 없는 글은 404, 남의 글은 403입니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '글 slug'

      let!(:blog) { create_blog(user: john, slug: 'bp-del') }
      let(:slug) { blog.slug }

      response '200', '삭제 성공' do
        schema id_schema
        let(:blog) { snapshot_blog('delete_api_v1_blog_posts_slug_success', 'bp-del') }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('id' => 'bp-del')
          expect(blog.reload).to be_discarded
          expect_api_snapshot(response, 'delete_api_v1_blog_posts_slug_success')
        end
      end

      response '403', '남의 글' do
        schema error_schema
        let(:blog) { snapshot_blog('delete_api_v1_blog_posts_slug_forbidden', 'bp-jane') }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('error' => 'forbidden')
          expect(blog.reload).not_to be_discarded
          expect_api_snapshot(response, 'delete_api_v1_blog_posts_slug_forbidden')
        end
      end

      response '404', '없는 글 또는 이미 휴지통에 있는 글' do
        schema error_schema

        context '이미 휴지통' do
          let(:blog) { snapshot_blog('delete_api_v1_blog_posts_slug_not_found', 'bp-undel') }

          run_test! do |response|
            expect(JSON.parse(response.body)).to eq('error' => 'not_found')
            expect_api_snapshot(response, 'delete_api_v1_blog_posts_slug_not_found')
          end
        end

        context '없는 slug' do
          let(:slug) { 'bp-missing' }

          run_test!
        end
      end

      response '401', '인증 실패' do
        let(:Authorization) { nil }

        run_test!
      end
    end
  end

  path '/api/v1/blog_posts/{slug}/undiscard' do
    patch '휴지통 글 복원' do
      tags 'BlogPosts'
      description '휴지통의 내 블로그 글을 되살립니다. 휴지통에 없는 글은 404, 남의 글은 403입니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '글 slug'

      let!(:blog) { create_blog(user: john, slug: 'bp-undel').tap(&:discard!) }
      let(:slug) { blog.slug }

      response '200', '복원 성공' do
        schema id_schema
        let(:blog) { snapshot_blog('patch_api_v1_blog_posts_slug_undiscard_success', 'bp-undel') }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('id' => 'bp-undel')
          expect(blog.reload).to be_kept
          expect_api_snapshot(response, 'patch_api_v1_blog_posts_slug_undiscard_success')
        end
      end

      response '403', '남의 글' do
        schema error_schema
        let(:blog) { snapshot_blog('patch_api_v1_blog_posts_slug_undiscard_forbidden', 'bp-jane-trashed') }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('error' => 'forbidden')
          expect(blog.reload).to be_discarded
          expect_api_snapshot(response, 'patch_api_v1_blog_posts_slug_undiscard_forbidden')
        end
      end

      response '404', '휴지통에 없는 글' do
        schema error_schema
        let(:blog) { snapshot_blog('patch_api_v1_blog_posts_slug_undiscard_not_found', 'bp-edit') }

        run_test! do |response|
          expect_api_snapshot(response, 'patch_api_v1_blog_posts_slug_undiscard_not_found')
        end
      end
    end
  end

  path '/api/v1/blog_posts/{slug}/permanent' do
    delete '휴지통 글 영구 삭제' do
      tags 'BlogPosts'
      description '휴지통의 내 블로그 글을 완전히 지웁니다. 휴지통에 없는 글은 404(글은 그대로), 남의 글은 403입니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :slug, in: :path, type: :string, required: true, description: '글 slug'

      let!(:blog) { create_blog(user: john, slug: 'bp-perm').tap(&:discard!) }
      let(:slug) { blog.slug }

      response '200', '영구 삭제 성공' do
        schema id_schema
        let(:blog) { snapshot_blog('delete_api_v1_blog_posts_slug_permanent_success', 'bp-perm') }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('id' => 'bp-perm')
          expect(Post.exists?(blog.id)).to be(false)
          expect_api_snapshot(response, 'delete_api_v1_blog_posts_slug_permanent_success')
        end
      end

      response '403', '남의 글' do
        schema error_schema
        let(:blog) { snapshot_blog('delete_api_v1_blog_posts_slug_permanent_forbidden', 'bp-jane-trashed') }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('error' => 'forbidden')
          expect(Post.exists?(blog.id)).to be(true)
          expect_api_snapshot(response, 'delete_api_v1_blog_posts_slug_permanent_forbidden')
        end
      end

      response '404', '휴지통에 없는 글' do
        schema error_schema
        let(:blog) { snapshot_blog('delete_api_v1_blog_posts_slug_permanent_not_found', 'bp-edit') }

        run_test! do |response|
          expect(Post.exists?(blog.id)).to be(true)
          expect_api_snapshot(response, 'delete_api_v1_blog_posts_slug_permanent_not_found')
        end
      end
    end
  end

  describe '편집기 API 변형 경로' do
    let(:headers) { { 'Authorization' => auth_token(john) } }

    it '제목·본문이 모두 비어도 제목 없는 초안으로 생성한다' do
      post '/api/v1/blog_posts', params: { post: { title: '', body: '' } }, headers:, as: :json

      expect(response).to have_http_status(:created)
      expect(Post.blog.find_by!(slug: response.parsed_body['id']).title).to eq(I18n.t('posts.blog.untitled_draft'))
    end

    it 'tag_list는 받지 않는다' do
      post '/api/v1/blog_posts', params: { post: { title: '제목', body: '<p>b</p>', tag_list: 'ruby' } }, headers:, as: :json

      expect(Post.blog.find_by!(slug: response.parsed_body['id']).tag_list).to be_empty
    end

    it 'post 없이 발행하면 저장값으로 발행한다' do
      draft = create_blog(user: john, slug: 'bp-pub-bare', title: '저장된 제목')

      patch "/api/v1/blog_posts/#{draft.slug}/publish", headers:, as: :json

      expect(response).to have_http_status(:ok)
      expect(draft.reload).to be_published
    end

    it '검증 문장은 요청 로케일로 준다' do
      draft = create_blog(user: john, slug: 'bp-ja')

      patch "/api/v1/blog_posts/#{draft.slug}", params: { post: { title: '', body: '' } },
                                                headers: headers.merge('Accept-Language' => 'ja'), as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body['messages']).to eq([ I18n.t('posts.blog.errors.blank_draft', locale: :ja) ])
    end

    it 'post가 빈 객체면 저장값으로 발행한다' do
      draft = create_blog(user: john, slug: 'bp-pub-empty', title: '저장된 제목')

      patch "/api/v1/blog_posts/#{draft.slug}/publish", params: { post: {} }, headers:, as: :json

      expect(response).to have_http_status(:ok)
      expect(draft.reload).to have_attributes(status: 'published', title: '저장된 제목')
    end

    it 'post가 title·body 없는 객체면 발행하지 않고 400을 준다' do
      draft = create_blog(user: john, slug: 'bp-pub-foreign', title: '저장된 제목')

      patch "/api/v1/blog_posts/#{draft.slug}/publish", params: { post: { tag_list: [ 'ruby' ] } }, headers:, as: :json

      expect(response).to have_http_status(:bad_request)
      expect(draft.reload).to be_draft
    end

    it '본문이 빈 글은 발행하지 않고 422를 준다' do
      draft = create_blog(user: john, slug: 'bp-pub-blank-body', title: '제목')

      patch "/api/v1/blog_posts/#{draft.slug}/publish", params: { post: { title: '제목', body: '' } }, headers:, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(draft.reload).to be_draft
    end
  end

  describe '연합 활동 및 비ASCII slug 처리' do
    let(:headers) { { 'Authorization' => auth_token(john) } }

    it '초안 삭제는 Fedipub Delete 활동을 생성하지 않는다' do
      draft = create_blog(user: john, slug: 'bp-draft-no-fed')

      expect {
        delete "/api/v1/blog_posts/#{draft.slug}", headers: headers
      }.not_to change { Fedipub::Activity.where(action: 'Delete').count }

      expect(response).to have_http_status(:ok)
      expect(draft.reload).to be_discarded
    end

    it '발행 글 영구 삭제는 Fedipub Delete 활동을 생성한다' do
      published = create_blog(user: john, slug: 'bp-pub-perm-fed', status: :published).tap(&:discard!)

      expect {
        delete "/api/v1/blog_posts/#{published.slug}/permanent", headers: headers
      }.to change { Fedipub::Activity.where(action: 'Delete').count }.by(1)

      expect(response).to have_http_status(:ok)
      expect(Post.exists?(published.id)).to be(false)
    end

    it '한글 slug의 퍼센트 인코딩 경로로 삭제·복구·영구 삭제가 동작한다' do
      blog = create_blog(user: john, slug: '한글-관리', status: :published)
      encoded = CGI.escape(blog.slug)

      delete "/api/v1/blog_posts/#{encoded}", headers: headers
      expect(response).to have_http_status(:ok)
      expect(blog.reload).to be_discarded

      patch "/api/v1/blog_posts/#{encoded}/undiscard", headers: headers
      expect(response).to have_http_status(:ok)
      expect(blog.reload).to be_kept

      delete "/api/v1/blog_posts/#{encoded}", headers: headers
      expect(response).to have_http_status(:ok)

      delete "/api/v1/blog_posts/#{encoded}/permanent", headers: headers
      expect(response).to have_http_status(:ok)
      expect(Post.exists?(blog.id)).to be(false)
    end
  end

  # 응답은 초안과 같지만 발행한 글은 변경할 때마다 연합 활동을 남긴다. 활동은 api_effects 기준 파일이 비교한다.
  {
    'patch_api_v1_blog_posts_slug_updated_published' => [ 'bp-upd', [ 'Update' ] ],
    'delete_api_v1_blog_posts_slug_published' => [ 'bp-del', [ 'Delete' ] ],
    'patch_api_v1_blog_posts_slug_undiscard_published' => [ 'bp-undel', %w[Undo Update] ],
    'delete_api_v1_blog_posts_slug_permanent_published' => [ 'bp-perm', [ 'Delete' ] ]
  }.each do |name, (slug, actions)|
    it "발행한 글(#{slug})을 바꾸면 응답은 같고 연합 활동 #{actions.join('·')}만 남긴다", :api_snapshot_time do
      blog = snapshot_blog(name, slug)
      request = ApiSnapshots.read_request!(name)
      existing = Fedipub::Activity.where(entity_type: 'Post', entity_id: blog.id).order(:id).pluck(:id, :action)

      process(request['method'].downcase.to_sym, request['path'], params: request['body'], headers: request['headers'].merge('Authorization' => auth_token(john)))

      expect_api_snapshot(response, name)
      after = Fedipub::Activity.where(entity_type: 'Post', entity_id: blog.id).order(:id).pluck(:id, :action)
      expect(after.select { |id, _| existing.map(&:first).include?(id) }).to eq(existing)
      expect(after.reject { |id, _| existing.map(&:first).include?(id) }.map(&:last)).to contain_exactly(*actions)
    end
  end
end
