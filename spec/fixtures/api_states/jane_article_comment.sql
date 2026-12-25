-- jane의 루트 댓글. john이 답글을 달거나 남의 댓글로서 지우려 한다.
INSERT INTO posts (id, slug, body, user_id, fedipub_actor_id, article_id, post_type, lft, rgt, created_at, updated_at, published_at)
VALUES (900000040, 'jane-article-comment', '<p>제인 댓글</p>', 980204181, 221750053, 647214598, 2, 1, 2, '2026-11-29 03:00:00', '2026-11-29 03:00:00', '2026-11-29 03:00:00');
UPDATE articles SET posts_count = 1 WHERE id = 647214598;
