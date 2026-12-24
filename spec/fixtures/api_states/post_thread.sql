-- 짧은 글과 답글 넷. 동률 두 답글은 id 순서(900000012 < 900000013)와 nested-set 순서(lft 6 > 4)를 반대로 둬 created_at, id 타이브레이커를 검증한다.
INSERT INTO fedipub_actors (id, actor_type, username, server, name, federated_url, inbox_url, outbox_url, local, created_at, updated_at) VALUES
  (900000001, 'Person', 'remote_writer', 'remote.example', '원격 작성자', 'https://remote.example/users/remote_writer', 'https://remote.example/inbox', 'https://remote.example/outbox', false, '2026-11-29 03:00:00', '2026-11-29 03:00:00');
INSERT INTO posts (id, slug, body, user_id, fedipub_actor_id, federated_url, post_type, parent_id, depth, children_count, lft, rgt, created_at, updated_at, published_at) VALUES
  (900000010, 'thread-root', '<p>원글</p>', 830138774, 27076042, NULL, 0, NULL, 0, 4, 1, 10, '2026-11-29 03:00:00', '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (900000011, 'thread-later', '<p>늦은 답글</p>', 980204181, 221750053, NULL, 0, 900000010, 1, 0, 2, 3, '2026-11-29 03:01:00', '2026-11-29 03:01:00', '2026-11-29 03:01:00'),
  (900000012, 'thread-same-time-first', '<p>동률 첫 답글</p>', 980204181, 221750053, NULL, 0, 900000010, 1, 0, 6, 7, '2026-11-29 03:00:30', '2026-11-29 03:00:30', '2026-11-29 03:00:30'),
  (900000013, 'thread-same-time-second', '<p>동률 둘째 답글</p>', 980204181, 221750053, NULL, 0, 900000010, 1, 0, 4, 5, '2026-11-29 03:00:30', '2026-11-29 03:00:30', '2026-11-29 03:00:30'),
  (900000014, 'thread-remote', '<p>원격 답글</p>', NULL, 900000001, 'https://remote.example/notes/1', 0, 900000010, 1, 0, 8, 9, '2026-11-29 03:00:10', '2026-11-29 03:00:10', '2026-11-29 03:00:10');
