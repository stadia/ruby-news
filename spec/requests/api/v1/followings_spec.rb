# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../support/api_snapshots'

RSpec.describe 'Followings', type: :request do
  include ApiSnapshots

  fixtures :users, :sites, :fedipub_actors

  let(:john) { users(:john) }
  error_schema = { type: :object, properties: { error: { type: :string } }, required: %w[error] }
  let(:remote_actor) do
    Fedipub::Actor.create!(
      federated_url: 'https://remote.example/@alice', username: 'alice', name: 'Alice', server: 'remote.example',
      inbox_url: 'https://remote.example/users/alice/inbox', outbox_url: 'https://remote.example/users/alice/outbox',
      followers_url: 'https://remote.example/users/alice/followers', followings_url: 'https://remote.example/users/alice/following',
      profile_url: 'https://remote.example/@alice', actor_type: 'Person', local: false
    )
  end
  # 원격 actor가 john을 건 대기 요청(대상은 john). 원격이 보낸 Follow 활동이 있다.
  let!(:pending_following) do
    Fedipub::Following.create!(actor: remote_actor, target_actor: john.fedipub_actor, status: :pending).tap do |following|
      Fedipub::Activity.create!(actor: remote_actor, action: 'Follow', entity: john.fedipub_actor, to: [ john.fedipub_actor.federated_url ])
      expect(following.follow_activity).to be_present
    end
  end

  # HTTP 비교와 같은 상태를 넣고 그 안의 대기 요청을 돌려준다. 바깥 let!이 먼저 부르므로 상태도 여기서 넣는다.
  def snapshot_following(name, target)
    load_api_state(name)
    Fedipub::Following.find_by!(target_actor: users(target).fedipub_actor)
  end

  path '/api/v1/followings/{id}/accept' do
    put '팔로우 요청 수락' do
      tags 'Followings'
      description <<~DESC
        대기 중인 팔로우 요청을 대상(target)이 수락합니다. 성공하면 status가 accepted인 팔로우 한 줄을 돌려줍니다(actor는 팔로우를 건 쪽).
        이미 수락된 요청을 다시 호출하면 Accept 활동을 중복 생성하지 않고 현재 행을 200으로 돌려줍니다.
        Follow 활동이 없어 수락할 수 없으면 422 accept_failed입니다. 팔로우를 건 쪽이나 관계없는 사용자는 403, 없는 id(이미 거절·취소돼 삭제됨)는 404, 비로그인은 401입니다.
      DESC
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :id, in: :path, type: :string, required: true, description: 'Following uuid'

      response '200', '수락 성공' do
        schema type: :object,
               properties: {
                 following: {
                   type: :object,
                   properties: {
                     id: { type: :string },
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
               },
               required: %w[following]

        let(:Authorization) { auth_token(john) }
        let(:pending_following) { snapshot_following('put_api_v1_followings_id_accept_accepted', :john) }
        let(:id) { pending_following.to_param }

        run_test! do |response|
          expect(response.parsed_body['following']).to include('id' => id, 'status' => 'accepted')
          expect(pending_following.reload).to be_accepted
          expect(Fedipub::Activity.where(action: 'Accept', actor: john.fedipub_actor).count).to eq(1)
          expect_api_snapshot(response, 'put_api_v1_followings_id_accept_accepted')
        end
      end

      response '401', '비로그인' do
        schema error_schema
        let(:id) { pending_following.to_param }

        run_test!
      end

      response '403', '대상이 아닌 사용자(관계없는 제3자)' do
        schema error_schema
        let(:Authorization) { auth_token(john) }
        let(:pending_following) { snapshot_following('put_api_v1_followings_id_accept_forbidden', :jane) }
        let(:id) { pending_following.to_param }

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'forbidden')
          expect(pending_following.reload).to be_pending
          expect_api_snapshot(response, 'put_api_v1_followings_id_accept_forbidden')
        end
      end

      response '404', '없는 팔로우(이미 거절·취소돼 삭제됨)' do
        schema error_schema
        let(:Authorization) { auth_token(john) }
        let(:pending_following) { snapshot_following('put_api_v1_followings_id_accept_not_found', :john) }
        let(:id) { '00000000-0000-4000-8000-000000000009' }

        run_test! { |response| expect_api_snapshot(response, 'put_api_v1_followings_id_accept_not_found') }
      end

      response '422', 'Follow 활동이 없어 수락 실패' do
        schema error_schema
        let(:Authorization) { auth_token(john) }
        let(:pending_following) { snapshot_following('put_api_v1_followings_id_accept_failed', :john) }
        let(:id) { pending_following.to_param }

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'accept_failed')
          expect(pending_following.reload).to be_pending
          expect(Fedipub::Activity.where(action: 'Accept').count).to eq(0)
          expect_api_snapshot(response, 'put_api_v1_followings_id_accept_failed')
        end
      end
    end
  end

  path '/api/v1/followings/{id}' do
    delete '팔로우 거절·언팔로우' do
      tags 'Followings'
      description <<~DESC
        본인이 대상인 팔로우 요청을 거절하거나 본인이 건 팔로우를 취소합니다(확인 없이 바로 삭제). 관계없는 사용자는 403,
        없는 id(이미 거절·취소돼 삭제됨)는 404, 비로그인은 401입니다.
      DESC
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :id, in: :path, type: :string, required: true, description: 'Following uuid'

      response '204', '삭제 성공' do
        let(:Authorization) { auth_token(john) }
        let(:pending_following) { snapshot_following('delete_api_v1_followings_id_success', :john) }
        let(:id) { pending_following.to_param }

        run_test! do |response|
          expect(Fedipub::Following.exists?(pending_following.id)).to be(false)
          expect_api_snapshot(response, 'delete_api_v1_followings_id_success')
        end
      end

      response '401', '비로그인' do
        schema error_schema
        let(:id) { pending_following.to_param }

        run_test!
      end

      response '403', '관계없는 사용자' do
        schema error_schema
        let(:Authorization) { auth_token(john) }
        let(:pending_following) { snapshot_following('delete_api_v1_followings_id_forbidden', :jane) }
        let(:id) { pending_following.to_param }

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'forbidden')
          expect(Fedipub::Following.exists?(pending_following.id)).to be(true)
          expect_api_snapshot(response, 'delete_api_v1_followings_id_forbidden')
        end
      end

      response '404', '없는 팔로우(이미 거절·취소돼 삭제됨)' do
        schema error_schema
        let(:Authorization) { auth_token(john) }
        let(:pending_following) { snapshot_following('delete_api_v1_followings_id_not_found', :john) }
        let(:id) { '00000000-0000-4000-8000-000000000009' }

        run_test! { |response| expect_api_snapshot(response, 'delete_api_v1_followings_id_not_found') }
      end
    end
  end

  it '본인이 건 수락된 팔로우(언팔로우)도 204로 지우고 연합 Undo를 남긴다' do
    load_api_state('delete_api_v1_followings_id_unfollowed')
    following = Fedipub::Following.find_by!(actor: john.fedipub_actor, target_actor: users(:jane).fedipub_actor)

    delete "/api/v1/followings/#{following.to_param}", headers: { 'Accept' => 'application/json', 'Authorization' => auth_token(john) }

    expect(response).to have_http_status(:no_content)
    expect(Fedipub::Following.exists?(following.id)).to be(false)
    expect(Fedipub::Activity.where(actor: john.fedipub_actor, action: 'Undo').count).to eq(1)
    expect_api_snapshot(response, 'delete_api_v1_followings_id_unfollowed')
  end

  it '수락 전 본인이 건 팔로우 요청 취소도 204로 지운다' do
    following = Fedipub::Following.create!(actor: john.fedipub_actor, target_actor: users(:jane).fedipub_actor, status: :pending)

    delete "/api/v1/followings/#{following.to_param}", headers: { 'Accept' => 'application/json', 'Authorization' => auth_token(john) }

    expect(response).to have_http_status(:no_content)
    expect(Fedipub::Following.exists?(following.id)).to be(false)
  end

  it '팔로우를 건 쪽(actor)은 수락할 수 없다(accept?는 target만 허용)' do
    following = Fedipub::Following.create!(actor: john.fedipub_actor, target_actor: users(:jane).fedipub_actor, status: :pending)

    put "/api/v1/followings/#{following.to_param}/accept", headers: { 'Authorization' => auth_token(john) }

    expect(response).to have_http_status(:forbidden)
    expect(response.parsed_body).to eq('error' => 'forbidden')
  end

  it '이미 수락된 요청을 다시 수락하면 200으로 현재 행을 돌려주고 Accept 활동을 중복 생성하지 않는다' do
    token = auth_token(john)
    2.times { put "/api/v1/followings/#{pending_following.to_param}/accept", headers: { 'Authorization' => token } }

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['following']).to include('id' => pending_following.to_param, 'status' => 'accepted')
    expect(Fedipub::Activity.where(action: 'Accept', actor: john.fedipub_actor).count).to eq(1)
  end

  it '같은 행을 두 번 지우면 두 번째는 404다' do
    token = auth_token(john)
    2.times { delete "/api/v1/followings/#{pending_following.to_param}", headers: { 'Authorization' => token } }

    expect(response).to have_http_status(:not_found)
  end
end
