# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# `config.exceptions_app`(#1314). 컨트롤러의 rescue_from 밖으로 나간 /api 오류(잘못된 JSON 본문, CSRF 거부,
# 없는 경로, 처리되지 않은 예외)를 API 오류 봉투 `{ "error": 코드 }`로 내린다(`ApiErrorResponses`, `spec/swagger_helper.rb`).
# Rails 기본(PublicExceptions)은 `error`에 "Not Found" 같은 문장을 담고, Accept 없는 요청에는 HTML을 내린다.
# /api 밖 경로는 기본 PublicExceptions를 그대로 쓴다. 예외 보고는 이 앞의 미들웨어(Executor)가 맡는다.
# Rack env를 다루는 어댑터라 app/functions가 아니라 lib/에 둔다(docs/architecture-layers.md).
# 개발 환경은 consider_all_requests_local이라 DebugExceptions가 먼저 그려 이 봉투가 나오지 않는다.
module ApiExceptions
  # 상태만으로는 가를 수 없는 코드. 그 밖의 상태는 500이 `internal_error`, 나머지는 Rack 상태 이름이다
  # (400 `bad_request`, 405 `method_not_allowed` 등). Rack을 올리면 이름이 바뀔 수 있다(3.1의 422처럼).
  CODES = {
    "ActionDispatch::Http::Parameters::ParseError" => "invalid_json",
    "ActionController::InvalidAuthenticityToken" => "invalid_authenticity_token"
  }.freeze

  class << self
    #: (Hash[String, untyped] env) -> [Integer, Hash[String, String], Array[String]]
    def respond(env)
      return public_exceptions.call(env) unless api_path?(env["action_dispatch.original_path"].to_s)

      # ShowExceptions가 PATH_INFO를 "/<상태>"로 바꿔 넘긴다.
      status = env["PATH_INFO"].to_s.delete_prefix("/").to_i
      body = JSON.generate(error: error_code(env["action_dispatch.exception"], status))
      headers = { "content-type" => "application/json; charset=utf-8", "content-length" => body.bytesize.to_s }
      # Rack::Head는 ShowExceptions 안쪽이라 이 응답의 본문을 지우지 않는다(PublicExceptions와 같게).
      [ status, headers, env["action_dispatch.original_request_method"] == "HEAD" ? [] : [ body ] ]
    end

    #: (Exception? exception, Integer status) -> String
    def error_code(exception, status)
      CODES.fetch(exception.class.name) do
        status == 500 ? "internal_error" : Rack::Utils::SYMBOL_TO_STATUS_CODE.key(status)&.to_s || "error"
      end
    end

    private

    #: (String path) -> bool
    def api_path?(path)
      path == "/api" || path.start_with?("/api/")
    end

    #: () -> ActionDispatch::PublicExceptions
    def public_exceptions
      @public_exceptions ||= ActionDispatch::PublicExceptions.new(Rails.public_path)
    end
  end
end
