# frozen_string_literal: true

require "test_helper"

class HostsTest < ActiveSupport::TestCase
  test "INDEX_NOW_KEY는 public 키 파일명과 일치하는 문자열이다" do
    assert_equal "187d5ed120cc45f8869b89302011d43a", Hosts::INDEX_NOW_KEY
    assert_path_exists Rails.public_path.join("#{Hosts::INDEX_NOW_KEY}.txt")
  end

  test "INDEX_NOW_HOSTS는 FOR_LOCALE에서 파생된 호스트 목록이다" do
    assert_equal %w[ruby-news.dev ruby-news.jp], Hosts::INDEX_NOW_HOSTS
  end

  test "FOR_LOCALE의 모든 호스트는 GA_ID_FOR_HOST에 매핑된다" do
    assert_equal Hosts::INDEX_NOW_HOSTS.sort, Hosts::GA_ID_FOR_HOST.keys.sort
  end

  test "ga_id_for_host는 대소문자를 구분하지 않고 운영 호스트만 반환한다" do
    assert_equal "GT-NBXPFCDJ", Hosts.ga_id_for_host("ruby-news.dev")
    assert_equal "GT-NBXPFCDJ", Hosts.ga_id_for_host("RUBY-NEWS.DEV")
    assert_equal "GT-MR4H3BPD", Hosts.ga_id_for_host("Ruby-News.Jp")
    assert_nil Hosts.ga_id_for_host("www.ruby-news.dev")
    assert_nil Hosts.ga_id_for_host("localhost")
    assert_nil Hosts.ga_id_for_host(nil)
  end
end
