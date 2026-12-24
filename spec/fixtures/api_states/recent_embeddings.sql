-- 검색어 벡터 [1, 0, ...]과의 유사도가 0번부터 차례로 낮아진다. 모두 임계값(0.6) 안이다.
UPDATE articles SET embedding = ('{1:1,2:' || (1 + split_part(slug, '-', 3)::int) * 0.05 || '}/3072')::sparsevec::halfvec
WHERE host = 'recent.example';
