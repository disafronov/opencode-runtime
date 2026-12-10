# syntax=docker/dockerfile:1

FROM ghcr.io/astral-sh/uv:0.13.13 AS uv

FROM node:26.14.0-slim

ARG DEBIAN_FRONTEND=noninteractive

# Install system packages including Python (version provided by the base image).
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        curl \
        direnv \
        git \
        jq \
        make \
        python-is-python3 \
        python3 \
        python3-venv \
        ripgrep && \
    rm -rf /var/lib/apt/lists/*

# Place uv/uvx in a standard system location.
COPY --from=uv /uv /uvx /usr/local/bin/

ENV PATH="/home/node/bin:/home/node/.local/bin:/opt/runtime/venv/bin:/opt/runtime/node_modules/.bin:${PATH}"

WORKDIR /opt/runtime

# Install npm dependencies from manifests/lockfile (kept extensible for future deps).
# Postinstall selects the platform binary; remove unused platform packages in the same layer.
RUN --mount=type=bind,source=package.json,target=package.json \
    --mount=type=bind,source=package-lock.json,target=package-lock.json \
    --mount=type=cache,target=/root/.npm \
    npm ci --omit=dev && \
    find node_modules/@opencode -mindepth 1 -maxdepth 1 -type d -name 'cli-*' -exec rm -rf {} + && \
    check_home="$(mktemp -d)" && HOME="$check_home" opencode --version && rm -rf "$check_home"

# Install Python dependencies from manifests/lockfile into /opt/runtime/venv.
# Uses the system Python; works even when the dependency list is empty.
RUN --mount=type=bind,source=pyproject.toml,target=pyproject.toml \
    --mount=type=bind,source=uv.lock,target=uv.lock \
    --mount=type=cache,target=/root/.cache/uv \
    UV_LINK_MODE=copy \
    UV_PROJECT_ENVIRONMENT=/opt/runtime/venv \
    uv sync --locked --no-dev --no-install-project --python /usr/bin/python3

RUN mkdir -p /home/node/.config/opencode \
    /home/node/.local/share/opencode \
    /home/node/.local/state/opencode \
    /home/node/.cache/opencode \
    /home/node/.npm \
    /home/node/.cache/uv \
    && chown -R node:node /home/node \
    && chown node:node /srv

VOLUME ["/home/node/.config/opencode","/home/node/.local/share/opencode","/home/node/.local/state/opencode","/home/node/.cache/opencode","/home/node/.local","/home/node/.npm","/home/node/.cache/uv"]

ENV NPM_CONFIG_PREFIX=/home/node/.local

USER node

WORKDIR /srv

EXPOSE 4096

ENTRYPOINT ["/bin/sh", "-ec", ": \"${OPENCODE_PASSWORD:?must be set and non-empty}\"; exec /opt/runtime/node_modules/.bin/opencode \"$@\"", "--"]
CMD ["serve", "--hostname", "0.0.0.0", "--port", "4096"]
