# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# /api/v1 오류 응답 봉투(#1311). `error` 코드는 항상 싣고, 문장은 서버 로케일로 만든다.
# 모양은 `spec/swagger_helper.rb`의 components(`error`, `validation_failed`)가 계약이다.
module ApiErrorResponses
  extend ActiveSupport::Concern

  private

  #: (ActiveModel::Errors errors) -> void
  def render_validation_failed(errors)
    render json: { error: "validation_failed", messages: errors.full_messages, fields: errors.to_hash },
           status: :unprocessable_content
  end
end
