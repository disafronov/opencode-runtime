# syntax=docker/dockerfile:1

FROM ghcr.io/astral-sh/uv:0.13.13 AS uv

FROM node:26.14.0-slim

ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        curl \
        direnv \
        git \
        jq \
        make \
        ripgrep && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /opt/runtime

COPY --from=uv /uv /uvx /opt/runtime/bin/

ENV PATH="/home/node/bin:/home/node/.local/bin:/opt/runtime/bin:/opt/runtime/.venv/bin:/opt/runtime/node_modules/.bin:${PATH}"

RUN --mount=type=bind,source=package.json,target=package.json \
    --mount=type=bind,source=package-lock.json,target=package-lock.json \
    --mount=type=cache,target=/root/.npm \
    npm ci --omit=dev

RUN --mount=type=bind,source=pyproject.toml,target=pyproject.toml \
    --mount=type=bind,source=uv.lock,target=uv.lock \
    --mount=type=bind,source=.python-version,target=.python-version \
    --mount=type=cache,target=/root/.cache/uv \
    UV_PYTHON_INSTALL_DIR=/opt/runtime/python \
    UV_LINK_MODE=copy \
    uv sync --locked --no-dev --no-install-project

# Materialize the native MCP runtime at build time; bypass the lazy Python launcher.
RUN set -eux; \
    export XDG_CACHE_HOME="$(mktemp -d)"; \
    /opt/runtime/.venv/bin/codebase-memory-mcp --version; \
    version="$(/opt/runtime/.venv/bin/python -c \
        'from importlib.metadata import version; print(version("codebase-memory-mcp"))')"; \
    install -m 0755 \
        "${XDG_CACHE_HOME}/codebase-memory-mcp/${version}/codebase-memory-mcp" \
        /opt/runtime/bin/codebase-memory-mcp; \
    rm -rf "${XDG_CACHE_HOME}"; \
    /opt/runtime/bin/codebase-memory-mcp --version

ENV NPM_CONFIG_PREFIX=/home/node/.local

RUN mkdir -p /home/node/.config/opencode && \
    chown -R node:node /home/node && \
    chown node:node /srv

USER node

WORKDIR /srv

EXPOSE 4096

ENTRYPOINT ["/bin/sh", "-ec", ": \"${OPENCODE_PASSWORD:?must be set and non-empty}\"; exec /opt/runtime/node_modules/.bin/opencode \"$@\"", "--"]
CMD ["serve", "--hostname", "0.0.0.0", "--port", "4096"]
