# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../support/api_snapshots'
require_relative '../../../support/post_schema'
require_relative '../../../support/article_item_schema'

RSpec.describe 'Users', type: :request do
  include ApiSnapshots

  fixtures :users, :articles, :sites, :fedipub_actors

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
        before { load_api_state('get_api_v1_users_username_profile') }

        run_test! do |response|
          user = response.parsed_body['user']
          expect(user).to include('username' => owner.username, 'name' => owner.name, 'avatar_url' => nil,
                                  'fediverse_handle' => "@#{owner.username}@#{site_host}", 'own' => false)
          expect_api_snapshot(response, 'get_api_v1_users_username_profile')
        end
      end

      response '404', '없는 사용자' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:username) { 'no-such-user' }

        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_users_username_not_found') }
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

        before { load_api_state('get_api_v1_users_username_tab_boosts') }

        run_test! do |response|
          body = response.parsed_body
          expect(body['items'].map { |item| item['kind'] }).to eq(%w[post article])
          expect(body).to include('page' => 1, 'pages' => 1, 'count' => 2)
          expect_api_snapshot(response, 'get_api_v1_users_username_tab_boosts')
        end
      end

      response '404', '없는 사용자' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:username) { 'no-such-user' }
        let(:tab) { 'posts' }

        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_users_username_tab_not_found') }
      end
    end
  end

  path '/api/v1/users/{username}/likes' do
    get '프로필 좋아요 탭 목록(본인 전용)' do
      tags 'Users'
      description <<~DESC
        본인의 좋아요 목록 한 페이지를 반환합니다. 모양은 공개 탭과 같고 kind는 post 또는 article입니다.
        볼 수 없는 글과 폐기된 기사는 거르며 count·pages는 거르기 전 기준입니다. 본인만 볼 수 있습니다(비로그인 401, 다른 사용자 403).
      DESC
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :username, in: :path, type: :string, required: true, description: '회원 username'
      parameter name: :page, in: :query, schema: { type: :integer }, required: false, description: '페이지 번호(1부터, 없으면 1)'

      response '200', '좋아요 목록 반환 성공' do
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
                 count: { type: :integer }
               },
               required: %w[items page pages count]

        let(:owner) { users(:john) }
        let(:Authorization) { auth_token(owner) }
        let(:username) { owner.username }
        let(:page) { 1 }

        before { load_api_state('get_api_v1_users_username_likes_success') }

        run_test! do |response|
          expect(response.parsed_body['items'].map { |item| item['kind'] }).to eq(%w[post article])
          expect(response.parsed_body).to include('page' => 1, 'pages' => 1, 'count' => 2)
          expect_api_snapshot(response, 'get_api_v1_users_username_likes_success')
        end
      end

      response '401', '비로그인' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:username) { owner.username }

        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_users_username_likes_unauthorized') }
      end

      response '403', '다른 사용자' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:Authorization) { auth_token(users(:john)) }
        let(:username) { owner.username }

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'forbidden')
          expect_api_snapshot(response, 'get_api_v1_users_username_likes_forbidden')
        end
      end

      response '404', '없는 사용자' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:Authorization) { auth_token(users(:john)) }
        let(:username) { 'no-such-user' }

        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_users_username_likes_not_found') }
      end
    end
  end

  {
    'followers' => [ '프로필 팔로워 목록(본인 전용)', '나를 팔로우하는 actor' ],
    'following' => [ '프로필 팔로잉 목록(본인 전용)', '내가 팔로우하는 actor' ]
  }.each do |direction, (summary, actor_desc)|
    path "/api/v1/users/{username}/#{direction}" do
      get summary do
        tags 'Users'
        description <<~DESC
          본인의 #{direction == 'followers' ? '팔로워' : '팔로잉'} 전체를 대기·수락 상태 모두 담아 반환합니다. 페이지 없이 created_at desc, id desc 순입니다.
          #{direction}는 #{actor_desc}입니다. 로컬 회원은 handle이 @username이고 profile_path가 /@username,
          원격 actor는 handle이 @username@server이고 profile_path가 null입니다. 본인만 볼 수 있습니다(비로그인 401, 다른 사용자 403).
        DESC
        produces 'application/json'
        security [ { cookie_auth: [] }, { bearer_auth: [] } ]
        parameter name: :username, in: :path, type: :string, required: true, description: '회원 username'

        response '200', '목록 반환 성공' do
          schema type: :object,
                 properties: {
                   items: {
                     type: :array,
                     items: {
                       type: :object,
                       properties: {
                         id: { type: :string, description: 'Following uuid' },
                         status: { type: :string, enum: %w[pending accepted] },
                         actor: {
                           type: :object,
                           properties: {
                             name: { type: :string },
                             handle: { type: :string },
                             avatar_url: { type: :string, nullable: true },
                             profile_path: { type: :string, nullable: true }
                           },
                           required: %w[name handle avatar_url profile_path]
                         }
                       },
                       required: %w[id status actor]
                     }
                   }
                 },
                 required: %w[items]

          let(:owner) { users(:john) }
          let(:Authorization) { auth_token(owner) }
          let(:username) { owner.username }

          before { load_api_state("get_api_v1_users_username_#{direction}_success") }

          run_test! do |response|
            expect(response.parsed_body['items'].size).to eq(1)
            expect_api_snapshot(response, "get_api_v1_users_username_#{direction}_success")
          end
        end

        response '401', '비로그인' do
          schema type: :object, properties: { error: { type: :string } }, required: %w[error]

          let(:username) { owner.username }

          run_test! { |response| expect_api_snapshot(response, "get_api_v1_users_username_#{direction}_unauthorized") }
        end

        response '403', '다른 사용자' do
          schema type: :object, properties: { error: { type: :string } }, required: %w[error]

          let(:Authorization) { auth_token(users(:john)) }
          let(:username) { owner.username }

          run_test! do |response|
            expect(response.parsed_body).to eq('error' => 'forbidden')
            expect_api_snapshot(response, "get_api_v1_users_username_#{direction}_forbidden")
          end
        end

        response '404', '없는 사용자' do
          schema type: :object, properties: { error: { type: :string } }, required: %w[error]

          let(:Authorization) { auth_token(users(:john)) }
          let(:username) { 'no-such-user' }

          run_test! { |response| expect_api_snapshot(response, "get_api_v1_users_username_#{direction}_not_found") }
        end
      end
    end
  end

  describe '프로필 카드' do
    it '본인 로그인일 때만 own이 true다' do
      get "/api/v1/users/#{owner.username}", headers: { 'Authorization' => auth_token(users(:jane)) }
      expect(response.parsed_body.dig('user', 'own')).to be(false)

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

      # 글 탭은 발행된 블로그도 포함한다(standalone.visible).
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
      get "/api/v1/users/#{owner.username}/unknown"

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

  describe '본인 전용 탭' do
    def get_as(user, path)
      get path, headers: { 'Authorization' => auth_token(user) }
    end

    def remote_actor
      Fedipub::Actor.create!(
        federated_url: 'https://remote.example/@alice', username: 'alice', name: 'Alice', server: 'remote.example',
        inbox_url: 'https://remote.example/users/alice/inbox', outbox_url: 'https://remote.example/users/alice/outbox',
        followers_url: 'https://remote.example/users/alice/followers', followings_url: 'https://remote.example/users/alice/following',
        profile_url: 'https://remote.example/@alice', actor_type: 'Person', local: false
      )
    end

    it '팔로워는 대기·수락 모두 created_at desc로 내고 handle·profile_path를 정한다' do
      accepted = Fedipub::Following.create!(actor: users(:jane).fedipub_actor, target_actor: owner.fedipub_actor,
                                            status: 'accepted', created_at: 2.hours.ago)
      pending = Fedipub::Following.create!(actor: remote_actor, target_actor: owner.fedipub_actor,
                                           status: 'pending', created_at: 1.hour.ago)

      get_as(owner, "/api/v1/users/#{owner.username}/followers")

      expect(response).to have_http_status(:ok)
      items = response.parsed_body['items']
      expect(items.map { |item| item.values_at('id', 'status') }).to eq([ [ pending.to_param, 'pending' ], [ accepted.to_param, 'accepted' ] ])
      expect(items.first['actor']).to include('name' => 'Alice', 'handle' => '@alice@remote.example', 'avatar_url' => nil, 'profile_path' => nil)
      expect(items.last['actor']).to include('handle' => "@#{users(:jane).username}", 'profile_path' => "/@#{users(:jane).username}")
    end

    it 'Bearer 토큰 발급 후에도 세션 쿠키 없이 토큰만으로 인증한다' do
      token = auth_token(owner)

      get "/api/v1/users/#{owner.username}/likes", headers: { 'Accept' => 'application/json' }
      expect(response).to have_http_status(:unauthorized)

      get "/api/v1/users/#{owner.username}/likes", headers: { 'Accept' => 'application/json', 'Authorization' => token }
      expect(response).to have_http_status(:ok)
      expect(request.headers['Cookie']).to be_blank
    end

    it '팔로잉은 target_actor를 created_at desc, id desc 순으로 낸다' do
      same_time = 1.hour.ago
      same_time_first = Fedipub::Following.create!(actor: owner.fedipub_actor, target_actor: users(:jane).fedipub_actor, created_at: same_time)
      same_time_second = Fedipub::Following.create!(actor: owner.fedipub_actor, target_actor: users(:john).fedipub_actor, created_at: same_time)
      older = Fedipub::Following.create!(actor: owner.fedipub_actor, target_actor: users(:admin).fedipub_actor, created_at: 2.hours.ago)

      get_as(owner, "/api/v1/users/#{owner.username}/following")

      items = response.parsed_body['items']
      expect(items.pluck('id')).to eq([ same_time_second.to_param, same_time_first.to_param, older.to_param ])
      expect(items.map { |item| item.dig('actor', 'profile_path') })
        .to eq(%i[john jane admin].map { |key| "/@#{users(key).username}" })
    end

    it 'actor가 없는 본인은 세 탭 모두 빈 목록 200이다' do
      owner.fedipub_actor.destroy!
      token = auth_token(owner)

      %w[likes followers following].each do |tab|
        get "/api/v1/users/#{owner.username}/#{tab}", headers: { 'Authorization' => token }
        expect(response).to have_http_status(:ok), tab
        expect(response.headers['Cache-Control']).to eq('no-store'), tab
        expect(response.parsed_body['items']).to eq([]), tab
      end
    end

    it '프로필 조회에 tab=likes 쿼리가 붙어도 비로그인에게 200이다' do
      get "/api/v1/users/#{owner.username}?tab=likes"

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.dig('user', 'username')).to eq(owner.username)
    end

    it '공개 탭은 지금처럼 비로그인도 200이다' do
      get "/api/v1/users/#{owner.username}/posts"

      expect(response).to have_http_status(:ok)
    end
  end
end
