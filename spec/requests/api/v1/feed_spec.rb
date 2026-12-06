# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../support/post_schema'

RSpec.describe 'Feed', type: :request do
  fixtures :users, :fedipub_actors

  def auth_token(user)
    post api_v1_auth_login_path, params: { user: { email: user.email, password: 'password' } }, as: :json
    response.headers['Authorization']
  end

  path '/api/v1/feed' do
    get '피드 조회' do
      tags 'Feed'
      description '현재 사용자의 팔로잉, 자신의 포스트, 부스트된 포스트를 시간순으로 반환합니다. 인증이 필요합니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :page,
                in: :query,
                type: :integer,
                required: false,
                description: '페이지 번호 (countless 페이지네이션)'

      response '200', '피드 조회 성공' do
        schema type: :object,
               properties: {
                 posts: { type: :array, items: PostSchema::ITEM },
                 pagination: {
                   type: :object,
                   properties: {
                     next_page: { type: :integer, nullable: true },
                     limit: { type: :integer }
                   },
                   required: %w[limit]
                 }
               },
               required: %w[posts pagination]

        let(:Authorization) { auth_token(users(:john)) }
        run_test!

        # 기본 케이스는 다음 페이지가 없어 next_page가 null이라 타입이 검증되지
        # 않는다. 2페이지가 생기는 상황을 따로 태워 정수임을 고정한다.
        context '다음 페이지가 있을 때' do
          before { 25.times { |i| Post.create!(body: "feed post #{i}", user: users(:john)) } }

          let(:Authorization) { auth_token(users(:john)) }

          run_test! do |response|
            next_page = JSON.parse(response.body).dig('pagination', 'next_page')

            expect(next_page).to be_a(Integer)
            expect(next_page).to eq(2)
          end
        end

        # 원격 글이 본인 부스트로만 피드에 오른 경우 부스트한 사람의 표시 이름(name)을 낸다.
        context '부스트로 올라온 글이 있을 때' do
          let(:boosted_post) do
            stranger = Fedipub::Actor.create!(
              federated_url: 'https://remote.example/users/stranger', username: 'stranger', name: 'Stranger',
              server: 'remote.example', inbox_url: 'https://remote.example/users/stranger/inbox',
              outbox_url: 'https://remote.example/users/stranger/outbox', profile_url: 'https://remote.example/@stranger',
              actor_type: 'Person', local: false
            )
            Post.create!(body: 'boosted', fedipub_actor: stranger, federated_url: 'https://remote.example/notes/boosted')
          end
          let(:boosted_item) { JSON.parse(response.body)['posts'].find { |post| post['id'] == boosted_post.id } }

          let!(:own_post) { Post.create!(body: 'own', user: users(:john)) }

          before { Boost.create!(actor: users(:john).fedipub_actor, boostable: boosted_post) }

          let(:Authorization) { auth_token(users(:john)) }

          run_test! do |response|
            own_item = JSON.parse(response.body)['posts'].find { |post| post['id'] == own_post.id }

            expect(boosted_item['boosted_by']).to eq(users(:john).name)
            expect(own_item).to include('boosted_by' => nil)
          end

          # null은 "부스트 아님"이라 이름이 비면 빈 문자열을 내고, SPA가 "알 수 없음"으로 대신한다.
          context '부스트한 사람의 이름이 비었으면' do
            before { users(:john).update_column(:name, '') }

            run_test! do
              expect(boosted_item).to include('boosted_by' => '')
            end
          end
        end
      end

      response '401', '인증 실패' do
        schema type: :object,
               properties: {
                 error: { type: :string }
               },
               required: %w[error]

        let(:Authorization) { nil }
        run_test!
      end
    end
  end
end
