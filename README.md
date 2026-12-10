# OpenCode runtime + code-server + Git authorization proxy

Requires rootful Docker Engine 29.5 or newer (file subpath mount fix: https://github.com/moby/moby/issues/52546) and Docker Compose with volume.subpath support.

Keep your existing OpenCode configuration files under `config/opencode/` (mounted read-only as `/home/node/.config/opencode` in the `opencode` service). Preserve the `home` and `workspace` volumes; do not run `docker compose down -v`.

## OpenCode configuration

Place user OpenCode configuration files in `config/opencode/` (for example `opencode.jsonc`, `dcp.jsonc`, agent/skill/plugin config files and directories). The whole directory is bind-mounted read-only into the container, so adding new config files does not require new Compose mounts.

Migration from the previous layout: move `config/opencode.jsonc` and `config/dcp.jsonc` into `config/opencode/` (keep file contents unchanged; do not overwrite existing destination files). Do not move `config/git-auth.conf` or other component configs.

The `config/opencode/` directory is read-only at runtime. Writable OpenCode runtime data (cache, installed npm plugins, sessions, user tooling) stays in the existing `home` volume (`/home/node`), not in `config/opencode/`.

## Environment

Create `.env`, `.opencode.env` and `.code-server.env` from the corresponding examples (`.env.example`, `.opencode.env.example`, `.code-server.env.example`), merging existing values instead of overwriting them. Make them private (`chmod 600`). Set unique nonempty passwords in the two service files. Move the existing OpenCode-specific environment variables from `.env` into `.opencode.env`. Do not put Git PATs into either service env file.

`.env` is used for Compose interpolation only (not passed into containers). `OPENCODE_RUNTIME_VERSION` controls the OpenCode image tag (default: `latest`, stable releases only). Set it to a specific version (for example `1.1.1`) to pin, or to a published prerelease tag when needed; clear or set back to `latest` to return to the default update flow.

Local environment files and configuration secrets are ignored by Git and excluded from the build context.

## Git secret

Create `config/git-auth.conf` from `config/git-auth.conf.example` and make it private (`chmod 600 config/git-auth.conf`). The file is mounted as a Docker Compose file secret (`/run/secrets/git-auth`) only into `config-init` and `proxy`; it is not passed to `opencode` or `code-server`.

Format (one entry per line, lowercase hostname, quoted value, trailing `;`):

```text
# github.com "Basic BASE64_USERNAME_AND_PAT";
github.com "Basic <base64>";
# anonymous upstream:
# git.example.org "";
```

Generate the Basic header value without putting the PAT in shell command history (Bash):

```bash
read -r -p 'Git username: ' git_user
read -r -s -p 'Git PAT: ' git_pat; printf '\n'
printf 'Basic %s\n' "$(printf '%s:%s' "$git_user" "$git_pat" | base64 -w0)"
unset git_user git_pat
```

Use separate restricted PATs. Each entry must have a unique lowercase DNS hostname and either a quoted `Basic ...` header or an empty quoted value for an explicitly anonymous upstream. Unlisted hosts are not proxied.

Migration from the old `GIT_AUTH_CONFIG` mechanism: move entries into `config/git-auth.conf` in this format, remove `GIT_AUTH_CONFIG` from `.env`, and keep the secret file private (`chmod 600`).

The network-isolated `config-init` service reads the secret and the read-only templates in `templates/`, then generates Git and Nginx configuration in separate named volumes. Preserve the required substitution markers `@@URLS@@` and `@@LOCATIONS@@`, each exactly once. Credentials are not written to either generated file. Both Git clients mount the generated file directly at `/etc/gitconfig` using read-only volume subpath mounts. The standard Nginx master reads the secret as root; its root filesystem is read-only. Old local `config/gitconfig` and `config/git-proxy.conf` are no longer used.

## Start and verify

Git Smart HTTP is served internally at `http://proxy:8080/git/<hostname>/...`. Canonical Git remotes stay unchanged; system Git configuration rewrites supported upstream URLs automatically. When migrating from the former `git-proxy` service, stop the old stack with `docker compose down --remove-orphans` (without `-v`) and start the new stack to remove the old proxy and remount the generated Git configuration.

```sh
docker compose config --quiet
docker compose pull
docker compose up -d
docker compose exec proxy nginx -t
docker compose exec proxy stat -c '%u:%g %a' /run/secrets/git-auth
```

For a rootful Docker Engine, use a private host secret (mode 0600). File-based Compose secrets retain host ownership and mode.

After changing the secret or templates, stop the consumers and recreate the init service and consumers so both configurations are regenerated before they start:

```sh
docker compose stop opencode code-server proxy
docker compose up -d --force-recreate config-init proxy opencode code-server
```

OpenCode: http://127.0.0.1:4096 (username `opencode`, password `OPENCODE_PASSWORD`). Native pairing/session tokens remain enabled. code-server: http://127.0.0.1:8080 (password `PASSWORD`). Both ports default to loopback; use TLS and appropriate external access controls for remote access.

```sh
for service in opencode code-server; do
    docker compose exec "$service" git config --system --list
    docker compose exec "$service" git ls-remote --get-url https://github.com/OWNER/REPO.git
    docker compose exec "$service" git ls-remote https://github.com/OWNER/REPO.git HEAD
    docker compose exec "$service" sh -c 'test ! -e /run/secrets/git-auth'
done
docker compose exec opencode sh -c 'command -v node npm npx python python3 uv uvx opencode'
docker compose exec opencode sh -c 'python3 --version && python --version && python3 -m venv --help >/dev/null'
```

## Runtime image

The image provides a generic OpenCode runtime, not a fixed MCP/plugin bundle.

- System packages (including `python3`, `python3-venv`, and the `python` command) are installed via the base image package manager.
- `uv` and `uvx` are installed in `/usr/local/bin`.
- npm dependencies are installed at build time into `/opt/runtime/node_modules` from `package.json`/`package-lock.json`.
- Python dependencies are installed at build time into `/opt/runtime/venv` from `pyproject.toml`/`uv.lock` using the system Python (`UV_PROJECT_ENVIRONMENT=/opt/runtime/venv uv sync --locked --no-dev --no-install-project --python /usr/bin/python3`). The mechanism remains usable when the dependency list is empty.
- User-installed tools remain available through `/home/node/bin` and `/home/node/.local/bin` (`NPM_CONFIG_PREFIX=/home/node/.local`).

## MCP servers and plugins

Specific MCP servers and plugins are defined by OpenCode configuration, not by the image. Local MCP servers can be started with standard OpenCode local MCP configuration using `uvx` or `npx`. Package downloads happen on demand and use writable caches in the existing home volume; no writes to system directories are required.

Examples (previously baked servers, run via `uvx`):

```jsonc
"mcp": {
  "servers": {
    "codebase-memory": {
      "type": "local",
      "command": ["uvx", "--from", "codebase-memory-mcp==0.12.1", "codebase-memory-mcp"],
      "disabled": false
    },
    "memoir": {
      "type": "local",
      "command": ["uvx", "--from", "memoir-ai[mcp]==0.2.9", "memoir-mcp"],
      "disabled": false
    }
  }
}
```

The compatible system Python is used when it satisfies package requirements, so no interpreter re-download is expected for compatible packages. If a package requires a different Python version, `uv` may download it into its standard user cache under the home volume. On first cold start `uvx` downloads packages (and Codebase Memory MCP downloads its native binary); warm starts reuse caches.

## Migration

- Pull the published image and recreate services: `docker compose pull && docker compose up -d`. To roll back, set `OPENCODE_RUNTIME_VERSION` to a previous version and run `docker compose up -d`.
- Update existing OpenCode configs that reference the old baked binary or `/opt/runtime/bin/codebase-memory-mcp` to a standard local MCP command (see examples above). Keep the existing `home` volume to preserve caches and OpenCode-installed plugins.
- If OpenCode configuration changed, recreate the `opencode` service. Preserve `home` and `workspace` volumes; do not run `docker compose down -v`.

## Scope

- `opencode` uses the published GHCR image (`ghcr.io/disafronov/opencode-runtime`). By default it follows `latest` (stable releases); set `OPENCODE_RUNTIME_VERSION` in `.env` to pin a specific stable or prerelease version. The init job, code-server and Nginx use pinned upstream image tags maintained by Dependabot. `opencode-runtime` is intentionally excluded from Dependabot docker-compose updates to avoid a release/update loop.
- OpenCode has a separate home, no SSH client installed explicitly, read-only root, dropped capabilities and executable `/tmp`. code-server has its own home and a shared `/srv` workspace; no additional hardening is imposed on it. Do not share trusted credentials through the workspace.
- The proxy does not publish a host port; any client able to reach it can use its Git permissions. `insteadOf` is routing convenience, not a security boundary. Direct egress is not blocked; Git branch restrictions belong at the upstream. Git Smart HTTP only; no REST API, Git LFS or arbitrary upstream routing.
- Docker is required for deployment and runtime verification. Image build is a developer/CI workflow (see `Dockerfile` and the GitHub Actions workflow). Do not print the actual secret or use `nginx -T` on a live instance when sharing diagnostic output.
