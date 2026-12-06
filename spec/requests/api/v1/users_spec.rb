# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../support/post_schema'
require_relative '../../../support/article_item_schema'

RSpec.describe 'Users', type: :request do
  fixtures :users, :articles, :sites, :fedipub_actors

  def auth_token(user)
    post api_v1_auth_login_path, params: { user: { email: user.email, password: 'password' } }, as: :json
    response.headers['Authorization']
  end

  # 픽스처 글이 없는 사용자라 목록 기대값이 이 spec에서 만든 글로만 정해진다.
  let(:owner) { users(:korean_user) }
  let(:site_host) { URI.parse(Fedipub.configuration.site_host).host }

  path '/api/v1/users/{username}' do
    get '프로필 카드 조회' do
      tags 'Users'
      description '회원 프로필 카드를 반환합니다. 인증이 필요 없고, own은 로그인한 본인일 때만 true입니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :username, in: :path, type: :string, required: true, description: '회원 username'

      response '200', '프로필 반환 성공' do
        schema type: :object,
               properties: {
                 user: {
                   type: :object,
                   properties: {
                     username: { type: :string },
                     name: { type: :string },
                     avatar_url: { type: :string, nullable: true },
                     followers_count: { type: :integer },
                     following_count: { type: :integer },
                     fediverse_handle: { type: :string, nullable: true, description: '@username@site_host. actor가 없으면 null' },
                     own: { type: :boolean, description: '로그인한 본인이면 true' }
                   },
                   required: %w[username name avatar_url followers_count following_count fediverse_handle own]
                 }
               },
               required: %w[user]

        let(:username) { owner.username }

        run_test! do |response|
          user = response.parsed_body['user']
          expect(user).to include('username' => owner.username, 'name' => owner.name, 'avatar_url' => nil,
                                  'fediverse_handle' => "@#{owner.username}@#{site_host}", 'own' => false)
        end
      end

      response '404', '없는 사용자' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:username) { 'no-such-user' }

        run_test!
      end
    end
  end

  path '/api/v1/users/{username}/{tab}' do
    get '프로필 공개 탭 목록' do
      tags 'Users'
      description <<~DESC
        프로필 공개 탭(글·댓글·블로그·부스트)의 한 페이지를 반환합니다. 네 탭 모두 같은 모양이고 글 탭 세 개는 kind가 post만 나옵니다.
        부스트 탭은 볼 수 없는 글과 폐기된 기사를 거르며, count·pages는 거르기 전 기준입니다.
        liked·boosted는 보는 사람 기준이고 비로그인은 모두 false입니다. 잘못된 page는 1페이지, 범위 밖 page는 빈 items입니다.
      DESC
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :username, in: :path, type: :string, required: true, description: '회원 username'
      parameter name: :tab, in: :path, schema: { type: :string, enum: %w[posts comments blog boosts] }, required: true, description: '탭'
      parameter name: :page, in: :query, schema: { type: :integer }, required: false, description: '페이지 번호(1부터, 없으면 1)'

      response '200', '탭 목록 반환 성공' do
        schema type: :object,
               properties: {
                 items: {
                   type: :array,
                   items: {
                     type: :object,
                     properties: {
                       kind: { type: :string, enum: %w[post article] },
                       post: PostSchema::ITEM,
                       article: ArticleItemSchema::ITEM
                     },
                     required: %w[kind]
                   }
                 },
                 page: { type: :integer },
                 pages: { type: :integer },
                 count: { type: :integer, description: '전체 항목 수(부스트 탭은 거르기 전 기준)' }
               },
               required: %w[items page pages count]

        let(:username) { owner.username }
        let(:tab) { 'boosts' }
        let(:page) { 1 }

        before do
          Boost.create!(actor: owner.fedipub_actor, boostable: articles(:ruby_article))
          Boost.create!(actor: owner.fedipub_actor, boostable: Post.create!(body: '<p>부스트한 글</p>', user: users(:jane)))
        end

        run_test! do |response|
          body = response.parsed_body
          expect(body['items'].map { |item| item['kind'] }).to eq(%w[post article])
          expect(body).to include('page' => 1, 'pages' => 1, 'count' => 2)
        end
      end

      response '404', '없는 사용자' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:username) { 'no-such-user' }
        let(:tab) { 'posts' }

        run_test!
      end
    end
  end

  describe '프로필 카드' do
    it '본인 로그인일 때만 own이 true다' do
      get "/api/v1/users/#{owner.username}", headers: { 'Authorization' => auth_token(users(:jane)) }
      expect(response.parsed_body.dig('user', 'own')).to be(false)

      reset! # 로그인 응답이 남긴 세션 쿠키를 지운다.
      get "/api/v1/users/#{owner.username}", headers: { 'Authorization' => auth_token(owner) }
      expect(response.parsed_body.dig('user', 'own')).to be(true)
    end

    it '팔로워·팔로잉 수를 actor 기준으로 센다' do
      Fedipub::Following.create!(actor: users(:jane).fedipub_actor, target_actor: owner.fedipub_actor, status: 'accepted')

      get "/api/v1/users/#{owner.username}"

      expect(response.parsed_body['user']).to include('followers_count' => 1, 'following_count' => 0)
    end

    it 'actor가 없는 사용자는 handle이 null이고 카운트가 0이다' do
      owner.fedipub_actor.destroy!

      get "/api/v1/users/#{owner.username}"

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['user']).to include('fediverse_handle' => nil, 'followers_count' => 0, 'following_count' => 0)
    end
  end

  describe '공개 탭' do
    let(:article) { articles(:ruby_article) }

    it '네 탭이 모두 200이고 글 탭은 kind가 post다' do
      Post.create!(body: '<p>글</p>', user: owner)
      Post.create!(body: '<p>댓글</p>', user: owner, article:, post_type: :comment)
      Post.create!(title: '블로그', body: '<p>본문</p>', user: owner, post_type: :blog, status: :published,
                   published_at: Time.current, slug: 'users-spec-blog')
      Boost.create!(actor: owner.fedipub_actor, boostable: article)

      # 글 탭은 지금 ProfilesController처럼 발행된 블로그도 포함한다(standalone.visible).
      { 'posts' => %w[post post], 'comments' => %w[post], 'blog' => %w[post], 'boosts' => %w[article] }.each do |tab, kinds|
        get "/api/v1/users/#{owner.username}/#{tab}"
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['items'].map { |item| item['kind'] }).to eq(kinds), tab
      end
    end

    it 'page 쿼리를 정규화하고 범위 밖은 빈 items다' do
      17.times { |i| Post.create!(body: "<p>글 #{i}</p>", user: owner) }

      get "/api/v1/users/#{owner.username}/posts?page=2"
      expect(response.parsed_body).to include('page' => 2, 'pages' => 2, 'count' => 17)
      expect(response.parsed_body['items'].size).to eq(2)

      %w[abc 0 -1].each do |raw|
        get "/api/v1/users/#{owner.username}/posts?page=#{raw}"
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to include('page' => 1), raw
        expect(response.parsed_body['items'].size).to eq(15)
      end

      get "/api/v1/users/#{owner.username}/posts?page=99999"
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['items']).to eq([])
    end

    it '허용되지 않은 탭은 라우팅 404다' do
      get "/api/v1/users/#{owner.username}/likes"

      expect(response).to have_http_status(:not_found)
    end

    it 'liked·boosted는 보는 사람 기준이다' do
      boosted_post = Post.create!(body: '<p>부스트한 글</p>', user: users(:jane))
      other_post = Post.create!(body: '<p>다른 글</p>', user: users(:jane))
      Boost.create!(actor: owner.fedipub_actor, boostable: boosted_post)
      Boost.create!(actor: owner.fedipub_actor, boostable: other_post)
      Boost.create!(actor: owner.fedipub_actor, boostable: article)
      users(:jane).boost!(boosted_post)

      get "/api/v1/users/#{owner.username}/boosts"
      flags = response.parsed_body['items'].map { |item| (item['post'] || item['article']).values_at('liked', 'boosted') }
      expect(flags).to all(eq([ false, false ]))

      get "/api/v1/users/#{owner.username}/boosts", headers: { 'Authorization' => auth_token(users(:jane)) }
      boosted = response.parsed_body['items'].to_h { |item| [ item['post']&.dig('id') || item['kind'], (item['post'] || item['article'])['boosted'] ] }
      expect(boosted).to eq(boosted_post.id => true, other_post.id => false, 'article' => false)
    end
  end
end
