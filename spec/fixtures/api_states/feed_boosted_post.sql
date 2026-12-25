-- john의 글과, 팔로우하지 않은 원격 사용자의 글 중 john이 부스트해 피드에 오른 글.
INSERT INTO fedipub_actors (id, actor_type, username, server, name, federated_url, inbox_url, outbox_url, profile_url, local, created_at, updated_at) VALUES
  (900000002, 'Person', 'stranger', 'remote.example', 'Stranger', 'https://remote.example/users/stranger', 'https://remote.example/users/stranger/inbox', 'https://remote.example/users/stranger/outbox', 'https://remote.example/@stranger', false, '2026-11-29 03:00:00', '2026-11-29 03:00:00');
INSERT INTO posts (id, slug, body, user_id, fedipub_actor_id, federated_url, post_type, lft, rgt, boosters_count, created_at, updated_at, published_at) VALUES
  (900000080, 'feed-boosted', 'boosted', NULL, 900000002, 'https://remote.example/notes/boosted', 0, 1, 2, 1, '2026-11-29 02:00:00', '2026-11-29 02:00:00', '2026-11-29 02:00:00'),
  (900000081, 'feed-own', 'own', 830138774, 27076042, NULL, 0, 3, 4, 0, '2026-11-29 03:00:00', '2026-11-29 03:00:00', '2026-11-29 03:00:00');
INSERT INTO boosts (actor_id, boostable_type, boostable_id, created_at) VALUES (27076042, 'Post', 900000080, '2026-11-29 03:00:00');
