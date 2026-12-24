# typed: false
# frozen_string_literal: true

require 'net/http'
require 'rspec/expectations'
require_relative 'api_snapshots'

# 요청 파일을 base URL에 보내고 응답을 API 스냅샷과 비교한다. Rails를 부팅하지 않는다.
# 비교·민감정보 규칙은 RSpec과 갈라지지 않도록 ApiSnapshots.verify!에 맡긴다.
module ApiParity
  Response = Data.define(:status, :headers, :body)
  NETWORK_ERRORS = [ SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, Net::ProtocolError, Net::HTTPBadResponse ].freeze

  class << self
    def run(base_url, names, out: $stdout)
      names = scenario_names if names.empty?
      results = names.map do |name|
        # env를 비워 UPDATE_SNAPSHOTS가 있어도 기준 파일을 덮어쓰지 않는다.
        ApiSnapshots.verify!(fetch(base_url, ApiSnapshots.read_request!(name)), name, env: {})
        out.puts "PASS #{name}"
        true
      rescue RSpec::Expectations::ExpectationNotMetError => e
        out.puts "FAIL #{name}: #{e.message}"
        false
      end
      results.any? && results.all?
    end

    private

    def scenario_names
      Dir.children(ApiSnapshots::REQUEST_DIRECTORY).filter_map { |file| file.delete_suffix!('.json') }.sort
    end

    def fetch(base_url, request)
      uri = URI.join(base_url, request.fetch('path'))
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https', open_timeout: 5, read_timeout: 30) do |http|
        http.send_request(request.fetch('method'), uri.request_uri, nil, request.fetch('headers'))
      end
      # Set-Cookie는 합치면 쿠키 경계가 사라져 뒤쪽 값을 비밀로 알아보지 못한다.
      headers = response.to_hash.to_h { |key, values| [ key, key == 'set-cookie' ? values : values.join(', ') ] }
      Response.new(status: response.code.to_i, headers:, body: response.body.to_s.dup.force_encoding(Encoding::UTF_8))
    rescue *NETWORK_ERRORS => e
      ApiSnapshots.fail_snapshot!("request failed: #{e.class}")
    end
  end
end
