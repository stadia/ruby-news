-- john의 비밀번호 재설정 토큰. 원문은 'snapshot-reset-token'이고 비교용 secret_key_base로 만든 Devise digest다.
UPDATE users SET reset_password_token = 'db7574924aa6f6974be24222307abf839a8fa03e284864d25e8bd1c9b767b831', reset_password_sent_at = '2026-11-29 02:59:00' WHERE id = 830138774;
