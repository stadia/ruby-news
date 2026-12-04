# frozen_string_literal: true

# 기사 목록 API(/api/v1/articles)는 홈에 먼저 나오는 최근 관련 기사(24시간 안의 글, 9개가 안 되면
# 최근 9개)를 뺀다(Articles::Query.excluded_related_article_ids). 픽스처 기사는 그보다 적어 전부
# 빠지므로, 픽스처를 오래된 글로 돌리고 홈 자리를 채울 더 최근 관련 기사를 따로 만든다.
module HomeRecentArticles
  HOST = 'recent.example'

  def fill_home_with_recent_articles(count: 10)
    Article.update_all(created_at: 3.days.ago)
    now = Time.current
    user_id = User.first.id
    Article.insert_all!(Array.new(count) do |i|
      url = "https://#{HOST}/articles/#{i}"
      { title: "최근 글 #{i}", title_ko: "최근 기사 #{i}", url:, origin_url: url, host: HOST,
        slug: "recent-article-#{i}", published_at: now - i.minutes, is_related: true,
        user_id:, created_at: now - i.minutes, updated_at: now }
    end)
  end
end
