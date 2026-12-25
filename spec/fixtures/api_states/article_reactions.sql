INSERT INTO likes (actor_id, likeable_type, likeable_id, created_at) VALUES (27076042, 'Article', 647214598, '2026-11-29 03:00:00');
INSERT INTO boosts (actor_id, boostable_type, boostable_id, created_at) VALUES (27076042, 'Article', 647214598, '2026-11-29 03:00:00');
UPDATE articles SET likers_count = 1, boosters_count = 1 WHERE id = 647214598;
UPDATE fedipub_actors SET likees_count = 1, boostees_count = 1 WHERE id = 27076042;
-- 누를 때 보낸 활동. 있어야 취소할 때 Undo가 나간다.
INSERT INTO fedipub_activities (id, uuid, action, actor_id, entity_type, entity_id, "to", cc, created_at, updated_at) VALUES
  (900000021, '00000000-0000-4000-8000-000000000021', 'Like', 27076042, 'Article', 647214598, E'---\n- https://www.w3.org/ns/activitystreams#Public\n', E'---\n- http://localhost/federation/actors/00000000-0000-4000-8000-000000000101/followers\n', '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (900000022, '00000000-0000-4000-8000-000000000022', 'Announce', 27076042, 'Article', 647214598, E'---\n- https://www.w3.org/ns/activitystreams#Public\n', E'---\n- http://localhost/federation/actors/00000000-0000-4000-8000-000000000101/followers\n', '2026-11-29 03:00:00', '2026-11-29 03:00:00');
