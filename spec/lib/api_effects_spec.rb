# typed: false
# frozen_string_literal: true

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

  # 요청 파일을 그대로 보내고 부수 효과를 모은다. 로그인이 남긴 변경은 기준 시점 전이라 빠진다.
  def effects_of(name)
    reset! # 앞 요청의 세션으로 다시 로그인하면 활동이 하나 더 생긴다.
    load_api_state(name)
    request = ApiSnapshots.read_request!(name)
    post api_v1_auth_login_path, params: { user: { email: 'john@example.com', password: 'password' } }, as: :json
    headers = request.fetch('headers').merge('authorization' => response.headers['Authorization'])
    clear_enqueued_jobs
    before = described_class.capture(connection)
    yield if block_given?
    process(request.fetch('method').downcase.to_sym, request.fetch('path'), params: request['body'], headers:)
    jobs = enqueued_jobs.map { |job| ApiEffects.job_entry(job) }
    described_class.diff(before, described_class.capture(connection), jobs)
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
  end

  # 응답은 스냅샷과 같지만 Job을 알리지 않거나 DB를 바꾸지 않는 서버를 흉내 낸다.
  describe 'bin/api-parity' do
    let(:name) { 'post_api_v1_articles_slug_like_created' }
    let(:before) { { 'likes' => [], 'articles' => [ { 'id' => 1, 'likers_count' => 0 } ] } }
    let(:after) { { 'likes' => [ { 'id' => 1 } ], 'articles' => [ { 'id' => 1, 'likers_count' => 1 } ] } }
    let(:job) { { 'job' => 'ArticleThumbnailJob', 'queue' => 'default', 'arguments' => [ 1 ], 'scheduled_at' => nil } }

    def run_parity(captures, jobs)
      Dir.mktmpdir do |directory|
        stub_const('ApiEffects::DIRECTORY', directory)
        File.write(File.join(directory, "#{name}.json"), JSON.generate(described_class.diff(before, after, [ job ])))
        allow(described_class).to receive(:capture).and_return(*captures)
        allow(ApiParityUpstream).to receive(:take_jobs).and_return([ { 'job' => 'LoginJob' } ], jobs)
        snapshot = JSON.parse(File.read(File.join(ApiSnapshots::DIRECTORY, "#{name}.json")))
        response = ApiParity::Response.new(snapshot['status'], snapshot['headers'], JSON.generate(snapshot['body']))
        allow(ApiParity).to receive_messages(reset_database!: nil, auth_headers: {}, send_request: response)
        allow(ApiParity).to receive(:with_database_lock).and_yield(:connection)

        out = StringIO.new
        [ ApiParity.run('http://127.0.0.1:1', [ name ], database_url: 'unused', out:), out.string ]
      end
    end

    it '부수 효과까지 같으면 통과하고 로그인이 등록한 Job은 세지 않는다' do
      expect(run_parity([ before, after ], [ job ])).to eq([ true, "PASS #{name}\n" ])
    end

    it '응답이 같아도 DB 변경이나 Job이 빠지면 실패한다' do
      expect(run_parity([ before, before ], [ job ])).to eq([ false, "FAIL #{name}: effects mismatch: #{name}.json (differs in: articles, likes)\n" ])
      expect(run_parity([ before, after ], [])).to eq([ false, "FAIL #{name}: effects mismatch: #{name}.json (differs in: jobs)\n" ])
    end
  end

  it 'CI에서는 기준 파일을 갱신하지 않는다' do
    stub_const('ENV', ENV.to_h.merge('CI' => 'true'))

    Dir.mktmpdir do |directory|
      expect { described_class.verify!({ 'database' => {}, 'jobs' => [] }, 'post_api_v1_articles_created', update: true, directory:) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, /disabled in CI/)
      expect(Dir.children(directory)).to be_empty
    end
  end

  it '기준 파일마다 요청 파일이 있다' do
    names = ->(directory) { Dir.children(directory).map { |file| File.basename(file, '.json') } }

    expect(names.call(described_class::DIRECTORY) - names.call(ApiSnapshots::REQUEST_DIRECTORY)).to be_empty
  end
end
