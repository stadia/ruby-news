-- article_comment의 댓글에 달린 답글.
UPDATE posts SET rgt = 4, children_count = 1 WHERE id = 900000001;
INSERT INTO posts (id, slug, body, user_id, fedipub_actor_id, article_id, post_type, parent_id, depth, lft, rgt, created_at, updated_at, published_at)
VALUES (900000002, 'article-comment-reply', '<p>답글</p>', 980204181, 221750053, 647214598, 2, 900000001, 1, 2, 3, '2026-11-29 03:01:00', '2026-11-29 03:01:00', '2026-11-29 03:01:00');
UPDATE articles SET posts_count = 2 WHERE id = 647214598;
