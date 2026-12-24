-- 원격 사용자 alice가 john과 jane에게 건 대기 중인 팔로우 요청. 원격이 보낸 Follow 활동이 있다.
INSERT INTO fedipub_actors (id, actor_type, username, server, name, federated_url, inbox_url, outbox_url, followers_url, followings_url, profile_url, local, created_at, updated_at) VALUES
  (900000003, 'Person', 'alice', 'remote.example', 'Alice', 'https://remote.example/@alice', 'https://remote.example/users/alice/inbox', 'https://remote.example/users/alice/outbox', 'https://remote.example/users/alice/followers', 'https://remote.example/users/alice/following', 'https://remote.example/@alice', false, '2026-11-29 03:00:00', '2026-11-29 03:00:00');
INSERT INTO fedipub_followings (id, uuid, actor_id, target_actor_id, status, created_at, updated_at) VALUES
  (900000001, '00000000-0000-4000-8000-000000000001', 900000003, 27076042, 0, '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (900000002, '00000000-0000-4000-8000-000000000002', 900000003, 221750053, 0, '2026-11-29 03:00:00', '2026-11-29 03:00:00');
INSERT INTO fedipub_activities (id, uuid, action, actor_id, entity_type, entity_id, created_at, updated_at) VALUES
  (900000001, '00000000-0000-4000-8000-000000000011', 'Follow', 900000003, 'Fedipub::Actor', 27076042, '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (900000002, '00000000-0000-4000-8000-000000000012', 'Follow', 900000003, 'Fedipub::Actor', 221750053, '2026-11-29 03:00:00', '2026-11-29 03:00:00');
