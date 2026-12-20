# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 첫 방문은 config, SPA 이동은 두 GA4 스트림의 방문 기록 변경 자동 측정이 맡는다.
class Components::Layout::Analytics < Components::Base
  def view_template
    ga_id = Hosts::GA_ID_FOR_HOST[view_context.request.host.downcase]
    return unless ga_id

    script(async: true, src: "https://www.googletagmanager.com/gtag/js?id=#{ga_id}")
    script do
      raw(<<~JS.html_safe)
        window.dataLayer = window.dataLayer || [];
        function gtag(){dataLayer.push(arguments);}
        gtag('js', new Date());
        gtag('config', '#{ga_id}');
      JS
    end
  end
end
