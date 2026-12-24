-- john이 post_thread의 원글을 좋아요·부스트했다.
INSERT INTO likes (actor_id, likeable_type, likeable_id, created_at) VALUES (27076042, 'Post', 900000010, '2026-11-29 03:00:00');
INSERT INTO boosts (actor_id, boostable_type, boostable_id, created_at) VALUES (27076042, 'Post', 900000010, '2026-11-29 03:00:00');
UPDATE posts SET likers_count = 1, boosters_count = 1 WHERE id = 900000010;
