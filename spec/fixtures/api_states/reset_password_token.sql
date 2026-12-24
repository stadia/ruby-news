-- john의 비밀번호 재설정 토큰. 원문은 'snapshot-reset-token'이고 비교용 secret_key_base로 만든 Devise digest다.
UPDATE users SET reset_password_token = 'b47d5b97868592e9bd4658170448825ec7c23974639bf174d4a114d224213e3b', reset_password_sent_at = '2026-11-29 02:59:00' WHERE id = 830138774;
