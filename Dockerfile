# syntax=docker/dockerfile:1
# check=error=true

# This Dockerfile is designed for production, not development. Use with Kamal or build'n'run by hand:
# docker build -t al_news .
# docker run -d -p 80:80 -e RAILS_MASTER_KEY=<value from config/master.key> --name al_news al_news

# For a containerized dev environment, see Dev Containers: https://guides.rubyonrails.org/getting_started_with_devcontainer.html

# Make sure RUBY_VERSION matches the Ruby version in .ruby-version
ARG RUBY_VERSION=4.1
FROM docker.io/library/ruby:$RUBY_VERSION-slim AS base

# Rails app lives here
WORKDIR /rails

ARG COMMIT_SHA=unknown

# Install base packages
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y curl libjemalloc2 libvips postgresql-client && \
    ln -s /usr/lib/$(uname -m)-linux-gnu/libjemalloc.so.2 /usr/local/lib/libjemalloc.so && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# Set production environment variables and enable jemalloc for reduced memory usage and latency.
ENV RAILS_ENV="production" \
    APP_REVISION="${COMMIT_SHA}" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development" \
    LD_PRELOAD="/usr/local/lib/libjemalloc.so"

# 네이티브 젬과 SPA가 같은 버전의 Rust 도구를 사용한다.
FROM docker.io/library/rust:1.100.1-slim AS rust-toolchain

# SPA(web/) 빌드. 결과 dist는 최종 이미지의 public/spa-assets로 들어간다.
# 도구 버전은 CI web job과 같다(toolchain 1.100.1, trunk 0.22.3). tailwind는 web/Trunk.toml의 [tools]대로 trunk가 받는다.
FROM rust-toolchain AS web
RUN apt-get update -qq && apt-get install --no-install-recommends -y curl ca-certificates && \
    rustup target add wasm32-unknown-unknown && \
    curl -fsSL "https://github.com/trunk-rs/trunk/releases/download/v0.22.3/trunk-$(uname -m)-unknown-linux-gnu.tar.gz" | tar -xz -C /usr/local/bin && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives
WORKDIR /web
COPY web/ ./
# trunk가 남기는 빈 잠금 파일은 공개 정적 경로에 내보내지 않는다.
RUN trunk build --release && rm -f dist/.trunk-lock

# Throw-away build stage to reduce size of final image
FROM base AS build

# Install packages needed to build gems
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libclang-dev libpq-dev libvips libyaml-dev pkg-config && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# Ruby ABI 대응 바이너리가 없을 때 Rust 네이티브 젬을 소스에서 빌드한다.
# web의 WASM 빌드 산출물·캐시는 복사하지 않고 깨끗한 호스트 툴체인만 가져온다.
COPY --from=rust-toolchain /usr/local/cargo /usr/local/cargo
COPY --from=rust-toolchain /usr/local/rustup /usr/local/rustup
ENV CARGO_HOME=/usr/local/cargo \
    RUSTUP_HOME=/usr/local/rustup \
    PATH=/usr/local/cargo/bin:$PATH
RUN rustc --version && cargo --version

# Install application gems
COPY vendor/* ./vendor/
COPY Gemfile Gemfile.lock ./

RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    # -j 1 disable parallel compilation to avoid a QEMU bug: https://github.com/rails/bootsnap/issues/495
    bundle exec bootsnap precompile -j 1 --gemfile

# Copy application code
COPY . .

RUN curl -sLo app/assets/tailwind/tw-animate.css https://raw.githubusercontent.com/Wombosvideo/tw-animate-css/refs/heads/main/src/tw-animate.css

# Precompile bootsnap code for faster boot times.
# -j 1 disable parallel compilation to avoid a QEMU bug: https://github.com/rails/bootsnap/issues/495
RUN bundle exec bootsnap precompile -j 1 app/ lib/

# Precompiling assets for production without requiring secret RAILS_MASTER_KEY
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile

# SPA 셸·자산, config/spa가 dev용 config.json을 덮어쓴다.
COPY --from=web /web/dist /rails/public/spa-assets
COPY config/spa/ /rails/public/spa-assets/


RUN rm -rf node_modules


# Final stage for app image
FROM base

# Run and own only the runtime files as a non-root user for security
RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash
USER 1000:1000

# Copy built artifacts: gems, application
COPY --chown=rails:rails --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --chown=rails:rails --from=build /rails /rails
RUN test -s /rails/public/spa-assets/index.html && grep -qF '<!--HEAD-->' /rails/public/spa-assets/index.html || (echo 'SPA 셸(public/spa-assets/index.html)이 없거나 <!--HEAD--> 마커가 없다: web stage 빌드를 확인한다' >&2 && false)
RUN test -s /rails/public/spa-assets/config.json || (echo 'SPA 설정(public/spa-assets/config.json)이 없다: config/spa 복사를 확인한다' >&2 && false)

# Entrypoint prepares the database.
ENTRYPOINT ["/rails/bin/docker-entrypoint"]

# Start server via Thruster by default, this can be overwritten at runtime
# EXPOSE 80
# CMD ["./bin/thrust", "./bin/rails", "server"]
CMD ["./bin/rails", "server"]
