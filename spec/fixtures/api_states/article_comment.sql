INSERT INTO posts (id, slug, body, user_id, fedipub_actor_id, article_id, post_type, lft, rgt, created_at, updated_at, published_at)
VALUES (900000001, 'article-comment', '<p>댓글</p>', 830138774, 27076042, 647214598, 2, 1, 2, '2026-11-29 03:00:00', '2026-11-29 03:00:00', '2026-11-29 03:00:00');
UPDATE articles SET posts_count = 1 WHERE id = 647214598;
