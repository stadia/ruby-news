# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# ArticleAgentsService 파이프라인의 썸네일 단계. 이미지를 그릴 만한 기사인지와 일일 상한을 보고
# ArticleThumbnailJob을 예약한다. 외부 I/O·DB 쓰기·트랜잭션이 없는 사전 가드 함수라
# app/functions/에 유지하고, 처리 결과 심볼(:scheduled 등)을 반환한다.
module Articles
  module ThumbnailStep
    extend FunctionLogger

    # YouTube가 아닌 기사에 하루에 붙이는 썸네일 수의 기준. 오늘 붙은 수가 이 값 이하이면 하나 더 예약한다.
    DAILY_LIMIT = 5

    class << self
      # will_discard는 파이프라인 끝에서 무관 기사로 정리될지 여부다(ArticleAgentsService#unrelated_auto_discard?).
      # 정리 조건과 같은 곳에서 나와야 하므로 호출부가 판정해 넘긴다.
      #: (Article article, will_discard: bool) -> Symbol
      def schedule(article, will_discard:)
        if article.thumbnail.attached?
          logger.info "ArticleThumbnailJob skip: article #{article.id} already has thumbnail"
          return :already_attached
        end

        if article.discarded? || (article.slug.blank? || article.title_ko.blank?)
          logger.info "ArticleThumbnailJob skip: article #{article.id} is discarded or has no slug or title_ko"
          return :invalid_article
        end

        # 어차피 파이프라인 끝에서 정리될 기사에는 AI 이미지 생성 비용을 쓰지 않는다.
        if will_discard
          logger.info "ArticleThumbnailJob skip: article #{article.id} will be discarded as unrelated"
          return :unrelated_article
        end

        summary_key = article.summary_key
        if summary_key.blank? || !summary_key.is_a?(Array) || summary_key.empty?
          logger.info "ArticleThumbnailJob skip: article #{article.id} has no summary_key"
          return :no_summary_key
        end

        unless article.is_youtube? || !daily_limit_reached?
          logger.info "ArticleThumbnailJob skip: thumbnail article count exceeded limit for article #{article.id}"
          return :daily_limit_reached
        end

        ArticleThumbnailJob.perform_later(article.id)
        :scheduled
      end

      private

      #: () -> bool
      def daily_limit_reached?
        Article.kept.confirmed.joins(:thumbnail_attachment)
          .where(articles: { is_youtube: false, created_at: Time.zone.now.beginning_of_day.. }).count > DAILY_LIMIT
      end
    end
  end
end
