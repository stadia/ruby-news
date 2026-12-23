# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  # ParadeDB(BM25) 기사 키워드 검색의 매칭과 CTE 소스. 인덱스는 articles_search_idx 하나이고
  # 필드마다 세 토크나이저를 둔다: 기본(한국어 형태소 + 영어 어간), *_code(버전·기술명), *_gram(일본어 부분 일치용 2-gram).
  module KeywordSearch
    WEIGHTS = { title: 5, title_ko: 5, title_ja: 5, search_key_text: 3, search_detail_text: 2, body: 1 }.freeze
    TITLES = %i[title title_ko title_ja].freeze
    # 태그는 색인 밖에 있어 BM25가 없다. 필드처럼 IDF에 비례한 점수를 주되, 긴 제목 일치보다 낮고 본문 일치보다 높게 둔다.
    TAG_WEIGHT = 3
    VERSION = /\A[0-9]+(?:\.[0-9]+)*\z/
    # 형태소·어간 분석이 망가뜨리는 이름(C, C++, claude_code, node.js). 인덱스의 *_code 토큰과 맞는다.
    CODE_NAME = /\A(?:c|java|(?=.*[+#_.])[A-Za-z0-9_.+#]+)\z/i
    # 가나·한자와 전각·반각 문자. 2글자 이상이면 형태소로 나누지 않고 2-gram으로 부분 일치한다.
    CJK = /[\p{Hiragana}\p{Katakana}\p{Han}\uFF00-\uFFEF]/
    KOREAN_STOPWORDS = %w[그리고 또는 및 에서].freeze
    # 형태소 분석기가 단어 끝에 따로 떼어 놓는 조사·어미·접미 동사. 구문 검색이 이들까지 요구하지 않도록 질의에서 뗀다.
    KOREAN_ENDINGS = %w[
      은 는 이 가 을 를 의 에 에서 서의 에게 께 로 으로 와 과 랑 이랑 들 도 만 까지 부터 보다 처럼 마다 조차 이란 란 라는 이라는 라고 이라고 인데 세요
      하 한 할 해 했 하고 하여 해서 해야 합니다 되 된 될 돼 됐 되고 되어 돼서 었 았 였 다 ㄴ다 는다 입니다 습니다 인 인가 인가요
      게 기 지 고 며 면 으면 면서 으면서 려면 으려면 려고 으려고 도록 어 아 어서 아서 어야 아야 니 나 나요 을까 을까요 은가 는가 는지 은지 던 요
    ].freeze
    # 혼자 남으면 명사의 끝 글자일 때가 많다(커버리지, 웨어). 다른 어미와 함께일 때만 뗀다(배포하지).
    AMBIGUOUS_ENDINGS = %w[지 어 아].freeze
    # 동사 어간에 바로 붙으면 질문의 술어다(줄이려면, 쓸 수 있을까). 주제어보다 드물어 IDF 자격을 차지한다.
    # 나요는 "죽나요"처럼 핵심 동사에 붙어 주제어를 지울 수 있어 제외한다.
    QUESTION_ENDINGS = %w[려면 으려면 을까 을까요 는가 는지].freeze
    # 일부 일치에 필요한 최소 정보량: 기사 20%에 나오는 단어 하나의 IDF. 운영 측정으로 정한 출발점이다(#1369).
    MIN_INFORMATION = Math.log(5).round(4)
    # 서로 다른 순서로 합산한 float8의 정확한 절반은 반올림 오차로 조금 어긋날 수 있다.
    IDF_HALF_TOLERANCE = 1e-9
    SCORE = "pdb.score(articles)"

    class << self
      # 이름(별칭) 중 하나라도 어느 필드에든 나오는 기사. 필드 가중치는 pdb.score에 반영된다.
      # flat이면 BM25 대신 필드 가중치만 점수로 남긴다(호출부가 개념 IDF를 곱한다).
      #: (ActiveRecord::Relation articles, Array[String] names, ?flat: bool) -> ActiveRecord::Relation
      def match(articles, names, flat: false)
        active = names.one? ? names : Articles::SearchAliases.match_names(names)
        articles.merge(active.product(WEIGHTS.keys).map { |name, field| match_field(field, name.downcase, flat:) }.reduce(:or))
      end

      # 모든 개념이 나오는 기사(엄격한 AND).
      #: (ActiveRecord::Relation articles, Array[Array[String]] concepts) -> ActiveRecord::Relation
      def match_all(articles, concepts)
        concepts.reduce(articles) { |scope, names| match(scope, names) }
      end

      # 따옴표 구문·OR·제외(-)가 든 질의. OR로 나뉜 묶음마다 (article_id, score) 소스 하나를 만든다. 별칭은 확장하지 않는다.
      #: (ActiveRecord::Relation articles, String term) -> Array[ActiveRecord::Relation]
      def explicit_sources(articles, term)
        groups = [ [] ]
        term.tr("()", "  ").scan(/-?"[^"]*"|[^[:space:]]+/) { |token| token.casecmp?("or") ? groups << [] : groups.last << token }
        groups.filter_map do |tokens|
          # --yjit 같은 명령줄 옵션은 제외어가 아니라 찾을 단어다.
          excluded = explicit_words(tokens.grep(/\A-(?!-)/))
          included = explicit_words(tokens.grep_v(/\A-(?!-)/))
          next if included.empty? && excluded.empty?

          scope = match_all(articles, included.map { |word| [ word ] })
          excluded.reduce(scope) { |kept, word| kept.where.not(id: match(Article.unscoped, [ word ]).select(:id)) }
                  .reselect("articles.id AS article_id", "#{included.any? ? SCORE : "0::real"} AS score")
        end
      end

      # 별칭은 표기마다 BM25 IDF가 달라 드문 표기(레일즈)가 흔한 표기(rails)를 몇 배로 앞선다.
      # 버전은 정규식 매칭이라 IDF 없는 상수 점수만 받아 다른 단어에 묻힌다.
      # 이런 개념은 필드 가중치에 개념 전체의 IDF를 곱해 점수를 낸다.
      #: (Array[String] names) -> bool
      def flat_score?(names)
        names.many? || names.fetch(0).match?(VERSION)
      end

      # 개념별 문서·태그 후보를 UNION ALL로 모은다. 열 순서: article_id, score, concept, tagged.
      # concept 1..n은 각 개념, 0은 질의 전체 태그와 제목 구문(그 자체로 전체 일치), NULL은 호출부가 붙이는 벡터 후보.
      #: (Array[Array[String]] concepts, String normalized_term, articles: ActiveRecord::Relation) -> Array[ActiveRecord::Relation]
      def sources(concepts, normalized_term, articles:)
        documents = concepts.each_with_index.flat_map do |names, index|
          concept = Arel.sql("CAST(? AS integer) AS concept", index + 1)
          flat = flat_score?(names)
          # 별칭 개념은 표기별로 소스를 나눠 best(MAX)가 맞은 표기 중 최고 점수 하나만 남기게 한다(별칭 병기 중복 합산 방지).
          groups = flat && names.many? ? Articles::SearchAliases.match_names(names).map { |name| [ name ] } : [ names ]
          groups.map { |group| match(articles, group, flat:).reselect("articles.id AS article_id", "#{SCORE} AS score", concept, "FALSE AS tagged") } +
            [ tag_hits(names, articles).select("0::real AS score", concept, "TRUE AS tagged") ]
        end
        # 한 단어 질의의 태그는 concept 1에서 이미 셌다. 두 번 세면 태그 점수가 두 배가 된다.
        whole_query_tags = query_tag_names(normalized_term) - (concepts.one? ? concepts.fetch(0) : [])
        documents << tag_hits(whole_query_tags, articles).select("0::real AS score", "0 AS concept", "TRUE AS tagged")
        # 다단어 질의와 밑줄 식별자(solid_queue → "Solid Queue")는 제목 구문 일치 후보를 함께 모은다.
        if (phrase_scope = title_phrase(articles, concepts, normalized_term))
          documents << phrase_scope.reselect("articles.id AS article_id", "#{SCORE} AS score", "0 AS concept", "FALSE AS tagged")
        end
        documents
      end

      # concept_hits(기사·개념당 1행)와 concept_idf(개념별 IDF = ln(N/df))로 단계를 정한다(#1369).
      # tier 2 전체 일치: 모든 개념, 또는 concept=0(질의 전체 태그·제목 구문).
      # tier 1 일부 일치: 일치 IDF 합이 질의 IDF 합(df=0 개념 제외)의 절반 이상이고 MIN_INFORMATION 이상이며
      #   숫자·버전이 아닌 개념이 하나 이상 맞은 경우. 흔한 단어 하나만 맞은 기사를 거른다.
      # tier 0 의미 전용: 벡터 후보만 있거나 키워드 근거가 부족한 벡터 후보.
      # matched는 일치 개념 수(전체 일치는 size), score는 문서 점수(BM25 또는 flat 개념의 필드 가중치 × IDF) 합에 태그 점수를 더한 값이다.
      # flat은 문서 점수가 필드 가중치뿐인 개념 번호다(flat_score?).
      #: (Integer size, ?numeric: Array[Integer], ?flat: Array[Integer]) -> ActiveRecord::Relation
      def tier_hits(size, numeric: [], flat: [])
        # 값은 모두 바인드로 넘긴다. SQL 조각에 남는 보간은 아래 상수 문자열뿐이다.
        binds = { size:, minimum_information: MIN_INFORMATION, half_tolerance: IDF_HALF_TOLERANCE,
                  tag_weight: TAG_WEIGHT, numeric: "{#{numeric.join(",")}}", flat: "{#{flat.join(",")}}" }
        count = "COUNT(concept) FILTER (WHERE concept > 0)"
        # float 합산 순서가 실행 계획에 따라 바뀌면 같은 값끼리도 1 ULP 차이로 순서가 흔들린다.
        idf = "COALESCE(SUM(idf ORDER BY concept), 0)"
        query_idf = "(SELECT #{idf} FROM concept_idf)"
        full = "(BOOL_OR(concept = 0) OR #{count} = :size)"
        partial = "(#{idf} >= #{query_idf} * 0.5 - :half_tolerance " \
                  "AND #{idf} >= :minimum_information AND BOOL_OR(concept > 0 AND concept <> ALL(CAST(:numeric AS integer[]))))"
        score = "SUM(score * CASE WHEN concept = ANY(CAST(:flat AS integer[])) THEN idf ELSE 1 END " \
                "+ CASE WHEN tagged THEN :tag_weight * COALESCE(idf, #{query_idf}) ELSE 0 END ORDER BY concept)"
        Article.unscoped.from("(SELECT * FROM concept_hits LEFT JOIN concept_idf USING (concept)) AS concept_hits")
               .group(:article_id)
               .having("BOOL_OR(concept IS NULL) OR #{full} OR #{partial}", binds)
               .select(:article_id, Arel.sql("#{score} AS score", **binds),
                       Arel.sql("CASE WHEN #{full} THEN 2 WHEN #{partial} THEN 1 ELSE 0 END AS tier", **binds),
                       Arel.sql("CASE WHEN BOOL_OR(concept = 0) THEN :size WHEN #{full} OR #{partial} THEN #{count} ELSE 0 END AS matched", **binds))
      end

      # 개념별 IDF. N은 호출자 스코프(공개 기사)의 수, df는 개념이 맞은 고유 기사 수다(문서·태그·별칭은 concept_hits에서 한 행).
      #: (ActiveRecord::Relation articles) -> ActiveRecord::Relation
      def concept_idf(articles)
        total = articles.reselect(Arel.sql("COUNT(*)")).to_sql
        Article.unscoped.from("concept_hits").where("concept > 0").group(:concept)
               .select("concept", "LN(GREATEST((#{total}), 1)::float / COUNT(*)) AS idf")
      end

      #: (Array[String] names, ?ActiveRecord::Relation? articles) -> ActiveRecord::Relation
      def tag_hits(names, articles = nil)
        # 재색인 없이 태그명 변경과 연결 해제를 반영한다.
        # Articles::Query.tagged와 일관되게 태그의 is_confirmed 여부는 거르지 않는다.
        tags = Tag.where("lower(name) IN (?)", names)
        taggings = ActsAsTaggableOn::Tagging.where(taggable_type: "Article", context: "tags", tag_id: tags.select(:id))
        # 단계 검색은 호출자 스코프(공개 기사)로 좁혀 삭제·미확정 기사의 태그가 df·IDF에 들어가지 않게 한다.
        taggings = taggings.where(taggable_id: articles.reselect(:id)) if articles
        taggings.select("taggable_id AS article_id")
      end

      # 태그는 공백 표기와 밑줄 저장 표기(claude_code, ruby_4_0)를 함께 찾는다.
      #: (String normalized_term) -> Array[String]
      def query_tag_names(normalized_term)
        [ normalized_term, normalized_term.gsub(/[[:space:].]+/, "_") ].uniq
      end

      # 한국어 단어 끝의 조사·어미를 뗀다(에이전트가 → 에이전트). 조사·어미만으로 된 단어(하는)는 버린다.
      # 형태소로 나뉘지 않는 단어(고, 회의)는 그대로 둔다.
      # drop_predicates가 참이면 어미 앞 토큰이 하나인 질문의 술어(줄이려면)를 다른 단어가 있을 때 버린다.
      #: (Array[String] words, ?drop_predicates: bool) -> Array[String]
      def strip_endings(words, drop_predicates: true)
        korean = words.grep(/\p{Hangul}/).uniq
        return words if korean.empty?

        predicates = []
        sql = "SELECT word, array_to_json(word::pdb.lindera('korean', 'stemmer=english')::text[]) FROM unnest(ARRAY[?]::text[]) AS word"
        stems = Article.connection.select_rows(Article.sanitize_sql_array([ sql, korean ])).to_h do |word, json|
          tokens = JSON.parse(json)
          endings = tokens.many? ? tokens.reverse.take_while { |token| KOREAN_ENDINGS.include?(token) }.reverse : []
          endings = [] if endings.one? && AMBIGUOUS_ENDINGS.include?(endings.first)
          predicates << word if drop_predicates && tokens.size - endings.size == 1 && QUESTION_ENDINGS.include?(endings.first)
          [ word, word.delete_suffix(endings.join) ]
        end
        [ words - predicates, words ].map { |kept| kept.map { |word| stems.fetch(word, word) }.reject(&:empty?) }.find(&:any?) || []
      end

      # 질의 개념에서 제외할 기능어·불용어(조사·접속사·영어 불용어).
      #: (Array[String] words) -> Array[String]
      def stopwords(words)
        latin = words.grep(/\A[A-Za-z]+\z/)
        return words & KOREAN_STOPWORDS if latin.empty?

        sql = "SELECT word FROM unnest(ARRAY[?]::text[]) AS word WHERE numnode(websearch_to_tsquery('english', word)) = 0"
        words & (KOREAN_STOPWORDS | Article.connection.select_values(Article.sanitize_sql_array([ sql, latin ])))
      end

      private

      # 질의 순서대로 붙어 나오는 제목. 입력 표기, 대표 표기(레일즈 8 → rails 8),
      # 불용어가 없고 앞뒤 밑줄이 아닌 밑줄 식별자의 공백 표기(solid_queue → solid queue)를 함께 찾는다.
      # *_code 토크나이저는 ASCII만 추출하므로 C 계열 질의에서는 ASCII 구문만 남기고, 없으면 건너뛴다.
      #: (ActiveRecord::Relation articles, Array[Array[String]] concepts, String normalized_term) -> ActiveRecord::Relation?
      def title_phrase(articles, concepts, normalized_term)
        # 형태소 필드에서는 "modern c"가 "Modern C++"에도 맞으므로 C 계열이 있으면 기술명 토큰으로 찾는다.
        code = concepts.flatten.any? { |name| name.match?(/\Ac[+#]*\z/) }
        base = concepts.map { |names| names.fetch(0) }
        spaced = base.map { |name| spaced_identifier(name) }
        return nil if concepts.one? && spaced == base

        phrases = concepts.one? ? [ spaced.fetch(0) ] : [ normalized_term, spaced.join(" "), base.join(" ") ].uniq
        phrases = phrases.select(&:ascii_only?) if code
        return nil if phrases.empty?

        articles.merge(phrases.product(TITLES).map do |phrase, field|
          Article.unscoped.search(field, field_alias: ("#{field}_code" if code)).phrase(weigh(field, phrase))
        end.reduce(:or))
      end

      #: (String name) -> String
      def spaced_identifier(name)
        parts = name.split("_", -1)
        parts.size > 1 && parts.none?(&:empty?) && stopwords(parts.grep(/\A[a-z]+\z/)).empty? ? parts.join(" ") : name
      end

      #: (Symbol field, String name, ?flat: bool) -> ActiveRecord::Relation
      def match_field(field, name, flat: false)
        code = Article.unscoped.search(field, field_alias: "#{field}_code")
        # 4.0은 4.0.10·4.0rc1·4.0.0.beta1과 맞고 3.4.0·4.05와는 맞지 않는다.
        return code.regex(weigh(field, "#{Regexp.escape(name)}(?:\\.[0-9]+)*(?:[.-]?(?:alpha|beta|rc|pre)[0-9]*)?")) if name.match?(VERSION)
        # "Node JS" 안의 js는 Node.js를 가리킨다.
        return code.near(weigh(field, ParadeDB.prox_not("js", "node", pre_distance: 1), flat:)) if name == "js"
        if name.match?(CODE_NAME)
          # 정확 일치(BM25 점수·# 포함 심볼)와 점·밑줄 세그먼트 일치(Rails.logger.info, solid_queue_jobs)를 함께 허용한다.
          # flat 상수 점수 모드에서 #이 없는 이름은 segment regex 하나만으로 정확 일치까지 포함해 2배 합산을 막는다.
          segment = code.regex(weigh(field, "(?:.*[._])?#{Regexp.escape(name)}(?:[._].*)?")) if name.match?(/[._]/)
          return segment if segment && flat && !name.include?("#")

          phrase = code.phrase(weigh(field, name, flat:))
          return segment ? phrase.or(segment) : phrase
        end
        return Article.unscoped.search(field, field_alias: "#{field}_gram").phrase(weigh(field, name, flat:)) if name.length > 1 && name.match?(CJK)

        Article.unscoped.search(field).phrase(weigh(field, name, flat:))
      end

      # flat이면 상수 점수, 아니면 BM25 부스트. 정규식 매칭은 원래 상수 점수라 flat: false를 쓴다.
      #: (Symbol field, untyped query, ?flat: bool) -> untyped
      def weigh(field, query, flat: false)
        flat ? ParadeDB.constant(query, WEIGHTS.fetch(field)) : ParadeDB.boost(query, WEIGHTS.fetch(field))
      end

      # 따옴표 안은 구문 그대로, 밖은 구두점·불용어·조사를 뺀 단어로 읽는다. 명시적 문법은 제외어 유실을 막기 위해 술어를 버리지 않는다.
      #: (Array[String] tokens) -> Array[String]
      def explicit_words(tokens)
        phrases, plain = tokens.map { |token| token.delete_prefix("-") }.partition { |token| token.match?(/\A".*"\z/) }
        words = plain.map { |word| Articles::SearchAliases.strip_punctuation(word.delete('"')).downcase }
        (phrases.map { |phrase| phrase.delete('"').strip } + strip_endings(words - stopwords(words), drop_predicates: false)).grep(/[[:alnum:]_]/)
      end
    end
  end
end
