-- 모든 시나리오의 공통 상태. test/fixtures의 필요한 행을 시나리오 시각(2026-11-29 12:00 +09:00)에 맞춰 고정했다.
-- 시각 컬럼은 UTC다. 비밀번호는 fixture의 'password'이며 실제 계정과 무관하다.
INSERT INTO users (id, email, encrypted_password, name, username, roles, created_at, updated_at, confirmed_at) VALUES
  (830138774, 'john@example.com', '$2a$12$fLpEoTu5H4mja1tgMhAWx.xEoSS91Es4o3Tfz31HOx34HqKNObTf6', '존 도', 'john', '{user,editor,bot}', '2026-11-29 03:00:00', '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (929809110, 'korean@example.com', '$2a$12$fLpEoTu5H4mja1tgMhAWx.xEoSS91Es4o3Tfz31HOx34HqKNObTf6', '김철수', 'korean_user', '{user}', '2026-11-29 03:00:00', '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (980204181, 'jane@example.com', '$2a$12$fLpEoTu5H4mja1tgMhAWx.xEoSS91Es4o3Tfz31HOx34HqKNObTf6', '제인 스미스', 'jane', '{user}', '2026-11-29 03:00:00', '2026-11-29 03:00:00', '2026-11-29 03:00:00');

-- uuid가 없으면 처음 쓰일 때 무작위로 만들어져 연합 활동의 주소가 실행마다 달라진다.
INSERT INTO fedipub_actors (id, uuid, entity_id, entity_type, local, created_at, updated_at) VALUES
  (27076042, '00000000-0000-4000-8000-000000000101', 830138774, 'User', true, '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (586318487, '00000000-0000-4000-8000-000000000102', 929809110, 'User', true, '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (221750053, '00000000-0000-4000-8000-000000000103', 980204181, 'User', true, '2026-11-29 03:00:00', '2026-11-29 03:00:00');

INSERT INTO sites (id, name, base_uri, path, url, created_at, updated_at) VALUES
  (255368223, 'Rails Blog', 'https://weblog.rubyonrails.org', '/feed.xml', 'https://weblog.rubyonrails.org/feed.xml', '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (589066083, 'RubyConf', 'https://youtube.com', '/c/rubyconf', 'https://youtube.com/c/rubyconf', '2026-11-29 03:00:00', '2026-11-29 03:00:00'),
  (648062274, 'Ruby Weekly', 'https://rubyweekly.com', '/rss', 'https://rubyweekly.com/rss', '2026-11-29 03:00:00', '2026-11-29 03:00:00');

INSERT INTO articles (id, slug, title, title_ko, url, origin_url, host, is_related, is_youtube, user_id, site_id, body, summary_key, summary_detail, summary_body, published_at, created_at, updated_at, deleted_at) VALUES
  (647214598, 'ruby-3-4-features', 'Ruby 3.4 새로운 기능들', 'Ruby 3.4의 놀라운 새 기능들', 'https://rubyweekly.com/ruby-3-4-features', 'https://rubyweekly.com/ruby-3-4-features', 'rubyweekly.com', true, false, 830138774, 648062274,
   'Ruby 3.4 brings exciting new features including improved performance and better syntax.', '["Ruby 3.4의 주요 개선사항"]',
   '{"body": "성능 향상과 새로운 문법이 Ruby 3.4의 핵심입니다.", "introduction": "Ruby 3.4가 출시되었습니다.", "conclusion": "개발자들에게 많은 도움이 될 것입니다."}',
   E'## 성능 향상\n\nYJIT 개선', '2026-11-27 03:00:00', '2026-11-29 02:00:00', '2026-11-29 02:00:00', NULL),
  (603978965, 'rails-8-0-release', '레일스 8.0 출시 소식', '레일스 8.0의 새로운 변화들', 'https://weblog.rubyonrails.org/2024/rails-8-0-release', 'https://weblog.rubyonrails.org/2024/rails-8-0-release', 'weblog.rubyonrails.org', true, false, 929809110, 255368223,
   '레일스 8.0이 출시되었습니다. 새로운 기능들과 개선사항을 확인해보세요.', '["레일스 8.0 주요 변경사항"]', NULL, NULL, '2026-11-26 03:00:00', '2026-11-29 01:00:00', '2026-11-29 01:00:00', NULL),
  (968029369, 'dQw4w9WgXcQ', 'RubyConf 2024 키노트 발표', NULL, 'https://www.youtube.com/watch?v=dQw4w9WgXcQ', 'https://www.youtube.com/watch?v=dQw4w9WgXcQ', 'www.youtube.com', true, true, 980204181, 589066083,
   NULL, NULL, NULL, NULL, '2026-11-22 03:00:00', '2026-11-29 00:00:00', '2026-11-29 00:00:00', NULL),
  (415085570, 'deleted-article', '삭제된 기사', NULL, 'https://example.com/deleted-article', 'https://example.com/deleted-article', 'example.com', false, false, 830138774, NULL,
   NULL, NULL, NULL, NULL, '2026-10-29 03:00:00', '2026-10-29 03:00:00', '2026-10-29 03:00:00', '2026-11-22 03:00:00');
