# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  # 임베딩 코사인 거리로 가까운 기사를 찾는다. 기사 상세 HTML과 API가 함께 쓴다.
  module Similar
    class << self
      #: (Article article, ?limit: Integer) -> ActiveRecord::Relation
      def for(article, limit: 4)
        return Article.none if article.embedding.blank?

        Article.kept.confirmed.where.not(id: article.id)
               .nearest_neighbors(:embedding, article.embedding, distance: "cosine")
               .limit(limit)
      end
    end
  end
end
