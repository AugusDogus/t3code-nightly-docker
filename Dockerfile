# syntax=docker/dockerfile:1.7

# Dependabot proposes updates to the official runtime and tool images.
ARG BASE_IMAGE=node:26.12.0-bookworm-slim@sha256:298992629d69bbd5b2b03ad57094d8e4fcb3a8eeb7c4e25d29de656519568913
FROM oven/bun:1.4.2-slim@sha256:cb3bbbb08e13a4a2ff400f24c7a2a1d5efa83f6ef8544d52d95a519631e2fc61 AS bun
FROM ghcr.io/astral-sh/uv:0.12.24@sha256:3af4716e991d6956a41e573eab705d0ee08500cd829ed30293eb8472f372c65a AS uv
FROM ${BASE_IMAGE}

LABEL org.opencontainers.image.title="T3 Code Nightly"
LABEL org.opencontainers.image.description="T3 Code with persistent, user-controlled server and provider updates"
LABEL org.opencontainers.image.source="https://github.com/AugusDogus/t3code-nightly-docker"
LABEL org.opencontainers.image.licenses="MIT"

USER root
RUN apt-get update \
    && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends \
      bash ca-certificates curl dumb-init git git-lfs openssh-client \
      python3 python3-venv python3-pip build-essential cmake pkg-config \
      jq ripgrep fd-find sqlite3 rsync unzip zip procps lsof less file \
    && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      -o /usr/share/keyrings/githubcli-archive-keyring.gpg \
    && echo 'deb [arch=amd64 signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main' \
      > /etc/apt/sources.list.d/github-cli.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends gh \
    && rm -rf /var/lib/apt/lists/* \
    && ln -s /usr/bin/fdfind /usr/local/bin/fd \
    && useradd --uid 99 --gid 100 --home-dir /data/home --no-create-home --shell /bin/bash t3 \
    && mkdir -p /data/home /workspace \
    && chown -R 99:100 /data /workspace

COPY --from=bun /usr/local/bin/bun /usr/local/bin/bun
COPY --from=uv /uv /uvx /usr/local/bin/
ARG NPM_VERSION=12.2.0
ARG PNPM_VERSION=11.28.6
ARG YARN_VERSION=1.22.22
RUN ln -s /usr/local/bin/bun /usr/local/bin/bunx \
    && npm install -g --no-audit --no-fund "npm@${NPM_VERSION}" \
    && npm install -g --no-audit --no-fund "pnpm@${PNPM_VERSION}" "yarn@${YARN_VERSION}" \
    && npm cache clean --force

# Upstream publishes the self-contained CLI only as a GitHub release archive.
ARG T3_VERSION=0.1.18-nightly.20261224.6720
RUN test -n "${T3_VERSION}" \
    && mkdir /tmp/t3-archive \
    && cd /tmp/t3-archive \
    && release="https://github.com/pingdotgg/t3code/releases/download/v${T3_VERSION}" \
    && archive="t3-${T3_VERSION}-linux-x64.tar.gz" \
    && curl -fsSL --retry 3 --remote-name-all "$release/SHA256SUMS" "$release/$archive" \
    && grep -F "  $archive" SHA256SUMS | sha256sum --check --strict - \
    && tar -xzf "$archive" --no-same-owner \
    && mv t3-linux-x64 /opt/t3-seed \
    && cd / \
    && rm -rf /tmp/t3-archive \
    && /opt/t3-seed/t3 --version

ARG CODEX_VERSION=0.160.1
ARG CLAUDE_VERSION=2.1.291
ARG OPENCODE_VERSION=1.18.34
RUN NPM_CONFIG_CACHE=/tmp/t3-npm-cache npm install -g \
      --prefix /opt/t3-provider-seed \
      --no-audit --no-fund --dangerously-allow-all-scripts \
      "@openai/codex@${CODEX_VERSION}" \
      "@anthropic-ai/claude-code@${CLAUDE_VERSION}" \
      "opencode-ai@${OPENCODE_VERSION}" \
    && /opt/t3-provider-seed/bin/codex --version \
    && /opt/t3-provider-seed/bin/claude --version \
    && /opt/t3-provider-seed/bin/opencode --version \
    && rm -rf /tmp/t3-npm-cache

COPY scripts/runtime.py scripts/settings.py scripts/entrypoint.sh scripts/healthcheck.sh scripts/t3 /opt/t3-container/
RUN chmod +x /opt/t3-container/entrypoint.sh /opt/t3-container/healthcheck.sh /opt/t3-container/t3 \
    && ln -sf /opt/t3-container/t3 /usr/local/bin/t3 \
    && ln -s /opt/t3-container/t3 /opt/t3-provider-seed/bin/t3 \
    && for provider in codex claude opencode; do \
         ln -sf "/data/providers/bin/$provider" "/usr/local/bin/$provider"; \
       done

# Updates happen through T3's UI, never automatically on container startup.
LABEL org.opencontainers.image.version="${T3_VERSION}"
ENV HOME=/data/home \
    T3CODE_HOME=/data/t3 \
    CODEX_HOME=/data/codex \
    XDG_CONFIG_HOME=/data/home/.config \
    XDG_DATA_HOME=/data/home/.local/share \
    XDG_CACHE_HOME=/data/home/.cache \
    T3_WORKDIR=/workspace \
    T3_ENABLE_PROVIDER_UPDATE_CHECKS=1 \
    NPM_CONFIG_PREFIX=/data/providers \
    npm_config_prefix=/data/providers \
    NPM_CONFIG_CACHE=/data/npm-cache \
    T3_IMAGE_T3_VERSION=${T3_VERSION} \
    PATH=/data/providers/bin:/data/home/.local/bin:/usr/local/bin:/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin

USER t3
WORKDIR /workspace
EXPOSE 3773
HEALTHCHECK --interval=30s --timeout=5s --start-period=90s --retries=3 CMD ["/opt/t3-container/healthcheck.sh"]
ENTRYPOINT ["/usr/bin/dumb-init", "--single-child", "--", "/opt/t3-container/entrypoint.sh"]
CMD []
