-- 검색어 벡터 [1, 0, ...]과 가까운 순서: rails-8-0-release, dQw4w9WgXcQ, ruby-3-4-features.
UPDATE articles SET embedding = '{1:1,2:0.1}/3072'::sparsevec::halfvec WHERE slug = 'rails-8-0-release';
UPDATE articles SET embedding = '{1:1,2:0.2}/3072'::sparsevec::halfvec WHERE slug = 'dQw4w9WgXcQ';
UPDATE articles SET embedding = '{1:1,2:0.3}/3072'::sparsevec::halfvec WHERE slug = 'ruby-3-4-features';
