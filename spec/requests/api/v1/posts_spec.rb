# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../support/post_schema'

RSpec.describe 'Posts', type: :request do
  fixtures :users, :fedipub_actors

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

        let(:remote_actor) do
          Fedipub::Actor.create!(username: 'remote_writer', server: 'remote.example', name: '원격 작성자',
                                 federated_url: 'https://remote.example/users/remote_writer', local: false,
                                 inbox_url: 'https://remote.example/inbox', outbox_url: 'https://remote.example/outbox',
                                 actor_type: 'Person')
        end
        let!(:later) { Post.create!(body: '<p>늦은 답글</p>', user: users(:jane), parent: root, created_at: 1.minute.from_now) }
        let!(:remote_reply) do
          Post.create!(body: '<p>원격 답글</p>', fedipub_actor: remote_actor, parent: root,
                       federated_url: 'https://remote.example/notes/1')
        end
        let(:slug) { root.slug }

        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['can_reply']).to be(true)
          expect(body['root']).to include('id' => root.id, 'depth' => 0, 'permalink' => "/posts/#{root.slug}",
                                          'author_username' => 'john', 'author_actor_path' => nil,
                                          'author_name' => '존 도',
                                          'liked' => false, 'boosted' => false, 'owned' => false)
          expect(body['replies'].pluck('id')).to eq([ remote_reply.id, later.id ])
          remote = body['replies'].first
          expect(remote).to include('author_username' => nil, 'author_actor_path' => "/actors/#{remote_actor.id}",
                                    'author_name' => '원격 작성자',
                                    'author_address' => '@remote_writer@remote.example',
                                    'parent_id' => root.id, 'parent_author_name' => users(:john).name)
          expect(body['replies'].all? { |r| r['owned'] == false && r['liked'] == false }).to be(true)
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

        context '폐기된 글' do
          let(:slug) { root.tap(&:discard).slug }

          run_test!
        end

        context '블로그 slug' do
          let(:slug) do
            Post.create!(title: '긴 글', body: '<p>본문</p>', user: users(:john), post_type: :blog,
                         status: :published, published_at: Time.current, slug: 'api-posts-blog').slug
          end

          run_test!
        end
      end
    end
  end
end
