require "active_support/core_ext/integer/time"
require_relative "../../lib/static_cache_control"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Where the logs go. Rails Semantic Logger creates exactly the appenders listed here, so change this
  # block to send them elsewhere. Each line takes the arguments of SemanticLogger.add_appender (see
  # https://logger.reidmorrison.com/appenders.html), and its method says when the appender is created:
  #   add:         always
  #   add_server:  only when serving requests: `rails server`, or Sidekiq in server mode
  #   add_console: only inside `rails console`
  config.rails_semantic_logger.appenders do |appenders|
    # appenders.add(file_name: config.paths["log"].first, formatter: :default)
    appenders.add(io: $stdout, formatter: :json)
    # Rails·Puma·Solid Queue 메트릭을 OTLP로 SigNoz에 보낸다. 주소·서비스 이름은 OTEL_* 환경변수를 읽는다.
    # 카운터·게이지만 저장된다: histogram(*.duration)은 exponential로만 나가는데 SigNoz collector가
    # 저장하지 않는다(exp_hist 0행). 요청·DB 지연은 trace 기반 APM(signoz_latency)으로 본다.
    appenders.add(metric: :otlp)
    # appenders.add_server(io: $stdout, formatter: :color)
    # appenders.add_console(io: $stderr, formatter: :color)
  end

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # 해시가 없는 정적 파일(robots.txt, sitemap.xml, SPA index.html·config.json 등)은 짧게 캐시한다.
  # 해시가 붙은 Rails assets와 SPA 산출물은 StaticCacheControl(config/initializers)이 1년 immutable로 덮어쓴다.
  # 이 값은 Rack::Files가 그대로 붙이므로 문자열이어야 한다(lambda를 넣으면 `#<Proc…>`이 나간다).
  config.public_file_server.headers = {
    "cache-control" => StaticCacheControl::SHORT
  }

  # Use the DEV asset host where it exists, but keep JP pages same-origin until a
  # dedicated JP asset host is configured. This avoids cross-origin asset loads
  # from ruby-news.jp to assets.ruby-news.dev without relying on CDN CORS.
  config.asset_host = lambda do |_source, request = nil|
    if request&.host == "ruby-news.jp"
      nil
    else
      "https://assets.ruby-news.dev"
    end
  end

  # Store uploaded files on Cloudflare R2 (S3-compatible; see config/storage.yml).
  config.active_storage.service = :cloudflare

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  config.force_ssl = true

  # Skip http-to-https redirect for the default health check endpoint.
  # config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Tag every log entry with the current request id.
  config.log_tags = { request_id: :request_id, ip: :remote_ip }
  # Solid Queue 큐별 대기 잡 수·대기 시간 게이지. 수집 주기(60초)마다 감독 프로세스가 DB를 한 번 조회한다.
  config.rails_semantic_logger.solid_queue_queue_depth = true
  $stdout.sync = true
  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info").downcase.strip.to_sym

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Replace the default in-process memory cache store with a durable alternative.
  config.cache_store = :solid_cache_store
  config.session_store :cache_store, expire_after: 1.weeks

  # Replace the default in-process and non-durable queuing backend for Active Job.
  config.active_job.queue_adapter = :solid_queue
  config.solid_queue.connects_to = { database: { writing: :queue } }

  # Ignore bad email addresses and do not raise email delivery errors.
  # Set this to true and configure the email server for immediate delivery to raise delivery errors.
  # config.action_mailer.raise_delivery_errors = false

  # Set host to be used by links generated in mailer templates.
  config.action_mailer.default_url_options = { host: "ruby-news.dev" }

  # Set default URL options for URL helpers. Federation objects (fedipub.yml
  # `site_host: https://ruby-news.dev`) and every reader are HTTPS, so URL
  # generation outside a request context must not fall back to http://.
  Rails.application.routes.default_url_options = { host: "ruby-news.dev", protocol: "https" }

  # Specify outgoing SMTP server. Remember to add smtp/* credentials via bin/rails credentials:edit.
  # config.action_mailer.smtp_settings = {
  #   address: "smtp.sendgrid.net",
  #   port: 587,
  #   user_name: "apikey",
  #   password: Rails.application.credentials.dig(:smtp, :password),
  #   authentication: :plain,
  #   enable_starttls_auto: true,
  #   enable_starttls: true,
  #   domain: "ruby-news.dev"
  # }
  config.action_mailer.delivery_method = :resend

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # Enable DNS rebinding protection and other `Host` header attacks.
  # config.hosts = [
  #   "example.com",     # Allow requests from example.com
  #   /.*\.example\.com/ # Allow requests from subdomains like `www.example.com`
  # ]
  #
  # Skip DNS rebinding protection for the default health check endpoint.
  config.host_authorization = { exclude: ->(request) { request.path == "/up" } }

  config.middleware.insert_before 0, Rack::Cors do
    allow do
      origins "https://ruby-news.dev",
              "https://www.ruby-news.dev",
              "https://ruby-news.kr",
              "https://www.ruby-news.kr",
              "https://ruby-news.jp",
              "https://www.ruby-news.jp"
      resource "/assets/*", headers: :any, methods: [ :get, :head, :options ]
      resource "/vendor/*", headers: :any, methods: [ :get, :head, :options ]
    end
  end
end
