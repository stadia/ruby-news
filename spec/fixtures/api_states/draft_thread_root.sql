-- post_thread의 원글만 초안으로 돌린다. 발행된 답글에도 답글을 달 수 없다.
UPDATE posts SET status = 0 WHERE id = 900000010;
