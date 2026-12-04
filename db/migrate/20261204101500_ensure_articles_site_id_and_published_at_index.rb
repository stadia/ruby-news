# frozen_string_literal: true

# 운영 DB에 빠져 있던 articles(site_id, published_at) 인덱스를 보강한다.
#
# init_schema(20260330052834)는 이 인덱스를 만들지만, 운영 DB는 그보다 먼저 만들어져
# init_schema가 적용 완료로만 기록됐고 인덱스는 생기지 않았다. 새 DB에는 이미 있으므로
# if_not_exists로 양쪽에서 안전하게 만든다. CONCURRENTLY라 쓰기를 막지 않고, 그 때문에
# DDL 트랜잭션을 끈다.
class EnsureArticlesSiteIdAndPublishedAtIndex < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_index :articles, %i[site_id published_at],
              name: "index_articles_on_site_id_and_published_at",
              algorithm: :concurrently, if_not_exists: true
  end
end
