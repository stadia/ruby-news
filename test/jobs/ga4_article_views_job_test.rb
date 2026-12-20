# frozen_string_literal: true

require "test_helper"

class Ga4ArticleViewsJobTest < ActiveJob::TestCase
  test "한국 시간 어제까지 사흘을 다시 집계한다" do
    calls = []
    travel_to Time.zone.parse("2026-12-20 00:30") do
      with_env("GA4_CREDENTIALS_JSON" => "{}") do
        Ga4ArticleViews.stub(:access_token, "t") do
          Ga4ArticleViews.stub(:sync, ->(dates, token:) { calls << [ dates, token ] }) { Ga4ArticleViewsJob.perform_now }
        end
      end
    end

    assert_equal [ [ Date.new(2026, 12, 17)..Date.new(2026, 12, 19), "t" ] ], calls
  end

  test "비운영 환경에서 서비스 계정 키가 없으면 집계를 건너뛰고 경고를 남긴다" do
    warnings = []
    with_env("GA4_CREDENTIALS_JSON" => nil) do
      Ga4ArticleViews.stub(:sync, ->(*) { flunk "sync를 호출하면 안 된다" }) do
        Ga4ArticleViewsJob.logger.stub(:warn, ->(msg = nil, &block) { warnings << (msg || block&.call).to_s }) do
          assert_nothing_raised { Ga4ArticleViewsJob.perform_now }
        end
      end
    end

    assert warnings.any? { |message| message.include?("GA4_CREDENTIALS_JSON") }, "경고 로그가 없다: #{warnings}"
  end

  test "운영 환경에서 서비스 계정 키가 없으면 오류를 낸다" do
    with_env("GA4_CREDENTIALS_JSON" => nil) do
      Rails.env.stub(:production?, true) do
        error = assert_raises(Ga4ArticleViews::Error) { Ga4ArticleViewsJob.perform_now }
        assert_match(/GA4_CREDENTIALS_JSON/, error.message)
      end
    end
  end

  private

  def with_env(values)
    previous = values.keys.to_h { |key| [ key, ENV[key] ] }
    values.each { |key, value| ENV[key] = value }
    yield
  ensure
    previous.each { |key, value| ENV[key] = value }
  end
end
