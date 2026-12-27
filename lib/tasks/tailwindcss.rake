# typed: false
# frozen_string_literal: true
# rbs_inline: disabled

# CI 병렬 테스트 레인처럼 사전 빌드한 Tailwind CSS를 공유할 때
# `bin/rails test`의 `test:prepare`가 같은 파일을 다시 덮어쓰지 않게 건너뛴다.
if ENV["SKIP_TAILWIND_BUILD"] == "1" && Rake::Task.task_defined?("test:prepare")
  Rake::Task["test:prepare"].prerequisites.delete("tailwindcss:build")
end
