-- john과 jane이 서로 팔로우한다.
INSERT INTO fedipub_followings (id, uuid, actor_id, target_actor_id, status, created_at, updated_at) VALUES
  (900000003, '00000000-0000-4000-8000-000000000003', 221750053, 27076042, 1, '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (900000004, '00000000-0000-4000-8000-000000000004', 27076042, 221750053, 1, '2026-11-29 03:00:00', '2026-11-29 03:00:00');
-- john이 팔로우할 때 보낸 활동. 있어야 언팔로우할 때 Undo가 나간다.
INSERT INTO fedipub_activities (id, uuid, action, actor_id, entity_type, entity_id, "to", cc, created_at, updated_at) VALUES
  (900000025, '00000000-0000-4000-8000-000000000025', 'Follow', 27076042, 'Fedipub::Actor', 221750053, E'---\n- http://localhost/federation/actors/00000000-0000-4000-8000-000000000103\n', NULL, '2026-11-29 03:00:00', '2026-11-29 03:00:00');
