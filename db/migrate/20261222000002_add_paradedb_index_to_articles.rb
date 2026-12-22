# typed: false
# frozen_string_literal: true

# 기사 검색용 BM25 인덱스. 필드마다 세 토크나이저를 둔다.
# - 기본: 한국어 형태소 + 영어 어간
# - *_code: 버전(4.0.10)과 기술명(C++, node.js)을 한 토큰으로 보존
# - *_gram: 일본어 부분 일치용 2-gram(구문 검색을 위해 위치 저장)
class AddParadedbIndexToArticles < ActiveRecord::Migration[8.1]
  FIELDS = %i[title title_ko title_ja search_key_text search_detail_text body].freeze
  CODE = '[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)*[+#]*'

  def up
    tokenizer = ParadeDB::Tokenizer
    fields = FIELDS.to_h do |field|
      [ field, { tokenizers: [
        tokenizer.lindera("korean", options: { stemmer: "english" }),
        tokenizer.regex_pattern(CODE, options: { alias: "#{field}_code" }),
        tokenizer.ngram(2, 2, options: { alias: "#{field}_gram", positions: true })
      ] } ]
    end
    add_paradedb_index :articles, name: "articles_search_idx", fields: { id: {}, **fields }
  end

  def down
    remove_paradedb_index :articles, name: "articles_search_idx"
  end
end
