# typed: false
# rbs_inline: enabled

require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module RubyNews
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.0

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks protobuf])

    # app/skills holds standalone CLI scripts and reference material for the
    # humanize-korean skill, not autoloadable constants. Rails treats every
    # app/* subdirectory as an autoload root, so Zeitwerk must be told to skip
    # it or eager loading raises NameError on boot.
    Rails.autoloaders.main.ignore(Rails.root.join("app/skills"))

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.

    # /api 오류는 rescue_from 밖에서 끝나도 API 오류 봉투로 내린다(#1314). 여기서는 아직 오토로드가 없어 요청 때 상수를 읽는다.
    config.exceptions_app = ->(env) { ApiExceptions.respond(env) }

    config.time_zone = "Asia/Seoul"
    # config.eager_load_paths << Rails.root.join("extras")

    config.i18n.available_locales = %w[en ko ja]
    config.i18n.default_locale = :ko

    config.mission_control.jobs.base_controller_class = "Madmin::ApplicationController"
    config.mission_control.jobs.http_basic_auth_enabled = false

    # Cache query log tags for better performance
    config.active_record.cache_query_log_tags = true

    # Enable query log tags around perform for better debugging
    config.active_job.log_query_tags_around_perform = true

    # Processing(payload 없음)·Started(method/path는 Completed payload, ip는 log_tags)는 Completed와 중복이고,
    # Rendered의 템플릿별 정보는 action_view span에 남는다. 전 환경 공통이라 개발 로그에서도 이 줄들이 사라진다.
    config.rails_semantic_logger.started = false
    config.rails_semantic_logger.processing = false
    config.rails_semantic_logger.rendered = false
    config.rails_semantic_logger.quiet_assets = true
    config.colorize_logging = false

    # phlex-rails 3.0 기본 컴파일러는 SimpleCov에서 뷰/컴포넌트 커버리지를 누락시키므로
    # 업그레이드 PR에서는 끄고 별도 PR에서 검토 후 켠다.
    config.phlex.compile = false
  end
end
