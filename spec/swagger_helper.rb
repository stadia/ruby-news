# frozen_string_literal: true

require 'rails_helper'

RSpec.configure do |config|
  # Specify a root folder where Swagger JSON files are generated
  config.openapi_root = Rails.root.join('swagger').to_s

  config.openapi_specs = {
    'v1/swagger.yaml' => {
      openapi: '3.0.1',
      info: {
        title: 'RubyNews API',
        version: 'v1',
        description: <<~DESC
          RubyNews API provides access to curated tech news articles.

          ## Authentication
          - **cookie_auth**: 같은 출처 SPA는 HttpOnly 세션 쿠키로 인증한다. 토큰을 다루지 않는다.
            `GET /api/v1/account`가 401이면 로그인 화면으로 보낸다.
            쿠키 인증으로 보내는 쓰기 요청(POST·DELETE)은 본문이 없어도 `Content-Type: application/json` 헤더를 보낸다.
            그렇지 않으면 CSRF 검사로 거부된다(422).
          - **bearer_auth**: 그 밖의 클라이언트는 OAuth·이메일 로그인 후 받은 JWT를
            `Authorization: Bearer <access_token>` 헤더로 보낸다.

          ## 오류 응답
          컨트롤러가 내리는 오류는 한 봉투를 쓴다(`components.schemas`의 `error`·`validation_failed`·`rate_limited`).
          - `error`: 항상 있는 기계 판독 코드(snake_case). 클라이언트는 이 값으로 분기한다.
          - `message`: 서버 로케일 안내 문장(있을 때만). 429 `rate_limited`는 항상 싣는다.
          - `messages`·`fields`: 422 `validation_failed`의 전체 검증 문장과 속성별 문장(속성 이름 없이).
          클라이언트는 문장이 있으면 그대로 보이고, 없으면 `error` 코드로 자기 문구를 고른다.
          컨트롤러의 rescue_from 밖에서 끝나는 `/api` 오류도 같은 봉투로 `error`만 싣는다(운영 기준, Accept와 무관하게 JSON).
          잘못된 JSON 본문은 400 `invalid_json`, 쿠키 쓰기 요청의 CSRF 거부는 422 `invalid_authenticity_token`,
          없는 경로는 404 `not_found`, 처리되지 않은 서버 오류는 500 `internal_error`이다.
          그 밖의 상태는 Rack 상태 이름(snake_case)이다. 예: 400 `bad_request`, 405 `method_not_allowed`.
        DESC
      },
      components: {
        # 모든 오류 응답의 봉투(#1311). `error`는 항상 있는 기계 판독 코드이고, 문장은 서버 로케일로 만든다.
        # 클라이언트는 문장이 있으면 그대로 보이고, 없으면 `error` 코드로 자기 문구를 고른다.
        schemas: {
          error: {
            type: :object,
            properties: {
              error: { type: :string, description: '기계 판독 코드(snake_case)' },
              message: { type: :string, description: '서버 로케일 안내 문장(있을 때만)' }
            },
            required: %w[error]
          },
          validation_failed: {
            type: :object,
            properties: {
              error: { type: :string, enum: %w[validation_failed] },
              messages: { type: :array, items: { type: :string }, description: '모든 검증 문장(서버 로케일)' },
              fields: {
                type: :object,
                additionalProperties: { type: :array, items: { type: :string } },
                description: '속성별 검증 문장(속성 이름 없이)'
              }
            },
            required: %w[error messages fields]
          },
          rate_limited: {
            type: :object,
            properties: {
              error: { type: :string, enum: %w[rate_limited] },
              message: { type: :string, description: '서버 로케일 안내 문장' }
            },
            required: %w[error message]
          }
        },
        securitySchemes: {
          bearer_auth: {
            type: :http,
            scheme: :bearer,
            bearerFormat: 'JWT'
          },
          cookie_auth: {
            type: :apiKey,
            in: :cookie,
            name: '_ruby_news_session',
            description: '같은 출처 SPA용 HttpOnly 세션 쿠키(Devise). SPA는 토큰을 다루지 않는다.'
          }
        }
      },
      security: [
        { bearer_auth: [] }
      ],
      paths: {},
      servers: [
        {
          url: 'http://localhost:3000',
          description: 'Development server'
        },
        {
          url: 'https://ruby-news.dev',
          description: 'Production server'
        }
      ]
    }
  }

  config.openapi_format = :yaml
end
