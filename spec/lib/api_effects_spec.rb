# typed: false
# frozen_string_literal: true

require 'open3'
require 'rails_helper'
require_relative '../support/api_effects'
require_relative '../support/api_parity'
require_relative '../support/api_parity_upstream'

# 쓰기 API가 응답 밖에서 한 일(DB 변경·Job 등록)을 기준 파일과 비교한다. HTTP 비교는 bin/api-parity가 같은 코드로 한다.
RSpec.describe ApiEffects, type: :request do
  include ApiSnapshots
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  fixtures :users, :articles, :sites, :fedipub_actors

  let(:connection) { ActiveRecord::Base.connection.raw_connection }

  around { |example| travel_to(Time.zone.parse('2026-11-29 12:00:00')) { example.run } }

  before(:all) do
    next if defined?(@mail_collector_installed)

    @mail_collector_installed = true
    ActionMailer::Base.after_deliver do
      collector = Thread.current[:api_effects_spec_mails]
      collector << ApiEffects.mail_entry(template: action_name, to: message.to) if collector && message.perform_deliveries
    end
  end

  # 요청 파일을 그대로 보내고 부수 효과를 모은다. 로그인이 남긴 변경은 기준 시점 전이라 빠진다.
  def effects_of(name)
    reset! # 앞 요청의 세션으로 다시 로그인하면 활동이 하나 더 생긴다.
    load_api_state(name)
    request = ApiSnapshots.read_request!(name)
    headers = request.fetch('headers').dup
    if request['auth'] == 'bearer'
      post api_v1_auth_login_path, params: { user: { email: 'john@example.com', password: 'password' } }, as: :json
      headers['authorization'] = response.headers['Authorization']
      reset!
    elsif request['auth'] == 'session'
      post api_v1_auth_login_path, params: { user: { email: 'john@example.com', password: 'password' }, session_only: true }, as: :json
    end
    clear_enqueued_jobs
    mails = []
    Thread.current[:api_effects_spec_mails] = mails
    before = described_class.capture(connection)
    yield if block_given?
    process(request.fetch('method').downcase.to_sym, request.fetch('path'), params: request['body'], headers:)
    jobs = enqueued_jobs.map { |job| ApiEffects.job_entry(job) }
    described_class.diff(before, described_class.capture(connection), jobs, mails:, response:, redact: request.fetch('redact', []), authorization: headers['authorization'])
  ensure
    Thread.current[:api_effects_spec_mails] = nil
  end

  def expect_mismatch(effects, name, parts)
    expect { described_class.verify!(effects, name) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, "effects mismatch: #{name}.json (differs in: #{parts})")
  end

  describe '기사 좋아요' do
    let(:name) { 'post_api_v1_articles_slug_like_created' }

    it '기준 파일과 같다' do
      expect { described_class.verify!(effects_of(name), name) }.not_to raise_error
      expect(response).to have_http_status(:created)
    end

    it '응답이 같아도 저장이 빠지거나 값이 다르거나 Job이 빠지면 검출한다' do
      effects = effects_of(name)

      expect_mismatch(effects.merge('database' => effects['database'].except('likes')), name, 'likes')
      expect_mismatch(effects.merge('jobs' => effects['jobs'].drop(1)), name, 'jobs')

      wrong_count = effects_of(name) { Article.where(slug: 'ruby-3-4-features').update_all(likers_count: 5) }
      expect_mismatch(wrong_count, name, 'articles')
    end

    it '요청하지 않은 테이블이 바뀌어도 검출한다' do
      allow_any_instance_of(Like).to receive(:enqueue_thumbnail_generation) { users(:jane).update_columns(name: '바뀐 이름') }

      expect_mismatch(effects_of(name), name, 'jobs, users')
    end
  end

  describe '기사 등록' do
    let(:name) { 'post_api_v1_articles_created' }

    before do
      page = Struct.new(:body, :status, :headers).new(ApiParityUpstream::PAGES.fetch('https://example.com/new-article'), 200, {})
      allow(SafeHttp).to receive(:fetch).and_return(page)
    end

    it '기준 파일과 같다' do
      expect { described_class.verify!(effects_of(name), name) }.not_to raise_error
      expect(response).to have_http_status(:created)
    end

    it '좋아요 저장이나 ArticleJob 등록이 빠지면 검출한다' do
      effects = effects_of(name)

      expect_mismatch(effects.merge('jobs' => effects['jobs'].reject { |job| job['job'] == 'ArticleJob' }), name, 'jobs')
      expect_mismatch(effects.merge('database' => effects['database'].except('likes')), name, 'likes')
    end
  end

  describe '인증·계정 부수 효과와 메일 비교' do
    it '가입은 기준 파일과 같고, 메일 누락·중복 발송·잘못된 받는 사람·잘못된 메일 종류를 검출한다' do
      name = 'post_api_v1_auth_signup_created'
      effects = effects_of(name)

      expect { described_class.verify!(effects, name) }.not_to raise_error
      expect(effects['mails']).to eq([ { 'template' => 'confirmation_instructions', 'to' => [ 'newbie@example.com' ] } ])

      expect_mismatch(effects.merge('mails' => []), name, 'mails')
      expect_mismatch(effects.merge('mails' => effects['mails'] * 2), name, 'mails')
      expect_mismatch(effects.merge('mails' => [ { 'template' => 'confirmation_instructions', 'to' => [ 'wrong@example.com' ] } ]), name, 'mails')
      expect_mismatch(effects.merge('mails' => [ { 'template' => 'reset_password_instructions', 'to' => [ 'newbie@example.com' ] } ]), name, 'mails')
    end

    it '미등록 이메일 확인·재설정 요청은 DB 변경·Job·메일이 모두 없다는 기준과 일치한다' do
      %w[post_api_v1_auth_confirmation_unknown_email post_api_v1_auth_password_unknown_email].each do |name|
        effects = effects_of(name)

        expect(effects).to eq('database' => {}, 'jobs' => [], 'mails' => [])
        expect { described_class.verify!(effects, name) }.not_to raise_error
      end
    end

    it 'Bearer 로그아웃은 refresh token 폐기나 jwt_denylists 추가가 빠지면 실패한다' do
      name = 'delete_api_v1_auth_logout_bearer'
      effects = effects_of(name)

      expect { described_class.verify!(effects, name) }.not_to raise_error
      expect_mismatch(effects.merge('database' => effects['database'].except('refresh_tokens')), name, 'refresh_tokens')
      expect_mismatch(effects.merge('database' => effects['database'].except('jwt_denylists')), name, 'jwt_denylists')
    end

    it '이메일을 바꾸면 새 주소로 확인 메일 1건을 보내고, 빠지면 실패한다' do
      name = 'patch_api_v1_account_email_changed'
      effects = effects_of(name)

      expect { described_class.verify!(effects, name) }.not_to raise_error
      expect(effects['mails']).to eq([ { 'template' => 'confirmation_instructions', 'to' => [ 'changed@example.com' ] } ])
      expect_mismatch(effects.merge('mails' => []), name, 'mails')
    end

    it '토큰 갱신은 기존 refresh token 폐기가 빠지면 실패한다' do
      name = 'post_api_v1_auth_refresh_success'
      effects = effects_of(name)

      expect { described_class.verify!(effects, name) }.not_to raise_error
      without_revoke = effects.merge('database' => { 'refresh_tokens' => effects.dig('database', 'refresh_tokens').except('updated') })
      expect_mismatch(without_revoke, name, 'refresh_tokens')
    end
  end

  describe '.diff' do
    let(:row) { { 'id' => 1, 'name' => 'a', 'token_digest' => nil, 'uuid' => nil } }

    def diff(before, after)
      described_class.diff({ 'things' => before }, { 'things' => after }, [])['database']
    end

    it '추가·변경·삭제한 행을 나누고 그대로인 테이블은 뺀다' do
      changed = row.merge('name' => 'b')

      expect(diff([ row ], [ row ])).to eq({})
      expect(diff([], [ row ])).to eq('things' => { 'inserted' => [ row ] })
      expect(diff([ row ], [])).to eq('things' => { 'deleted' => [ row ] })
      expect(diff([ row ], [ changed ])).to eq('things' => { 'updated' => [ { 'id' => 1, 'changes' => { 'name' => %w[a b] } } ] })
    end

    it '비밀 값과 무작위 UUID는 있는지만 남긴다' do
      secret = row.merge('token_digest' => 'raw-digest', 'uuid' => SecureRandom.uuid)

      expect(diff([], [ secret ]).to_s).not_to include('raw-digest', secret['uuid'])
      expect(diff([ row ], [ secret ])).to eq(
        'things' => { 'updated' => [ { 'id' => 1, 'changes' => { 'token_digest' => [ nil, '[REDACTED]' ], 'uuid' => [ nil, '[UUID]' ] } } ] }
      )
    end

    it '비밀 값이 바뀌면 원문 없이 바뀐 사실을 남긴다' do
      old = row.merge('token_digest' => 'old-digest')

      expect(diff([ old ], [ old.merge('token_digest' => 'new-digest') ])).to eq(
        'things' => { 'updated' => [ { 'id' => 1, 'changes' => { 'token_digest' => %w[[REDACTED] [REDACTED]] } } ] }
      )
    end

    it '시각 열(reset_password_sent_at)은 ISO-8601 시각만 그대로 남기고 비밀 문자열은 가린다' do
      before_row = { 'id' => 1, 'reset_password_sent_at' => nil, 'private_key' => nil, 'public_key' => nil, 'jti' => nil }
      after_row = {
        'id' => 1,
        'reset_password_sent_at' => '2026-11-29T03:00:00',
        'private_key' => '-----BEGIN RSA PRIVATE KEY-----',
        'public_key' => '-----BEGIN PUBLIC KEY-----',
        'jti' => SecureRandom.uuid
      }

      expect(diff([ before_row ], [ after_row ])).to eq(
        'things' => {
          'updated' => [
            {
              'id' => 1,
              'changes' => {
                'jti' => [ nil, '[UUID]' ],
                'private_key' => [ nil, '[REDACTED]' ],
                'public_key' => [ nil, '[REDACTED]' ],
                'reset_password_sent_at' => [ nil, '2026-11-29T03:00:00' ]
              }
            }
          ]
        }
      )
      expect(diff([ before_row ], [ before_row.merge('reset_password_sent_at' => 'not-a-timestamp-secret') ]).to_s)
        .not_to include('not-a-timestamp-secret')
    end

    it 'refresh_token 치환 시나리오는 응답 원문의 SHA-256과 DB token_digest 일치를 마스킹 전에 확인한다' do
      raw = 'opaque-refresh-token-value'
      digest = Digest::SHA256.hexdigest(raw)
      inserted = { 'id' => 1, 'token_digest' => digest }
      response = Struct.new(:body).new(JSON.generate('refresh_token' => raw))
      redact = [ %w[refresh_token] ]

      actual = described_class.diff({ 'refresh_tokens' => [] }, { 'refresh_tokens' => [ inserted ] }, [], response:, redact:)
      expect(actual.dig('database', 'refresh_tokens', 'inserted')).to eq([ { 'id' => 1, 'token_digest' => '[REDACTED]' } ])

      wrong = Struct.new(:body).new(JSON.generate('refresh_token' => 'different-refresh-token'))
      expect { described_class.diff({ 'refresh_tokens' => [] }, { 'refresh_tokens' => [ inserted ] }, [], response: wrong, redact:) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, 'refresh token digest mismatch between response and database')
    end

    it 'Bearer 요청이 추가한 jwt_denylists 행은 그 요청 토큰의 jti와 같아야 한다' do
      jti = SecureRandom.uuid
      token_for = ->(claims) { "Bearer header.#{[ JSON.generate(claims) ].pack('m0').tr('+/', '-_').delete('=')}.signature" }
      denylist = ->(authorization) do
        described_class.diff({ 'jwt_denylists' => [] }, { 'jwt_denylists' => [ { 'id' => 1, 'jti' => jti } ] }, [], authorization:)
      end

      expect(denylist.call(token_for.call('sub' => '1', 'jti' => jti)).dig('database', 'jwt_denylists', 'inserted')).to eq([ { 'id' => 1, 'jti' => '[UUID]' } ])
      [ token_for.call('jti' => SecureRandom.uuid), token_for.call('sub' => '1'), token_for.call([]), 'Bearer broken' ].each do |authorization|
        expect { denylist.call(authorization) }
          .to raise_error(RSpec::Expectations::ExpectationNotMetError, 'denylisted jti does not match the request token')
      end
    end

    it '새 글 생성 시나리오에서만 응답·DB slug 일치와 parameterize 형식을 검증한 뒤 [RANDOM]으로 치환한다' do
      post = { 'id' => 1, 'slug' => 'kfy41ehtrl8brvmv8ckovw' }
      shortened = { 'id' => 1, 'slug' => 'a1_b2-c3_d4-e5' }
      redact = [ %w[post slug], %w[post permalink] ]
      response_for = ->(id, slug) { Struct.new(:body).new(JSON.generate('post' => { 'id' => id, 'slug' => slug })) }
      changes = ->(before, after, **opts) { described_class.diff({ 'posts' => before }, { 'posts' => after }, [], **opts).dig('database', 'posts') }

      # 치환 지정이 없는 시나리오는 어떤 slug도 바꾸지 않는다.
      expect(changes.call([], [ post ])).to eq('inserted' => [ post ])
      expect(changes.call([], [ post.merge('slug' => 'short') ])).to eq('inserted' => [ post.merge('slug' => 'short') ])
      expect(changes.call([ post ], [ post.merge('slug' => 'published-title-of-post') ]))
        .to eq('updated' => [ { 'id' => 1, 'changes' => { 'slug' => [ post['slug'], 'published-title-of-post' ] } } ])
      expect(diff([], [ post ])).to eq('things' => { 'inserted' => [ post ] })

      # 정상 22자 및 하이픈 축약으로 짧아진 parameterize 결과 모두 응답과 일치하면 [RANDOM]으로 치환한다.
      [ post, shortened ].each do |inserted|
        actual = changes.call([], [ inserted ], response: response_for.call(1, inserted['slug']), redact:)
        expect(actual).to eq('inserted' => [ inserted.merge('slug' => '[RANDOM]') ])
      end

      # parameterize로 나올 수 없는 형식(양끝 하이픈, 연속 하이픈, 23자 초과, 대문자, 비ASCII, 빈 값)은 실패한다.
      [ '-leading-hyphen', 'trailing-hyphen-', 'double--hyphen', 'a' * 23, 'UpperCase123', '발행할-제목', '' ].each do |bad_slug|
        expect { changes.call([], [ post.merge('slug' => bad_slug) ], response: response_for.call(1, bad_slug), redact:) }
          .to raise_error(RSpec::Expectations::ExpectationNotMetError, 'invalid random post slug')
      end

      # 응답의 post.slug와 실제 저장된 posts 행의 slug가 다르면 실패한다.
      expect { changes.call([], [ post ], response: response_for.call(1, 'other-valid-slug-1234'), redact:) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, 'post slug mismatch between response and database')
      expect { changes.call([], [ post ], response: response_for.call(999, post['slug']), redact:) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, 'post slug mismatch between response and database')
    end
  end

  # 응답은 스냅샷과 같지만 Job을 알리지 않거나 DB를 바꾸지 않는 서버를 흉내 낸다.
  describe 'bin/api-parity' do
    let(:name) { 'post_api_v1_articles_slug_like_created' }
    let(:before) { { 'likes' => [], 'articles' => [ { 'id' => 1, 'likers_count' => 0 } ] } }
    let(:after) { { 'likes' => [ { 'id' => 1 } ], 'articles' => [ { 'id' => 1, 'likers_count' => 1 } ] } }
    let(:job) { { 'job' => 'ArticleThumbnailJob', 'queue' => 'default', 'arguments' => [ 1 ], 'scheduled_at' => nil } }

    def run_parity(captures, jobs, mails = [], scenario_name: name, expected_mails: [])
      Dir.mktmpdir do |directory|
        stub_const('ApiEffects::DIRECTORY', directory)
        File.write(File.join(directory, "#{scenario_name}.json"), JSON.generate(described_class.diff(before, after, [ job ], mails: expected_mails)))
        allow(described_class).to receive(:capture).and_return(*captures)
        allow(ApiParityUpstream).to receive(:take_jobs).and_return([ { 'job' => 'LoginJob' } ], jobs)
        allow(ApiParityUpstream).to receive(:take_mails).and_return([ { 'template' => 'login_notice', 'to' => [ 'john@example.com' ] } ], mails)
        snapshot = JSON.parse(File.read(File.join(ApiSnapshots::DIRECTORY, "#{scenario_name}.json")))
        response = ApiParity::Response.new(snapshot['status'], snapshot['headers'], JSON.generate(snapshot['body']))
        allow(ApiParity).to receive_messages(reset_database!: nil, auth_headers: {}, send_request: response)
        allow(ApiParity).to receive(:with_database_lock).and_yield(:connection)

        out = StringIO.new
        [ ApiParity.run('http://127.0.0.1:1', [ scenario_name ], database_url: 'unused', out:), out.string ]
      end
    end

    it '부수 효과까지 같으면 통과하고 로그인이 등록한 Job·메일은 세지 않는다' do
      expect(run_parity([ before, after ], [ job ])).to eq([ true, "PASS #{name}\n" ])
    end

    it '응답이 같아도 DB 변경·Job·메일이 어긋나면 실패한다' do
      mail = { 'template' => 'confirmation_instructions', 'to' => [ 'john@example.com' ] }

      expect(run_parity([ before, before ], [ job ])).to eq([ false, "FAIL #{name}: effects mismatch: #{name}.json (differs in: articles, likes)\n" ])
      expect(run_parity([ before, after ], [])).to eq([ false, "FAIL #{name}: effects mismatch: #{name}.json (differs in: jobs)\n" ])
      expect(run_parity([ before, after ], [ job ], [], expected_mails: [ mail ]))
        .to eq([ false, "FAIL #{name}: effects mismatch: #{name}.json (differs in: mails)\n" ])
      expect(run_parity([ before, after ], [ job ], [ mail, mail ], expected_mails: [ mail ]))
        .to eq([ false, "FAIL #{name}: effects mismatch: #{name}.json (differs in: mails)\n" ])
      expect(run_parity([ before, after ], [ job ], [ mail.merge('to' => [ 'other@example.com' ]) ], expected_mails: [ mail ]))
        .to eq([ false, "FAIL #{name}: effects mismatch: #{name}.json (differs in: mails)\n" ])
    end

    it '형식이 틀린 메일 보고는 그 시나리오만 원문 없이 실패시키고 다음 시나리오를 계속 검사한다' do
      next_name = 'get_api_v1_articles_slug_not_found'
      allow(described_class).to receive(:capture).and_return(before)
      allow(ApiParity).to receive_messages(reset_database!: nil, auth_headers: {})
      allow(ApiParity).to receive(:with_database_lock).and_yield(:connection)

      [ nil, 'raw-recipient', [ nil ], [] ].each do |to|
        allow(ApiParity).to receive(:send_request) do |_uri, method, *|
          if method == 'POST'
            body = StringIO.new(JSON.generate('template' => 'confirmation_instructions', 'to' => to))
            ApiParityUpstream.call('REQUEST_METHOD' => 'POST', 'PATH_INFO' => '/mails', 'rack.input' => body)
          end
          snapshot = JSON.parse(File.read(File.join(ApiSnapshots::DIRECTORY, "#{method == 'POST' ? name : next_name}.json")))
          ApiParity::Response.new(snapshot['status'], snapshot['headers'], JSON.generate(snapshot['body']))
        end

        out = StringIO.new
        ApiParity.run('http://127.0.0.1:1', [ name, next_name ], database_url: 'unused', out:)

        expect(out.string).to eq("FAIL #{name}: invalid mail entry in effects\nPASS #{next_name}\n")
      end
    end

    it '필수 부수 효과 시나리오의 기준 파일이 없으면 HTTP 응답만 통과시키지 않고 실패한다' do
      Dir.mktmpdir do |directory|
        stub_const('ApiEffects::DIRECTORY', directory)
        allow(described_class).to receive(:capture).and_return(before, after)
        allow(ApiParityUpstream).to receive(:take_jobs).and_return([], [ job ])
        allow(ApiParityUpstream).to receive(:take_mails).and_return([], [])
        snapshot = JSON.parse(File.read(File.join(ApiSnapshots::DIRECTORY, "#{name}.json")))
        response = ApiParity::Response.new(snapshot['status'], snapshot['headers'], JSON.generate(snapshot['body']))
        allow(ApiParity).to receive_messages(reset_database!: nil, auth_headers: {}, send_request: response)
        allow(ApiParity).to receive(:with_database_lock).and_yield(:connection)

        out = StringIO.new
        passed = ApiParity.run('http://127.0.0.1:1', [ name ], database_url: 'unused', out:)

        expect(passed).to be(false)
        expect(out.string).to include("FAIL #{name}: missing snapshot: #{name}.json")
      end
    end

    it '응답의 post.slug와 DB 삽입 행의 slug가 다르면 HTTP 비교가 실패한다' do
      post_name = 'post_api_v1_posts_created'
      snapshot = JSON.parse(File.read(File.join(ApiSnapshots::DIRECTORY, "#{post_name}.json")))
      response_body = snapshot['body'].merge('post' => snapshot['body']['post'].merge('slug' => 'resp-slug-123456', 'permalink' => '/posts/resp-slug-123456'))
      response = ApiParity::Response.new(snapshot['status'], snapshot['headers'], JSON.generate(response_body))
      inserted = { 'posts' => [ { 'id' => 1, 'slug' => 'db-slug-654321' } ] }

      allow(described_class).to receive(:capture).and_return({ 'posts' => [] }, inserted)
      allow(ApiParityUpstream).to receive(:take_jobs).and_return([], [])
      allow(ApiParityUpstream).to receive(:take_mails).and_return([], [])
      allow(ApiParity).to receive_messages(reset_database!: nil, auth_headers: {}, send_request: response)
      allow(ApiParity).to receive(:with_database_lock).and_yield(:connection)

      out = StringIO.new
      passed = ApiParity.run('http://127.0.0.1:1', [ post_name ], database_url: 'unused', out:)

      expect(passed).to be(false)
      expect(out.string).to include("FAIL #{post_name}: post slug mismatch between response and database")
    end
  end

  it 'CI에서는 기준 파일을 갱신하지 않는다' do
    stub_const('ENV', ENV.to_h.merge('CI' => 'true'))

    Dir.mktmpdir do |directory|
      expect { described_class.verify!({ 'database' => {}, 'jobs' => [], 'mails' => [] }, 'post_api_v1_articles_created', update: true, directory:) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, /disabled in CI/)
      expect(Dir.children(directory)).to be_empty
    end
  end

  it 'HTTP로 재현하는 쓰기 성공 시나리오(요청 method·2xx 기준)와 기준 파일이 정확히 일치하고, 기준 파일마다 요청 파일이 있다' do
    names = ->(directory) { Dir.children(directory).map { |file| File.basename(file, '.json') } }
    request_names = names.call(ApiSnapshots::REQUEST_DIRECTORY)
    effect_names = names.call(described_class::DIRECTORY)
    required = request_names.select { |name| described_class.required?(name) }

    expect(effect_names).to match_array(required)
    expect(effect_names - request_names).to be_empty
  end

  it 'required?는 파일명이 아니라 요청 JSON의 method와 스냅샷 2xx 상태로 판정한다' do
    Dir.mktmpdir do |requests_dir|
      Dir.mktmpdir do |snapshots_dir|
        stub_const('ApiSnapshots::REQUEST_DIRECTORY', requests_dir)
        stub_const('ApiSnapshots::DIRECTORY', snapshots_dir)
        write_case = lambda do |case_name, method:, path:, status:|
          File.write(File.join(requests_dir, "#{case_name}.json"), JSON.generate('method' => method, 'path' => path, 'headers' => {}))
          File.write(File.join(snapshots_dir, "#{case_name}.json"), JSON.generate('status' => status, 'headers' => {}, 'body_kind' => 'json', 'body' => {}))
        end

        write_case.call('get_api_v1_misnamed_write', method: 'POST', path: '/api/v1/posts', status: 201)
        write_case.call('post_api_v1_misnamed_read', method: 'GET', path: '/api/v1/posts', status: 200)
        write_case.call('post_api_v1_misnamed_auth', method: 'POST', path: '/api/v1/auth/login', status: 200)
        write_case.call('patch_api_v1_misnamed_account', method: 'PATCH', path: '/api/v1/account', status: 200)
        write_case.call('post_api_v1_write_error', method: 'POST', path: '/api/v1/posts', status: 422)

        expect(described_class.required?('get_api_v1_misnamed_write')).to be(true)
        expect(described_class.required?('post_api_v1_misnamed_read')).to be(false)
        expect(described_class.required?('post_api_v1_misnamed_auth')).to be(true)
        expect(described_class.required?('patch_api_v1_misnamed_account')).to be(true)
        expect(described_class.required?('post_api_v1_write_error')).to be(false)

        File.write(File.join(requests_dir, 'post_api_v1_broken_snapshot.json'),
                   JSON.generate('method' => 'POST', 'path' => '/api/v1/posts', 'headers' => {}))
        File.write(File.join(snapshots_dir, 'post_api_v1_broken_snapshot.json'), '{"status":201,"body":"broken-secret-value"')
        expect { described_class.required?('post_api_v1_broken_snapshot') }
          .to raise_error(RSpec::Expectations::ExpectationNotMetError) do |error|
            expect(error.message).to eq('invalid snapshot JSON: post_api_v1_broken_snapshot.json')
            expect(error.message).not_to include('broken-secret-value')
          end
      end
    end
  end

  describe '기준 파일 보호와 정규화' do
    let(:name) { 'post_api_v1_articles_created' }

    # 임시 폴더에 기준 파일을 쓰므로 CI의 갱신 금지를 끈다.
    before { stub_const('ENV', ENV.to_h.except('CI', 'GITHUB_ACTIONS')) }

    it '중첩 DB 값·Job 인자·메일 본문/토큰·미마스킹 비밀 열·지원하지 않는 값은 파일 쓰기 전에 원문 없이 거부한다' do
      unsafe_cases = [
        [ { 'database' => { 'articles' => { 'inserted' => [ { 'id' => 1, 'social_post_ids' => { 'webhook_token' => 'nested-db-secret' } } ] } }, 'jobs' => [], 'mails' => [] },
          'unexpected sensitive field in effects', 'nested-db-secret' ],
        [ { 'database' => { 'articles' => { 'inserted' => [ { 'id' => 1, 'social_post_ids' => { 'url' => 'https://hooks.slack.com/services/T1/B2/slack-secret' } } ] } }, 'jobs' => [], 'mails' => [] },
          'unexpected sensitive value in effects', 'slack-secret' ],
        [ { 'database' => { 'users' => { 'inserted' => [ { 'id' => 1, 'token_digest' => 'raw-column-secret' } ] } }, 'jobs' => [], 'mails' => [] },
          'unexpected sensitive field in effects', 'raw-column-secret' ],
        [ { 'database' => { 'users' => { 'inserted' => [ { 'id' => 1, 'reset_password_sent_at' => 'raw-reset-secret' } ] } }, 'jobs' => [], 'mails' => [] },
          'unexpected sensitive field in effects', 'raw-reset-secret' ],
        [ { 'database' => {}, 'jobs' => [ { 'job' => 'NotifyJob', 'queue' => 'default', 'arguments' => [ { 'api_key' => 'job-key-secret' } ], 'scheduled_at' => nil } ], 'mails' => [] },
          'unexpected sensitive field in effects', 'job-key-secret' ],
        [ { 'database' => {}, 'jobs' => [ { 'job' => 'NotifyJob', 'queue' => 'default', 'arguments' => [ 'Bearer job-bearer-secret' ], 'scheduled_at' => nil } ], 'mails' => [] },
          'unexpected sensitive value in effects', 'job-bearer-secret' ],
        [ { 'database' => {}, 'jobs' => [ { 'job' => 'NotifyJob', 'queue' => 'default', 'arguments' => [ :unsupported_sym ], 'scheduled_at' => nil } ], 'mails' => [] },
          'unsupported value in effects', 'unsupported_sym' ],
        [ { 'database' => {}, 'jobs' => [], 'mails' => [ { 'template' => 'confirmation_instructions', 'to' => [ 'a@example.com' ], 'body' => 'https://example.com/?confirmation_token=mail-secret' } ] },
          'invalid mail entry in effects', 'mail-secret' ],
        [ { 'database' => {}, 'jobs' => [], 'mails' => [ { 'template' => 'https://example.com/?token=mail-template-secret', 'to' => [ 'a@example.com' ] } ] },
          'invalid mail entry in effects', 'mail-template-secret' ],
        [ { 'database' => {}, 'jobs' => [], 'mails' => [ { 'template' => 'opaque-template-secret', 'to' => [ 'a@example.com' ] } ] },
          'invalid mail entry in effects', 'opaque-template-secret' ],
        [ { 'database' => {}, 'jobs' => [], 'mails' => [ { 'template' => 'confirmation_instructions', 'to' => [ 'a@example.com', 'real-person@company.test' ] } ] },
          'invalid mail entry in effects', 'real-person' ]
      ]

      unsafe_cases.each do |effects, expected_error, secret|
        Dir.mktmpdir do |directory|
          expect { described_class.verify!(effects, name, update: true, directory:) }
            .to raise_error(RSpec::Expectations::ExpectationNotMetError) do |error|
              expect(error.message).to eq(expected_error)
              expect(error.message).not_to include(secret)
            end
          expect(Dir.children(directory)).to be_empty
        end
      end
    end

    it 'Job·메일 등록 순서와 중첩 객체 키 순서만 다르면 통과하고, 인자·큐·예약 시각·자료형 차이는 범주와 함께 검출한다' do
      job_a = { 'job' => 'AlphaJob', 'queue' => 'default', 'arguments' => [ { 'a' => 1, 'b' => 2 } ], 'scheduled_at' => nil }
      job_b = { 'job' => 'BetaJob', 'queue' => 'mailers', 'arguments' => [ { 'x' => 10, 'y' => 20 } ], 'scheduled_at' => '2026-11-29T03:00:00Z' }
      mail_a = { 'template' => 'confirmation_instructions', 'to' => [ 'a@example.com', 'b@example.com' ] }
      mail_b = { 'template' => 'reset_password_instructions', 'to' => [ 'c@example.com' ] }
      baseline = {
        'database' => { 'articles' => { 'inserted' => [ { 'id' => 1, 'likers_count' => 1 } ] } },
        'jobs' => [ job_a, job_b ],
        'mails' => [ mail_a, mail_b ]
      }

      reordered_job_a = { 'scheduled_at' => nil, 'arguments' => [ { 'b' => 2, 'a' => 1 } ], 'queue' => 'default', 'job' => 'AlphaJob' }
      reordered_job_b = { 'queue' => 'mailers', 'job' => 'BetaJob', 'scheduled_at' => '2026-11-29T03:00:00Z', 'arguments' => [ { 'y' => 20, 'x' => 10 } ] }
      reordered_mail_a = { 'to' => [ 'b@example.com', 'a@example.com' ], 'template' => 'confirmation_instructions' }
      reordered = baseline.merge('jobs' => [ reordered_job_b, reordered_job_a ], 'mails' => [ mail_b, reordered_mail_a ])

      Dir.mktmpdir do |directory|
        described_class.verify!(baseline, name, update: true, directory:)

        expect { described_class.verify!(reordered, name, directory:) }.not_to raise_error

        [
          baseline.merge('jobs' => [ job_a.merge('arguments' => [ { 'a' => 1.0, 'b' => 2 } ]), job_b ]),
          baseline.merge('jobs' => [ job_a.merge('queue' => 'low'), job_b ]),
          baseline.merge('jobs' => [ job_a.merge('scheduled_at' => '2026-11-29T04:00:00Z'), job_b ])
        ].each do |changed|
          expect { described_class.verify!(changed, name, directory:) }
            .to raise_error(RSpec::Expectations::ExpectationNotMetError, "effects mismatch: #{name}.json (differs in: jobs)")
        end

        db_type_changed = baseline.merge('database' => { 'articles' => { 'inserted' => [ { 'id' => 1, 'likers_count' => 1.0 } ] } })
        expect { described_class.verify!(db_type_changed, name, directory:) }
          .to raise_error(RSpec::Expectations::ExpectationNotMetError, "effects mismatch: #{name}.json (differs in: articles)")
      end
    end

    it 'UPDATE_EFFECTS=true는 PARITY_DATABASE_URL이나 시나리오 이름이 없으면 첫 요청 전에 실패한다' do
      bin = Rails.root.join('bin/api-parity').to_s

      [
        [ { 'PARITY_DATABASE_URL' => nil, 'UPDATE_EFFECTS' => 'true' }, [ 'http://127.0.0.1:1', name ] ],
        [ { 'PARITY_DATABASE_URL' => 'postgres://localhost:5432/news_parity_test', 'UPDATE_EFFECTS' => 'true' }, [ 'http://127.0.0.1:1' ] ]
      ].each do |env, args|
        output, status = Open3.capture2e(env, bin, *args)

        expect(status.exitstatus).to eq(2)
        expect(output).to include('UPDATE_EFFECTS=true requires PARITY_DATABASE_URL and scenario names')
      end
    end

    it 'ApiParityUpstream의 /jobs와 /mails는 JSON 객체가 아닌 페이로드를 400으로 거부한다' do
      %w[/jobs /mails].each do |path|
        [ '{broken', '[]', '"raw-secret"' ].each do |body|
          status, = ApiParityUpstream.call('REQUEST_METHOD' => 'POST', 'PATH_INFO' => path, 'rack.input' => StringIO.new(body))
          expect(status).to eq(400)
        end
      end
      expect(ApiParityUpstream.take_jobs).to be_empty
      expect(ApiParityUpstream.take_mails).to be_empty
    end
  end
end
