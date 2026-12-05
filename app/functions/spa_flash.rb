# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA 셸이 meta[name="spa-flash"]로 넘기는 flash 목록. 배열 메시지는 Components::Flash와 같이 ", "로 잇는다.
module SpaFlash
  class << self
    #: (ActionDispatch::Flash::FlashHash flash) -> Array[Hash[Symbol, String]]
    def messages(flash)
      flash.filter_map do |type, message|
        text = message.is_a?(Array) ? message.join(", ") : message.to_s
        { type: type.to_s, message: text } if text.present?
      end
    end
  end
end
