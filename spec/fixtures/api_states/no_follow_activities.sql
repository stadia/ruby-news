-- pending_follows의 Follow 활동을 지운다. 활동이 없으면 요청을 수락할 수 없다.
DELETE FROM fedipub_activities WHERE action = 'Follow';
