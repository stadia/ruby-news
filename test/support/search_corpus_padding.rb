# frozen_string_literal: true

# 일부 일치 자격은 IDF(ln(N/df))와 최소 정보량 ln(5)로 정한다(#1369). 공개 기사가 몇 건뿐인 픽스처에서는
# df=1인 단어도 ln(5)에 못 미치므로, 일부 일치를 검증하는 테스트는 검색 문서가 없는 공개 기사로 N을 채운다.
module SearchCorpusPadding
  def pad_search_corpus(count = 20)
    now = Time.current
    Article.insert_all!(Array.new(count) do |i|
      url = "https://padding.example/#{SecureRandom.hex(6)}-#{i}"
      { title: "Padding #{i}", title_ko: "채움 #{i}", slug: "padding-#{SecureRandom.hex(6)}", url:, origin_url: url,
        published_at: now - 1.year, created_at: now - 1.year, updated_at: now }
    end)
  end
end
