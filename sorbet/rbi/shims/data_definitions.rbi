# typed: strong
# rbs_inline: enabled

# `Data.define` 값 객체의 멤버 타입 선언.
#
# Sorbet은 `Data.define`이 만드는 클래스(생성자·멤버 리더·members)까지는 합성하지만
# 멤버의 타입은 모르고 전부 untyped로 둔다. 그 타입을 여기에서 좁힌다.
# 멤버를 추가하거나 타입을 바꾸면 이 파일도 함께 고쳐야 한다.
#
# 소스 쪽 `Data.define`에는 심볼만 넘긴다. 인자 줄에 `#: String`을 다는 rbs-inline
# 표기를 쓰면 Sorbet이 그 주석을 멤버 선언이 아니라 심볼 리터럴에 대한 타입 단언으로
# 읽어 `srb tc`가 깨진다. 배경과 대가는 AGENTS.md 참고.

module SafeHttp
  class Fetched
    sig { returns(Faraday::Response) }
    def response; end

    sig { returns(String) }
    def url; end
  end
end

module SitemapBuilder
  class Entry
    sig { returns(String) }
    def path; end

    sig { returns(T.nilable(String)) }
    def lastmod; end

    sig { returns(T::Array[String]) }
    def available; end
  end
end

module Articles
  module ItemListSchema
    class Payload
      sig { returns(String) }
      def name; end

      sig { returns(T::Array[String]) }
      def urls; end
    end
  end

  module Search
    class IndexResult
      sig { returns(Pagy::Offset) }
      def pagy; end

      sig { returns(T::Array[Article]) }
      def articles; end

      sig { returns(T::Array[String]) }
      def suggestions; end
    end
  end

  module HybridSearch
    class Neighbors
      sig { returns(T::Array[Integer]) }
      def ranked_ids; end

      sig { returns(T::Array[Integer]) }
      def semantic_ids; end
    end
  end

  class SubmissionService
    class Outcome
      sig { returns(Symbol) }
      def status; end

      sig { returns(Article) }
      def article; end
    end
  end
end

module HumanizeKoreanGoldenChecks
  class Failure
    sig { returns(String) }
    def code; end

    sig { returns(String) }
    def message; end
  end
end

module Quality
  module TestProfileReport
    class Section
      sig { returns(String) }
      def title; end

      sig { returns(String) }
      def body; end
    end
  end

  class Report
    class GateResult
      sig { returns(String) }
      def name; end

      sig { returns(T.nilable(Numeric)) }
      def measure; end

      sig { returns(T.nilable(Numeric)) }
      def threshold; end

      sig { returns(T::Boolean) }
      def passed; end

      sig { returns(String) }
      def unit; end

      sig { returns(Symbol) }
      def cmp; end
    end
  end
end

module OauthAccounts
  module Callbacks
    class SignIn
      sig { returns(User) }
      def user; end
    end

    class CompleteSignup
      sig { returns(T::Hash[String, T.untyped]) }
      def signup_payload; end
    end
  end

  module Registration
    class Result
      sig { returns(T::Boolean) }
      def success; end

      sig { returns(User) }
      def user; end
    end
  end
end

module ArticleHumanizer
  class Humanized
    sig { returns(String) }
    def summary_body; end

    sig { returns(T.nilable(T::Array[String])) }
    def summary_key; end

    sig { returns(T.nilable(T::Hash[String, String])) }
    def summary_detail; end
  end

  class Skipped
    sig { returns(Symbol) }
    def reason; end
  end
end

module Articles
  module PlaceholderLinks
    class Change
      sig { returns(Integer) }
      def article_id; end

      sig { returns(T.nilable(String)) }
      def slug; end

      sig { returns(String) }
      def attribute; end

      sig { returns(String) }
      def before; end

      sig { returns(String) }
      def after; end
    end
  end
end

module CommentThread
  class Entry
    sig { returns(T.untyped) }
    def comment; end

    sig { returns(Integer) }
    def depth; end
  end
end

module SpaMeta
  class Page
    sig { returns(String) }
    def title; end

    sig { returns(T.nilable(String)) }
    def description; end

    sig { returns(T.nilable(String)) }
    def keywords; end

    sig { returns(T::Boolean) }
    def robots_noindex; end

    sig { returns(String) }
    def og_type; end

    sig { returns(T.nilable(String)) }
    def og_image; end

    sig { returns(T.nilable(T::Hash[Symbol, T.untyped])) }
    def og_article; end

    sig { returns(T.untyped) }
    def news_article; end

    sig { returns(T.untyped) }
    def breadcrumbs; end

    sig { returns(T::Array[T::Hash[String, T.untyped]]) }
    def extra_json_ld; end

    sig { returns(T.nilable(SpaMeta::PreloadImage)) }
    def preload_image; end

    sig { returns(T.nilable(SchemaDotOrg::BlogPosting)) }
    def blog_posting; end

    sig { returns(T.nilable(String)) }
    def fediverse_creator; end
  end

  class PreloadImage
    sig { returns(String) }
    def srcset; end

    sig { returns(String) }
    def sizes; end
  end
end

module SpaFlash
  class Message
    sig { returns(String) }
    def type; end

    sig { returns(String) }
    def message; end
  end
end

module PostThreads
  class Loaded
    sig { returns(Post) }
    def post; end

    sig { returns(Post) }
    def root; end

    sig { returns(T::Array[Post]) }
    def posts; end

    sig { returns(T::Array[Integer]) }
    def liked_ids; end

    sig { returns(T::Array[Integer]) }
    def boosted_ids; end
  end
end

module ProfileActivity
  class Page
    sig { returns(T::Array[T.any(Article, Post)]) }
    def items; end

    sig { returns(Pagy::Offset) }
    def pagy; end

    sig { returns(T::Hash[String, T::Array[Integer]]) }
    def liked_ids; end

    sig { returns(T::Hash[String, T::Array[Integer]]) }
    def boosted_ids; end
  end
end
