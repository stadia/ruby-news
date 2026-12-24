-- john이 기사에 이어 jane의 글을 좋아했다.
INSERT INTO posts (id, slug, body, user_id, fedipub_actor_id, post_type, lft, rgt, likers_count, created_at, updated_at, published_at) VALUES
  (900000031, 'liked-post', '<p>좋아한 글</p>', 980204181, 221750053, 0, 1, 2, 1, '2026-11-29 03:00:00', '2026-11-29 03:00:00', '2026-11-29 03:00:00');
INSERT INTO likes (id, actor_id, likeable_type, likeable_id, created_at) VALUES
  (1, 27076042, 'Article', 647214598, '2026-11-29 03:00:00'),
  (2, 27076042, 'Post', 900000031, '2026-11-29 03:01:00');
UPDATE articles SET likers_count = 1 WHERE id = 647214598;
