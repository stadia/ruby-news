# typed: false
# frozen_string_literal: true

require 'active_support/testing/time_helpers'
require_relative 'api_parity_upstream'

# 스냅샷과 같은 조건의 Rails 서버. 다른 구현도 여기와 같은 조건을 자기 방식으로 맞춘다.
module ApiParityRails
  extend ActiveSupport::Testing::TimeHelpers

  NOW = '2026-11-29T12:00:00+09:00'

  # 외부 페이지 요청만 가짜 서버로 돌리고 URL 검사는 그대로 둔다.
  module UpstreamFetch
    def fetch(url, _ip)
      Faraday.get("#{ApiParityUpstream::URL}/external", { url: })
    end

    def resolve(_host)
      [ '93.184.216.34' ]
    end
  end

  # 위에서 돌리지 못한 외부 요청이 있으면 나가기 전에 실패시킨다.
  module LoopbackOnly
    def open(host, ...)
      raise SocketError, "external connection blocked: #{host}" unless %w[127.0.0.1 localhost ::1].include?(host)

      super
    end
  end

  class << self
    def serve
      prepare
      server = Puma::Server.new(Rails.application, nil, log_writer: Puma::LogWriter.null)
      server.add_tcp_listener('127.0.0.1', 0)
      server.run
      yield "http://127.0.0.1:#{server.connected_ports.first}"
    ensure
      server&.stop(true)
    end

    private

    def prepare
      travel_to(Time.zone.parse(NOW))
      # 운영처럼 오류를 JSON 봉투로 그리고 CSRF를 검사한다. Job은 등록만 하고 실행하지 않는다.
      Rails.application.env_config.merge!('action_dispatch.show_exceptions' => :all, 'action_dispatch.show_detailed_exceptions' => false)
      ActionController::Base.allow_forgery_protection = true
      ActiveJob::Base.queue_adapter = :test
      RubyLLM.configure do |config|
        config.gemini_api_base = "#{ApiParityUpstream::URL}/gemini"
        config.gemini_api_key = 'parity'
      end
      # test 환경은 후보를 10개로 줄여 2페이지가 생기지 않는다. 운영 값을 쓴다.
      pool = Rails.application.config_for(:hybrid_search, env: 'production').fetch(:candidate_pool)
      Articles::HybridSearch.send(:remove_const, :CANDIDATE_POOL)
      Articles::HybridSearch.const_set(:CANDIDATE_POOL, pool)
      SafeHttp.singleton_class.prepend(UpstreamFetch)
      TCPSocket.singleton_class.prepend(LoopbackOnly)
    end
  end
end
