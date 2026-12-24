-- korean_user가 기사에 이어 jane의 글을 부스트했다.
INSERT INTO posts (id, slug, body, user_id, fedipub_actor_id, post_type, lft, rgt, boosters_count, created_at, updated_at, published_at) VALUES
  (900000030, 'boosted-post', '<p>부스트한 글</p>', 980204181, 221750053, 0, 1, 2, 1, '2026-11-29 03:00:00', '2026-11-29 03:00:00', '2026-11-29 03:00:00');
INSERT INTO boosts (id, actor_id, boostable_type, boostable_id, created_at) VALUES
  (1, 586318487, 'Article', 647214598, '2026-11-29 03:00:00'),
  (2, 586318487, 'Post', 900000030, '2026-11-29 03:01:00');
UPDATE articles SET boosters_count = 1 WHERE id = 647214598;
