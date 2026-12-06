# typed: false
# frozen_string_literal: true
# rbs_inline: enabled

require "active_support/core_ext/integer/time"

# public_file_server.headers는 값을 문자열로 그대로 붙여(Rack::Files) 경로별 값을 줄 수 없다.
# 그래서 내용이 바뀌면 URL도 바뀌는 해시 파일만 여기서 1년 immutable로 덮어쓴다.
# 성공 응답(200, 206, 304)만 바꾼다: 배포 중 다른 파드로 간 요청의 404를 CDN이 오래 붙잡지 않게 한다.
class StaticCacheControl
  SHORT = "public, max-age=#{1.minute.to_i}, stale-while-revalidate=#{5.minutes.to_i}".freeze
  IMMUTABLE = "public, immutable, max-age=#{1.year.to_i}".freeze
  # Rails assets(propshaft 다이제스트)와 trunk 해시 산출물(`이름-16자리hex[_bg].js|wasm|css`).
  HASHED = %r{\A/(?:assets/|spa-assets/[\w-]+-[0-9a-f]{16}(?:_bg)?\.(?:js|wasm|css)\z)}
  CACHEABLE_STATUSES = [ 200, 206, 304 ].freeze

  def initialize(app)
    @app = app
  end

  def call(env)
    status, headers, body = @app.call(env)
    if CACHEABLE_STATUSES.include?(status) && env["PATH_INFO"].to_s.match?(HASHED)
      headers["cache-control"] = IMMUTABLE
    end
    [ status, headers, body ]
  end
end
