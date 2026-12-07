# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'BlogPosts', type: :request do
  fixtures :users, :fedipub_actors

  def auth_token(user)
    post api_v1_auth_login_path, params: { user: { email: user.email, password: 'password' } }, as: :json
    response.headers['Authorization']
  end

  def create_blog(user:, slug:, title: '긴 글', status: :draft, **attrs)
    published_at = Time.current if status == :published
    Post.create!(title:, body: '<p>본문</p>', user:, post_type: :blog, status:, published_at:, slug:, **attrs)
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

        let!(:old_draft) { create_blog(user: john, slug: 'bp-old-draft', title: '오래된 초안', updated_at: 3.days.ago) }
        let!(:new_draft) { create_blog(user: john, slug: 'bp-new-draft', title: '   ', updated_at: 1.day.ago) }
        let!(:old_pub) { create_blog(user: john, slug: 'bp-old-pub', status: :published).tap { |p| p.update_columns(published_at: 5.days.ago) } }
        let!(:new_pub) { create_blog(user: john, slug: 'bp-new-pub', status: :published).tap { |p| p.update_columns(published_at: 1.day.ago) } }
        let!(:trashed) { create_blog(user: john, slug: 'bp-trashed', status: :published).tap(&:discard!) }
        let!(:trashed_draft) { create_blog(user: john, slug: 'bp-trashed-draft').tap(&:discard!) }
        let!(:others) { create_blog(user: jane, slug: 'bp-others') }

        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['drafts'].pluck('id')).to eq(%w[bp-new-draft bp-old-draft])
          expect(body['published'].pluck('id')).to eq(%w[bp-new-pub bp-old-pub])
          expect(body['trash'].pluck('id')).to contain_exactly('bp-trashed', 'bp-trashed-draft')
          expect(body['drafts'].first).to include('title' => '', 'status' => 'draft', 'published_at' => nil, 'permalink' => nil)
          expect(body['published'].first).to include('status' => 'published', 'permalink' => '/@john/blog/bp-new-pub')
          expect(body['published'].first['published_at']).to be_present
          expect(body['trash'].pluck('permalink')).to all(be_nil)
        end
      end

      response '401', '인증 실패' do
        schema error_schema
        let(:Authorization) { nil }

        run_test!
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

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('id' => 'bp-del')
          expect(blog.reload).to be_discarded
        end
      end

      response '403', '남의 글' do
        schema error_schema
        let(:Authorization) { auth_token(jane) }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('error' => 'forbidden')
          expect(blog.reload).not_to be_discarded
        end
      end

      response '404', '없는 글 또는 이미 휴지통에 있는 글' do
        schema error_schema

        context '이미 휴지통' do
          before { blog.discard! }

          run_test! { |response| expect(JSON.parse(response.body)).to eq('error' => 'not_found') }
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

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('id' => 'bp-undel')
          expect(blog.reload).to be_kept
        end
      end

      response '403', '남의 글' do
        schema error_schema
        let(:Authorization) { auth_token(jane) }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('error' => 'forbidden')
          expect(blog.reload).to be_discarded
        end
      end

      response '404', '휴지통에 없는 글' do
        schema error_schema
        before { blog.undiscard! }

        run_test!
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

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('id' => 'bp-perm')
          expect(Post.exists?(blog.id)).to be(false)
        end
      end

      response '403', '남의 글' do
        schema error_schema
        let(:Authorization) { auth_token(jane) }

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('error' => 'forbidden')
          expect(Post.exists?(blog.id)).to be(true)
        end
      end

      response '404', '휴지통에 없는 글' do
        schema error_schema
        before { blog.undiscard! }

        run_test! do
          expect(Post.exists?(blog.id)).to be(true)
        end
      end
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
end
