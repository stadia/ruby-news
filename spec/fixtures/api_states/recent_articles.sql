-- 홈에 먼저 나오는 최근 기사가 있어 기존 기사가 목록에 남는 상태(HomeRecentArticles와 같은 데이터).
UPDATE articles SET created_at = '2026-11-26 03:00:00';

INSERT INTO articles (slug, title, title_ko, url, origin_url, host, is_related, user_id, published_at, created_at, updated_at)
SELECT 'recent-article-' || i, '최근 글 ' || i, '최근 기사 ' || i, 'https://recent.example/articles/' || i, 'https://recent.example/articles/' || i,
       'recent.example', true, 830138774, t, t, '2026-11-29 03:00:00'
FROM generate_series(0, 19) AS i, LATERAL (SELECT timestamp '2026-11-29 03:00:00' - i * interval '1 minute' AS t) AS times;
