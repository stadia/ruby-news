# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# `config.exceptions_app`(#1314). 컨트롤러의 rescue_from 밖으로 나간 /api 오류(잘못된 JSON 본문, CSRF 거부,
# 없는 경로, 처리되지 않은 예외)를 API 오류 봉투 `{ "error": 코드 }`로 내린다(`ApiErrorResponses`, `spec/swagger_helper.rb`).
# Rails 기본(PublicExceptions)은 `error`에 "Not Found" 같은 문장을 담고, Accept 없는 요청에는 HTML을 내린다.
# /api 밖 경로는 기본 오류 화면(public/*.html)을 그대로 쓴다. 예외 보고는 이 앞의 미들웨어가 맡는다.
module ApiExceptions
  # 상태만으로는 가를 수 없는 코드.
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
      [ status, { "content-type" => "application/json; charset=utf-8" }, [ body ] ]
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
