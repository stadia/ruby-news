-- 발행한 블로그와 초안 하나씩. 초안은 사이드바에 나오지 않는다.
INSERT INTO posts (id, slug, title, body, user_id, fedipub_actor_id, post_type, status, lft, rgt, created_at, updated_at, published_at) VALUES
  (900000021, 'lf-published', '발행된 긴 글', '<p>본문</p>', 830138774, 27076042, 1, 1, 1, 2, '2026-11-27 03:00:00', '2026-11-27 03:00:00', '2026-11-27 03:00:00'),
  (900000022, 'lf-draft', '초안', '<p>초안</p>', 830138774, 27076042, 1, 0, 3, 4, '2026-11-29 03:00:00', '2026-11-29 03:00:00', NULL);
