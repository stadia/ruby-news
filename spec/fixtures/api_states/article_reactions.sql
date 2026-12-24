INSERT INTO likes (actor_id, likeable_type, likeable_id, created_at) VALUES (27076042, 'Article', 647214598, '2026-11-29 03:00:00');
INSERT INTO boosts (actor_id, boostable_type, boostable_id, created_at) VALUES (27076042, 'Article', 647214598, '2026-11-29 03:00:00');
UPDATE articles SET likers_count = 1, boosters_count = 1 WHERE id = 647214598;
