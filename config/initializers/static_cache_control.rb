# typed: false
# frozen_string_literal: true
# rbs_inline: enabled

require_relative "../../lib/static_cache_control"

if Rails.application.config.public_file_server.enabled
  Rails.application.config.middleware.insert_before ActionDispatch::Static, StaticCacheControl
end
