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
        DESC
      },
      components: {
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
