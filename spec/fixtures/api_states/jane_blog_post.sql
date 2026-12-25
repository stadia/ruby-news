-- jane이 발행한 블로그 글. john에게는 남의 글이다.
INSERT INTO posts (id, slug, title, body, user_id, fedipub_actor_id, post_type, status, lft, rgt, created_at, updated_at, published_at) VALUES
  (900000050, 'jane-blog-post', '제인의 긴 글', '<p>본문</p>', 980204181, 221750053, 1, 1, 1, 2, '2026-11-29 03:00:00', '2026-11-29 03:00:00', '2026-11-29 03:00:00');
