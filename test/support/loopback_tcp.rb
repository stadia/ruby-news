# typed: false
# frozen_string_literal: true

require "socket"

# Ruby 소켓 계층(TCPSocket·Socket.tcp)에서 루프백 외 연결이 나가기 전에 실패시킨다.
# 막지 않으면 스텁이 빠진 테스트가 실제 외부 주소에 붙으려다 타임아웃(5초)까지 기다린다.
module LoopbackTcp
  ALLOWED_HOSTS = %w[127.0.0.1 localhost ::1].freeze

  module TcpSocketGuard
    def open(host, ...)
      LoopbackTcp.verify_host!(host)
      super
    end

    def new(host, ...)
      LoopbackTcp.verify_host!(host)
      super
    end
  end

  module SocketGuard
    def tcp(host, ...)
      LoopbackTcp.verify_host!(host)
      super
    end
  end

  class << self
    def verify_host!(host)
      normalized = host.to_s.delete_prefix("[").delete_suffix("]")
      raise SocketError, "external connection blocked" unless ALLOWED_HOSTS.include?(normalized)
    end

    def block_external!
      TCPSocket.singleton_class.prepend(TcpSocketGuard)
      Socket.singleton_class.prepend(SocketGuard)
    end
  end
end
