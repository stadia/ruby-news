# frozen_string_literal: true

# ParadeDB 인덱스는 같은 트랜잭션의 변경도 바로 찾으므로 검색 필드만 채우면 된다.
module ArticleSearchTexts
  BLANK = { title: "x", title_ko: "x", title_ja: nil, search_key_text: nil, search_detail_text: nil, body: nil }.freeze

  # 이 기사가 본문의 content로만 검색되게 한다.
  def index_article(article, content)
    article.update_columns(BLANK.merge(body: content))
  end

  def index_articles(ids, content)
    Article.where(id: ids).update_all(body: content)
  end

  def clear_search_texts
    Article.update_all(BLANK)
  end

  # 다른 테스트가 롤백한 행도 VACUUM 전까지 BM25 통계(문서 수·평균 길이)에 남아 순위를 흔든다.
  # 점수를 비교하는 테스트는 준비 단계에서 인덱스를 새로 만든다.
  def rebuild_search_index
    Article.connection.execute("REINDEX INDEX articles_search_idx")
  end
end
