# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# Rails와 SPA 셸이 같은 요청 호스트의 Google 태그로 첫 방문을 기록한다.
class Components::Layout::Analytics < Components::Base
  def view_template
    ga_id = Hosts::GA_ID_FOR_HOST.fetch(view_context.request.host, Hosts::DEFAULT_GA_ID)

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
