# syntax=docker/dockerfile:1
# check=error=true

# =============================================================================
# Vulcan Multi-Stage Dockerfile
# =============================================================================
# Supports multiple build targets:
#   - development: Full dev environment with all dependencies
#   - production:  Optimized production image (default)
#
# Build commands:
#   docker build -t vulcan:dev --target development .
#   docker build -t vulcan:prod --target production .
#
# Multi-arch support (amd64/arm64):
#   docker buildx build --platform linux/amd64,linux/arm64 --target production -t vulcan:prod .
# =============================================================================

# Toolchain pins. Developers and CI install Ruby, Node and Yarn with mise, and
# mise.lock records each release and its checksums; every value below must
# match it (spec/config/toolchain_version_consistency_spec.rb fails otherwise).
# Ruby is compiled here rather than installed by mise because the image's Ruby
# must link the base image's OpenSSL (see build-base).
ARG RUBY_VERSION=3.4.13
# Upstream SHA256 from https://www.ruby-lang.org/en/news/<release>/
# 3.4.13 (2026-11-18) is the current patch release on the 3.4 series. Checked
# against the release tarball rather than carried over from the previous pin:
# it ships erb 4.0.4.1 as a default gem (CVE-2026-41316) and net-imap 0.5.15
# as a bundled gem, so the ruby-layer gem findings stay closed.
ARG RUBY_SHA256=d0d3bf3dd8c224a3c3b7ecd816a0f1b2cbcf4f87b5afcbdbe91d3fef177f351a
ARG NODE_VERSION=24.22.2
# SHA256 of node-v<version>-linux-<x64|arm64>.tar.gz, as mise.lock records them.
ARG NODE_SHA256_AMD64=361718c444e49af2ca5a110c83ba6a8901143f23ab285ebbef0341f391f482a9
ARG NODE_SHA256_ARM64=95c264150aceb7f3437a29fd6984924f5f8d1511ea3cbd6c508b83f6c555dae2
# Yarn is package.json's packageManager release, installed from the same
# checksummed file mise uses rather than downloaded unverified by corepack.
# Not named YARN_*: Yarn reads every YARN_* variable in its environment as a
# setting and refuses to run on an unknown one, and these reach later stages.
ARG YARNPKG_VERSION=4.18.1
ARG YARNPKG_SHA256=a28ad591febb769f939c11f82f89bacad0b0fac0c884d3b78fa2aaaee970907e

# =============================================================================
# BASE STAGE - Common foundation for all stages
# =============================================================================
FROM registry.access.redhat.com/ubi9/ubi-minimal:9.8@sha256:bba2b4bbf0ed15cfe7dd72a1e17ae7d2015a141f306b304e1a2785c41400e39c AS base

USER 0

# UBI9 ships curl-minimal preinstalled; installing curl would conflict.
# The HEALTHCHECK below relies on curl-minimal.
# libpq (postgresql-libs) is enough at runtime — the pg gem links against
# it but the full postgresql client binaries are only needed at build time.
RUN microdnf update -y && \
    microdnf install -y \
      ca-certificates \
      glibc-langpack-en \
      libffi \
      libpq \
      libyaml \
      openssl \
      readline \
      shadow-utils \
      zlib && \
    microdnf clean all

RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash

RUN mkdir -p /rails /usr/local/bundle && \
    chown -R 1000:0 /rails /usr/local/bundle && \
    chmod -R g=u /rails /usr/local/bundle
WORKDIR /rails

# Optional custom-CA injection: drop PEM/CRT files into ./certs/ and they
# get imported into the system trust store. The COPY always succeeds because
# certs/ contains at least README.md (tracked in git); the RUN strips it
# before update-ca-trust so only real certs are imported.
COPY certs/ /etc/pki/ca-trust/source/anchors/
RUN rm -f /etc/pki/ca-trust/source/anchors/README.md && \
    update-ca-trust && \
    rm -f /etc/pki/ca-trust/source/anchors/*

ENV LANG="en_US.UTF-8" \
    LC_ALL="en_US.UTF-8" \
    MALLOC_ARENA_MAX="2" \
    HOME="/rails" \
    NODE_EXTRA_CA_CERTS="/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem" \
    BUNDLE_USER_HOME="/usr/local/bundle" \
    BUNDLE_APP_CONFIG="/usr/local/bundle" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_BIN="/usr/local/bundle/bin" \
    GEM_HOME="/usr/local/bundle" \
    PATH="/usr/local/bundle/bin:/usr/local/bin:${PATH}"

USER 1000

# =============================================================================
# BUILD-BASE STAGE - Build tools + Node.js (shared by build and development)
# =============================================================================
FROM base AS build-base

ARG RUBY_VERSION
ARG RUBY_SHA256

USER 0

# rust is required by Ruby's YJIT JIT compiler (--enable-yjit at configure time).
# Not needed by any gem. Only present in build-base; not copied to production.
RUN microdnf update -y && \
    microdnf install -y \
      autoconf \
      bzip2 \
      findutils \
      gcc \
      gcc-c++ \
      git \
      gmp-devel \
      gzip \
      libffi-devel \
      libyaml-devel \
      make \
      openssl-devel \
      patch \
      perl \
      postgresql-devel \
      rust \
      tar \
      xz \
      xz-devel \
      zlib-devel && \
    microdnf clean all
# findutils, tar, xz are kept here (build-time only) and intentionally
# excluded from the base stage — they're not needed at runtime.

# `gem update --system` upgrades RubyGems and its bundled Bundler together
# (they release in lockstep). Bundler then runs the version recorded in
# Gemfile.lock's BUNDLED WITH, so the lockfile is the only Bundler pin.
RUN curl -fsSL --proto '=https' --proto-redir '=https' https://cache.ruby-lang.org/pub/ruby/${RUBY_VERSION%.*}/ruby-${RUBY_VERSION}.tar.gz -o /tmp/ruby.tar.gz && \
    echo "${RUBY_SHA256}  /tmp/ruby.tar.gz" | sha256sum -c - && \
    tar --no-same-owner -xzf /tmp/ruby.tar.gz -C /tmp && \
    cd /tmp/ruby-${RUBY_VERSION} && \
    ./configure --prefix=/usr/local \
      --disable-install-doc \
      --enable-yjit && \
    make -j"$(nproc)" && \
    make install && \
    gem update --system --no-document && \
    chown -R 1000:0 /usr/local/bundle && \
    chmod -R g=u /usr/local/bundle && \
    cd /tmp && \
    rm -rf /tmp/ruby-${RUBY_VERSION} /tmp/ruby.tar.gz && \
    ruby --version && \
    bundle --version

# jemalloc — UBI doesn't ship it; compile from source for ~20-30% memory savings.
ARG JEMALLOC_VERSION=5.3.0
ARG JEMALLOC_SHA256=2db82d1e7119df3e71b7640219b6dfe84789bc0537983c3b7ac4f7189aecfeaa
RUN curl -fsSL --proto '=https' --proto-redir '=https' https://github.com/jemalloc/jemalloc/releases/download/${JEMALLOC_VERSION}/jemalloc-${JEMALLOC_VERSION}.tar.bz2 \
      -o /tmp/jemalloc.tar.bz2 && \
    echo "${JEMALLOC_SHA256}  /tmp/jemalloc.tar.bz2" | sha256sum -c - && \
    tar --no-same-owner -xjf /tmp/jemalloc.tar.bz2 -C /tmp && \
    cd /tmp/jemalloc-${JEMALLOC_VERSION} && \
    ./configure --prefix=/usr/local && \
    make -j"$(nproc)" && \
    make install && \
    rm -rf /tmp/jemalloc* && \
    ldconfig

# Node.js is installed to /opt/node, not /usr/local, so the production
# stage's `COPY --from=build /usr/local /usr/local` doesn't drag a Node
# runtime into the final image. Asset compilation is build-stage-only.
# Yarn goes in the same directory, so it leaves with Node.
ARG NODE_VERSION
ARG NODE_SHA256_AMD64
ARG NODE_SHA256_ARM64
ARG YARNPKG_VERSION
ARG YARNPKG_SHA256
ARG TARGETARCH
ENV PATH="/opt/node/bin:${PATH}"
RUN set -eu; \
    case "$TARGETARCH" in \
      amd64) node_arch=x64; node_sha256="$NODE_SHA256_AMD64" ;; \
      arm64) node_arch=arm64; node_sha256="$NODE_SHA256_ARM64" ;; \
      *) echo "Unsupported TARGETARCH: $TARGETARCH" >&2; exit 1 ;; \
    esac; \
    curl -fsSL --proto '=https' --proto-redir '=https' "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${node_arch}.tar.gz" -o /tmp/node.tar.gz; \
    echo "${node_sha256}  /tmp/node.tar.gz" | sha256sum -c -; \
    mkdir -p /opt/node; \
    tar --no-same-owner -xzf /tmp/node.tar.gz -C /opt/node --strip-components=1; \
    rm -f /tmp/node.tar.gz; \
    curl -fsSL --proto '=https' --proto-redir '=https' "https://repo.yarnpkg.com/${YARNPKG_VERSION}/packages/yarnpkg-cli/bin/yarn.js" -o /tmp/yarn.js; \
    echo "${YARNPKG_SHA256}  /tmp/yarn.js" | sha256sum -c -; \
    install -m 755 /tmp/yarn.js /opt/node/bin/yarn; \
    rm -f /tmp/yarn.js; \
    node --version; \
    yarn --version

USER 1000

# =============================================================================
# BUILD STAGE - Compile gems and assets (for production)
# =============================================================================
FROM build-base AS build

# NODE_ENV is intentionally NOT set: yarn skips devDependencies when
# NODE_ENV=production, but we need esbuild/sass-plugin to build assets.
ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_WITHOUT="development:test"

COPY --chown=1000:0 . .

RUN --mount=type=cache,target=/usr/local/bundle/cache,uid=1000 \
    bundle install && \
    rm -rf "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    bundle exec bootsnap precompile --gemfile

# Yarn 4 installs devDependencies unless told otherwise, and --immutable fails
# if yarn.lock would change, as in CI. Its package cache lives under the
# global folder, so that is what the cache mount holds.
RUN --mount=type=cache,target=/tmp/.yarn-cache,uid=1000 \
    YARN_GLOBAL_FOLDER=/tmp/.yarn-cache YARN_HTTP_TIMEOUT=100000 yarn install --immutable

# Strip build-only inputs from the application tree. One thing under docs/ is
# read at runtime and must survive: the documentation site that asset
# precompilation just built. Everything else — the website sources (including
# the DISA process pages, which ship only as built HTML), the documentation
# build's own dependencies, and its cache — exists only to produce that build.
# Deleting the built site here would be invisible in CI and would 404 every
# documentation request in the released image.
#
# `set -eu` is load-bearing. This was previously an `&&` chain ending in
# `|| true`, and `||` binds looser than `&&`, so that tolerance applied to the
# WHOLE chain: asset precompilation could fail and the image still built
# successfully, shipping without assets. Failures must abort the build.
RUN set -eu; \
    bundle exec bootsnap precompile app/ lib/; \
    SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile; \
    rm -rf \
    node_modules \
    .cache \
    tmp/cache \
    app/assets \
    vendor/assets \
    spec \
    test \
    .git \
    .yarn \
    .yarnrc.yml \
    .nvmrc \
    .browserslistrc \
    yarn.lock \
    package.json \
    esbuild.config.js; \
    find docs -mindepth 1 -maxdepth 1 ! -name .vitepress -exec rm -rf {} +; \
    find docs/.vitepress -mindepth 1 -maxdepth 1 ! -name dist -exec rm -rf {} +; \
    if [ -d public/assets ]; then find public/assets -name '*.map' -delete; fi; \
    find "${BUNDLE_PATH}" \( -name '*.o' -o -name '*.c' -o -name '*.h' \) -delete; \
    find /rails -type f ! -path '/rails/bin/*' -exec chmod 440 {} +; \
    find /rails/bin -type f -exec chmod 550 {} +; \
    find /rails -type d -exec chmod 550 {} +

# Strip /usr/local build-only artifacts so production COPY gets a lean tree.
# Needs root — /usr/local/share/man, /usr/local/include, etc. are root-owned
# from the Ruby + jemalloc `make install` in build-base.
# Node is already at /opt/node (not copied to production). jemalloc .so stays.
USER 0
# Same `set -eu` reasoning as the build-stage cleanup: the previous form ended
# each find with `|| true`, which applied to everything before it in the chain.
RUN set -eu; \
    rm -rf /usr/local/include \
           /usr/local/share/man /usr/local/share/doc /usr/local/share/ri \
           /usr/local/lib/pkgconfig; \
    find /usr/local/lib -name '*.a' -delete; \
    find /usr/local -name '*.o' -delete; \
    ldconfig
USER 1000

# =============================================================================
# DEVELOPMENT STAGE - Full development environment
# =============================================================================
FROM build-base AS development

ENV RAILS_ENV="development" \
    BUNDLE_WITHOUT="" \
    BUNDLE_DEPLOYMENT="0" \
    LD_PRELOAD="/usr/local/lib/libjemalloc.so"

COPY --chown=1000:0 Gemfile Gemfile.lock package.json yarn.lock .yarnrc.yml esbuild.config.js ./
RUN bundle install
RUN yarn install --immutable

COPY --chown=1000:0 . .

EXPOSE 3000

CMD ["bundle", "exec", "rails", "server", "-b", "0.0.0.0"]

# =============================================================================
# PRODUCTION STAGE - Optimized for deployment (default)
# =============================================================================
FROM base AS production

USER 0

# RAILS_LOG_TO_STDOUT and RAILS_SERVE_STATIC_FILES are deliberately absent:
# config/environments/production.rb assigns the stdout logger unconditionally
# and Rails 8 serves static files by default, so nothing reads either name.
ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_WITHOUT="development:test" \
    LD_PRELOAD="/usr/local/lib/libjemalloc.so" \
    RUBY_YJIT_ENABLE="1"

# /opt/node is intentionally NOT copied — production has no Node runtime.
COPY --from=build /usr/local /usr/local
COPY --from=build /rails /rails

RUN mkdir -p db log storage tmp && \
    chown -R rails:rails db log storage tmp && \
    chmod -R u+w db log storage tmp && \
    rm -rf "${BUNDLE_PATH}"/ruby/*/cache \
           "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git

USER 1000:1000

HEALTHCHECK --interval=30s --timeout=3s --start-period=30s --retries=3 \
  CMD curl -f http://localhost:3000/up || exit 1

EXPOSE 3000

# Entrypoint handles db:prepare on server start (Rails standard pattern)
ENTRYPOINT ["/rails/bin/docker-entrypoint"]

CMD ["bundle", "exec", "rails", "server", "-b", "0.0.0.0"]
