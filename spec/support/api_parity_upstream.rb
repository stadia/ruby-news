# typed: false
# frozen_string_literal: true

require 'json'
require 'puma'
require 'rack'

# 비교 대상 서버가 실제 외부 서비스 대신 부르고, 등록한 Job을 알리는 로컬 서버. 모르는 요청은 502로 답한다.
module ApiParityUpstream
  PORT = Integer(ENV.fetch('PARITY_UPSTREAM_PORT', 3944))
  URL = "http://127.0.0.1:#{PORT}".freeze
  # 모든 검색어가 같은 벡터를 받는다. 순위는 api_states의 기사 embedding으로 정한다.
  QUERY_VECTOR = [ 1.0, *Array.new(3071, 0.0) ].freeze
  PAGES = { 'https://example.com/new-article' => '<html><title>Snapshot article</title></html>' }.freeze

  class << self
    # 마지막으로 부른 뒤 서버가 알린 Job. 부르면 비운다.
    def take_jobs
      Array.new(jobs.size) { jobs.pop }
    end

    def serve
      server = Puma::Server.new(method(:call), nil, log_writer: Puma::LogWriter.null)
      server.add_tcp_listener('127.0.0.1', PORT)
      server.run
      yield
    ensure
      server&.stop(true)
    end

    def call(env)
      request = Rack::Request.new(env)
      page = PAGES[request.params['url']] if request.path == '/external'
      if page
        [ 200, { 'content-type' => 'text/html; charset=utf-8' }, [ page ] ]
      elsif request.post? && request.path == '/jobs'
        payload = parse_job_payload(request.body.read)
        return [ 400, { 'content-type' => 'text/plain' }, [ 'invalid job payload' ] ] unless payload

        jobs << payload
        [ 204, {}, [] ]
      elsif request.post? && request.path.match?(%r{\A/gemini/models/[^/]+:batchEmbedContents\z})
        [ 200, { 'content-type' => 'application/json' }, [ JSON.generate(embeddings: [ { values: QUERY_VECTOR } ]) ] ]
      else
        [ 502, { 'content-type' => 'text/plain' }, [ 'unexpected upstream request' ] ]
      end
    end

    private

    def jobs = @jobs ||= Queue.new

    def parse_job_payload(body)
      parsed = JSON.parse(body)
      parsed if parsed.is_a?(Hash)
    rescue JSON::ParserError
      nil
    end
  end
end
