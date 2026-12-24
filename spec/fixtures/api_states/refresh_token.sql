-- john의 유효한 리프레시 토큰. 원문은 'snapshot-refresh-token'이고 SHA-256으로 저장한다.
INSERT INTO refresh_tokens (id, user_id, token_digest, expires_at, created_at, updated_at) VALUES
  (900000001, 830138774, 'aa3c3d99dc55118eefa62fb993aabce7f30633a1fbdc74d178e4701bc401e73b', '2099-01-01 00:00:00', '2026-11-29 03:00:00', '2026-11-29 03:00:00');
