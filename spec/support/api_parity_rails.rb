# typed: false
# frozen_string_literal: true

require 'socket'
require 'net/http'
require_relative 'api_effects'
require_relative 'api_parity_upstream'

# 스냅샷과 같은 조건의 Rails 서버. 다른 구현도 여기와 같은 조건을 자기 방식으로 맞춘다.
module ApiParityRails
  NOW = '2026-11-29T12:00:00+09:00'
  ALLOWED_HOSTS = %w[127.0.0.1 localhost ::1].freeze

  # 외부 페이지 요청만 가짜 서버로 돌리고 URL 검사는 그대로 둔다.
  module UpstreamFetch
    def fetch(url, _ip)
      Faraday.get("#{ApiParityUpstream::URL}/external", { url: })
    end

    def resolve(_host)
      [ '93.184.216.34' ]
    end
  end

  # Job을 실행하지 않고 비교 도구에 알린다. 알리지 못하면 요청이 실패해 누락을 숨기지 않는다.
  class ReportingQueueAdapter
    def enqueue(job)
      body = JSON.generate(ApiEffects.job_entry(job.serialize))
      Net::HTTP.post(URI("#{ApiParityUpstream::URL}/jobs"), body, 'content-type' => 'application/json').value
    end

    def enqueue_at(job, _timestamp) = enqueue(job)
  end

  # Ruby 소켓 계층(TCPSocket·Socket.tcp)에서 루프백 외 연결이 나가기 전에 실패시킨다.
  module LoopbackTcpSocket
    def open(host, ...)
      ApiParityRails.verify_loopback_host!(host)
      super
    end

    def new(host, ...)
      ApiParityRails.verify_loopback_host!(host)
      super
    end
  end

  module LoopbackSocket
    def tcp(host, ...)
      ApiParityRails.verify_loopback_host!(host)
      super
    end
  end

  class << self
    def verify_loopback_host!(host)
      normalized = host.to_s.delete_prefix('[').delete_suffix(']')
      return if ALLOWED_HOSTS.include?(normalized)

      raise SocketError, 'external connection blocked'
    end

    def block_external_tcp!
      TCPSocket.singleton_class.prepend(LoopbackTcpSocket) unless TCPSocket.singleton_class.ancestors.include?(LoopbackTcpSocket)
      Socket.singleton_class.prepend(LoopbackSocket) unless Socket.singleton_class.ancestors.include?(LoopbackSocket)
    end

    def serve
      require 'active_support/testing/time_helpers'
      extend ActiveSupport::Testing::TimeHelpers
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
      block_external_tcp!
      travel_to(Time.zone.parse(NOW))
      # 운영처럼 오류를 JSON 봉투로 그리고 CSRF를 검사한다. Job은 등록 사실만 알리고 실행하지 않는다.
      Rails.application.env_config.merge!('action_dispatch.show_exceptions' => :all, 'action_dispatch.show_detailed_exceptions' => false)
      ActionController::Base.allow_forgery_protection = true
      ActiveJob::Base.queue_adapter = ReportingQueueAdapter.new
      install_mail_reporter!
      RubyLLM.configure do |config|
        config.gemini_api_base = "#{ApiParityUpstream::URL}/gemini"
        config.gemini_api_key = 'parity'
      end
      # test 환경은 후보를 10개로 줄여 2페이지가 생기지 않는다. 운영 값을 쓴다.
      pool = Rails.application.config_for(:hybrid_search, env: 'production').fetch(:candidate_pool)
      Articles::HybridSearch.send(:remove_const, :CANDIDATE_POOL)
      Articles::HybridSearch.const_set(:CANDIDATE_POOL, pool)
      SafeHttp.singleton_class.prepend(UpstreamFetch)
    end

    # 메일 본문·토큰·링크 원문은 보내지 않고 종류와 받는 사람만 비교 도구에 알린다.
    def install_mail_reporter!
      return if @mail_reporter_installed

      @mail_reporter_installed = true
      ActionMailer::Base.after_deliver do
        next unless message.perform_deliveries

        body = JSON.generate(ApiEffects.mail_entry(template: action_name, to: message.to))
        Net::HTTP.post(URI("#{ApiParityUpstream::URL}/mails"), body, 'content-type' => 'application/json').value
      end
    end
  end
end
