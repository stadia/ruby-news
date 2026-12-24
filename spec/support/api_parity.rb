# typed: false
# frozen_string_literal: true

require 'net/http'
require 'rspec/expectations'
require_relative 'api_snapshots'

# 요청 파일을 base URL에 보내고 응답을 API 스냅샷과 비교한다. Rails를 부팅하지 않는다.
# 비교·민감정보 규칙은 RSpec과 갈라지지 않도록 ApiSnapshots.verify!에 맡긴다.
module ApiParity
  Response = Data.define(:status, :headers, :body)
  NETWORK_ERRORS = [
    SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError,
    Net::ProtocolError, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError
  ].freeze

  class << self
    def parse_base_url(url)
      return nil unless url.is_a?(String) && url.match?(%r{\Ahttps?://[^/\s]+/?\z})

      uri = URI.parse(url)
      return nil unless uri.is_a?(URI::HTTP) && uri.host && !uri.host.empty? && uri.userinfo.nil?
      return nil unless (uri.path.empty? || uri.path == '/') && uri.query.nil? && uri.fragment.nil?
      return nil unless uri.port.is_a?(Integer) && uri.port.between?(1, 65_535)

      uri
    rescue URI::InvalidURIError
      nil
    end

    def run(base_url, names, out: $stdout)
      base_uri = parse_base_url(base_url)
      unless base_uri
        out.puts 'FAIL: invalid base URL'
        return false
      end

      names = scenario_names if names.empty?
      results = names.map do |name|
        label = ApiSnapshots.valid_name?(name) ? name : '<invalid>'
        # env를 비워 UPDATE_SNAPSHOTS가 있어도 기준 파일을 덮어쓰지 않는다.
        ApiSnapshots.verify!(fetch(base_uri, ApiSnapshots.read_request!(name)), name, env: {})
        out.puts "PASS #{label}"
        true
      rescue RSpec::Expectations::ExpectationNotMetError => e
        out.puts "FAIL #{label}: #{e.message}"
        false
      end
      results.any? && results.all?
    end

    private

    def scenario_names
      Dir.children(ApiSnapshots::REQUEST_DIRECTORY).filter_map { |file| file.delete_suffix!('.json') }.sort
    end

    def resolve_uri(base_uri, path)
      uri = URI.join(base_uri, path)
      same_origin = uri.scheme == base_uri.scheme && uri.host == base_uri.host && uri.port == base_uri.port
      ApiSnapshots.fail_snapshot!('request origin mismatch') unless same_origin && uri.path.start_with?('/api/v1/')
      uri
    rescue URI::InvalidURIError
      ApiSnapshots.fail_snapshot!('invalid request path')
    end

    def fetch(base_uri, request)
      uri = resolve_uri(base_uri, request.fetch('path'))
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https', open_timeout: 5, read_timeout: 30) do |http|
        http.send_request(request.fetch('method'), uri.request_uri, nil, request.fetch('headers'))
      end
      # Set-Cookie는 합치면 쿠키 경계가 사라져 뒤쪽 값을 비밀로 알아보지 못한다.
      headers = response.to_hash.to_h { |key, values| [ key, key == 'set-cookie' ? values : values.join(', ') ] }
      Response.new(status: response.code.to_i, headers:, body: response.body.to_s.dup.force_encoding(Encoding::UTF_8))
    rescue *NETWORK_ERRORS, ArgumentError => e
      ApiSnapshots.fail_snapshot!("request failed: #{e.class}")
    end
  end
end
