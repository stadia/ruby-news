-- 확정 태그 셋(사용 수 순)과 미확정 태그 하나. ruby-3-4-features에만 ruby·performance를 단다.
INSERT INTO tags (id, name, is_confirmed, taggings_count, created_at, updated_at) VALUES
  (727706501, 'ruby', true, 5, '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (349270711, 'rails', true, 3, '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (794167985, 'performance', true, 2, '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (334185291, 'new-features', false, 1, '2026-11-29 03:00:00', '2026-11-29 03:00:00');
INSERT INTO taggings (id, tag_id, taggable_type, taggable_id, context, created_at) VALUES
  (1, 727706501, 'Article', 647214598, 'tags', '2026-11-29 03:00:00'),
  (2, 794167985, 'Article', 647214598, 'tags', '2026-11-29 03:00:00');
