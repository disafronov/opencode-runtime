# OpenCode runtime + code-server + Git authorization proxy

Requires rootful Docker Engine 29.5 or newer (file subpath mount fix: https://github.com/moby/moby/issues/52546) and Docker Compose with volume.subpath support.

Keep your existing OpenCode configuration files under `config/opencode/` (mounted read-only as `/home/node/.config/opencode` in the `opencode` service). Preserve the `workspace` and `opencode-home` named volume (mounted at `/home/node`); do not run `docker compose down -v` unless you intend to remove persisted runtime data.

## OpenCode configuration

Place user OpenCode configuration files in `config/opencode/` (for example `opencode.jsonc`, `dcp.jsonc`, agent/skill/plugin config files and directories). The whole directory is bind-mounted read-only into the container, so adding new config files does not require new Compose mounts.

Migration from the previous layout: move `config/opencode.jsonc` and `config/dcp.jsonc` into `config/opencode/` (keep file contents unchanged; do not overwrite existing destination files). Do not move `config/git-auth.conf` or other component configs.

The `config/opencode/` directory is read-only at runtime. Writable OpenCode runtime data is persisted in the `opencode-home` named volume mounted at `/home/node` (with `./config/opencode` bound read-only over `/home/node/.config/opencode`), not in the read-only config bind.

## Environment

Create `.env`, `.opencode.env` and `.code-server.env` from the corresponding examples (`.env.example`, `.opencode.env.example`, `.code-server.env.example`), merging existing values instead of overwriting them. Make them private (`chmod 600`). Set unique nonempty passwords in the two service files. Move the existing OpenCode-specific environment variables from `.env` into `.opencode.env`. Do not put Git PATs into either service env file.

`.env` is used for Compose interpolation only (not passed into containers). `OPENCODE_RUNTIME_VERSION` controls the OpenCode image tag (default: `latest`, stable releases only). Set it to a specific version (for example `1.1.1`) to pin, or to a published prerelease tag when needed; clear or set back to `latest` to return to the default update flow.

Local environment files and configuration secrets are ignored by Git and excluded from the build context.

## Git secret

Create `config/git-auth.conf` from `config/git-auth.conf.example` and make it private (`chmod 600 config/git-auth.conf`). The file is mounted as a Docker Compose file secret (`/run/secrets/git-auth`) only into `kleidophoros`; it is not passed to `opencode` or `code-server`.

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

Kleidophoros 2.0.1 treats a missing, empty, or whitespace-only `git-auth` file as "Git not configured". A non-empty valid configuration enables Git; a non-empty invalid configuration is an explicit startup error. This Compose file mounts `git-auth` as a file-based secret, so the source file must exist; to disable Git declaratively, keep `config/git-auth.conf` present but empty (or whitespace-only).

Migration from the old `GIT_AUTH_CONFIG` mechanism: move entries into `config/git-auth.conf` in this format, remove `GIT_AUTH_CONFIG` from `.env`, and keep the secret file private (`chmod 600`).

## MCP secret

Create `config/mcp-auth.json` from `config/mcp-auth.json.example` and make it private (`chmod 600 config/mcp-auth.json`). The file is mounted as a Docker Compose file secret (`/run/secrets/mcp-auth`) only into `kleidophoros`; it is not passed to `opencode` or `code-server`.

The example shows the official GitHub MCP endpoint with a Bearer PAT. Replace it with your own MCP server configuration as needed; do not add MCP servers you do not use.

```json
{
  "github": {
    "url": "https://api.githubcopilot.com/mcp/",
    "headers": {
      "Authorization": "Bearer <github-pat>"
    }
  }
}
```

You can use the same GitHub PAT for Git and GitHub MCP. The formats differ: Git uses a `Basic` value in `config/git-auth.conf` (Base64 of `username:PAT`), while GitHub MCP uses a `Bearer` token in `config/mcp-auth.json`. Keep the PAT restricted and do not put it into `.opencode.env`, `.code-server.env`, or OpenCode config.

Kleidophoros 2.0.1 treats a missing, empty, or whitespace-only `mcp-auth` file as "MCP not configured". A non-empty valid configuration enables MCP; a non-empty invalid configuration is an explicit startup error. This Compose file mounts `mcp-auth` as a file-based secret, so the source file must exist; to disable MCP declaratively, keep `config/mcp-auth.json` present but empty (or whitespace-only).

The `kleidophoros` service runs the published Kleidophoros image. At container startup it reads mounted secrets (`/run/secrets/git-auth` and `/run/secrets/mcp-auth`) and generates `/srv/gitconfig` (Git `insteadOf` rewrites) and Nginx config. An empty or whitespace-only secret file disables the corresponding functionality. If both are disabled, Kleidophoros starts in a safe no-op mode (healthcheck works, no Git/MCP routes). The existing `git-config` volume is mounted at `/srv`; `opencode` and `code-server` mount the generated file read-only at `/etc/gitconfig` via a volume subpath. The proxy root filesystem is read-only; `/run` and `/var/cache/nginx` are tmpfs. No separate init container is used.

## Start and verify

When upgrading from the former `proxy` service, run `docker compose up -d --remove-orphans --force-recreate` to remove the old container and refresh client Git configuration. Preserve the existing named volumes.

For existing deployments, ensure `config/mcp-auth.json` exists before recreating services (Docker Compose file secrets require the source file). To keep MCP disabled, create an empty `config/mcp-auth.json` (`touch config/mcp-auth.json && chmod 600 config/mcp-auth.json`); to enable MCP, create it from `config/mcp-auth.json.example` and fill in your configuration. This preserves the existing named volumes and runtime data; do not run `docker compose down -v` unless you intend to discard persisted runtime data.

Git Smart HTTP is served internally at `http://kleidophoros:8080/git/<hostname>/...`. Canonical Git remotes stay unchanged; system Git configuration rewrites supported upstream URLs automatically.

Initial start (also works with an empty `git-config` volume):

```sh
docker compose config --quiet
docker compose pull
docker compose up -d
docker compose exec kleidophoros nginx -t
docker compose exec kleidophoros stat -c '%u:%g %a' /run/secrets/git-auth
docker compose exec kleidophoros stat -c '%u:%g %a' /run/secrets/mcp-auth
```

For a rootful Docker Engine, use a private host secret (mode 0600). File-based Compose secrets retain host ownership and mode.

`opencode` and `code-server` wait for the `kleidophoros` healthcheck (`service_healthy`), which confirms the proxy is listening and `/srv/gitconfig` was generated.

After changing `config/git-auth.conf` or `config/mcp-auth.json`, recreate the proxy so configuration is regenerated. Because Kleidophoros atomically replaces `/srv/gitconfig`, clients may keep the old file through an existing `/etc/gitconfig` file subpath mount; recreate clients as well:

```sh
docker compose up -d --force-recreate kleidophoros opencode code-server
```

OpenCode: http://127.0.0.1:4096 (username `opencode`, password `OPENCODE_PASSWORD`). Native pairing/session tokens remain enabled. code-server: http://127.0.0.1:8080 (password `PASSWORD`). Both ports default to loopback; use TLS and appropriate external access controls for remote access.

```sh
for service in opencode code-server; do
    docker compose exec "$service" git config --system --list
    docker compose exec "$service" git ls-remote --get-url https://github.com/OWNER/REPO.git
    docker compose exec "$service" git ls-remote https://github.com/OWNER/REPO.git HEAD
    docker compose exec "$service" sh -c 'test ! -e /run/secrets/git-auth && test ! -e /run/secrets/mcp-auth'
done
docker compose exec opencode sh -c 'command -v node npm npx python python3 uv uvx opencode'
docker compose exec opencode sh -c 'python3 --version && python --version && python3 -m venv --help >/dev/null'

# MCP proxy route is reachable from the client container (HTTP status from upstream/proxy).
docker compose exec opencode sh -c "curl -sS -o /dev/null -w '%{http_code}\\n' http://kleidophoros:8080/mcp/github"
```

## Runtime image

The image provides a generic OpenCode runtime, not a fixed MCP/plugin bundle.

- System packages (including `python3`, `python3-venv`, and the `python` command) are installed via the base image package manager.
- `uv` and `uvx` are installed in `/usr/local/bin`.
- npm dependencies are installed at build time into `/opt/runtime/node_modules` from `package.json`/`package-lock.json`.
- Python dependencies are installed at build time into `/opt/runtime/venv` from `pyproject.toml`/`uv.lock` using the system Python (`UV_PROJECT_ENVIRONMENT=/opt/runtime/venv uv sync --locked --no-dev --no-install-project --python /usr/bin/python3`). The mechanism remains usable when the dependency list is empty.
- User-installed tools remain available through `/home/node/bin` and `/home/node/.local/bin` (`NPM_CONFIG_PREFIX=/home/node/.local`).

## MCP servers and plugins

Specific MCP servers and plugins are defined by OpenCode configuration, not by the image.

### Remote MCP through Kleidophoros

Kleidophoros can proxy remote MCP Streamable HTTP servers and inject upstream credentials. The MCP client config in OpenCode points to the local proxy route and does not contain the upstream token. Disable OAuth for proxy-injected routes.

Example (`config/opencode/opencode.jsonc`, remote GitHub MCP through the local proxy):

```jsonc
{
  "mcp": {
    "servers": {
      "github": {
        "type": "remote",
        "url": "http://kleidophoros:8080/mcp/github",
        "oauth": false
      }
    }
  }
}
```

The route name (`github`) must match the key in `config/mcp-auth.json`. Add or replace MCP servers by editing your own `mcp-auth.json`; this repository does not require a specific MCP server set.

### Local MCP servers

Local MCP servers can be started with standard OpenCode local MCP configuration using `uvx` or `npx`. Package downloads happen on demand and use writable caches under `/home/node` in the `opencode-home` volume; no writes to system directories are required.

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

The compatible system Python is used when it satisfies package requirements, so no interpreter re-download is expected for compatible packages. If a package requires a different Python version, `uv` may download it into its standard user cache under `/home/node` in the `opencode-home` volume. On first cold start `uvx` downloads packages (and Codebase Memory MCP downloads its native binary); warm starts reuse caches.

## Migration

- Pull the published image and recreate services: `docker compose pull && docker compose up -d`. To roll back, set `OPENCODE_RUNTIME_VERSION` to a previous version and run `docker compose up -d`.
- Update existing OpenCode configs that reference the old baked binary or `/opt/runtime/bin/codebase-memory-mcp` to a standard local MCP command (see examples above). Preserve the named volumes listed above to keep caches, state, and local installs.
- If OpenCode configuration changed, recreate the `opencode` service. Preserve `workspace` and the `opencode-home` volume; do not run `docker compose down -v` unless you intend to discard persisted runtime data.

## Scope

- `opencode` uses the published GHCR image (`ghcr.io/disafronov/opencode-runtime`). By default it follows `latest` (stable releases); set `OPENCODE_RUNTIME_VERSION` in `.env` to pin a specific stable or prerelease version. The Git proxy (`ghcr.io/disafronov/kleidophoros`) and code-server use pinned upstream image tags maintained by Dependabot. `opencode-runtime` is intentionally excluded from Dependabot docker-compose updates to avoid a release/update loop.
- OpenCode has a separate home, no SSH client installed explicitly, read-only root, dropped capabilities and executable `/tmp`. code-server has its own home and a shared `/srv` workspace; no additional hardening is imposed on it. Do not share trusted credentials through the workspace.
- The proxy does not publish a host port; any client able to reach it can use its configured Git and MCP permissions. `insteadOf` is routing convenience, not a security boundary. Direct egress is not blocked; Git branch restrictions belong at the upstream. Git support is Smart HTTP only; no REST API, Git LFS or arbitrary upstream routing. MCP support is limited to explicitly configured Streamable HTTP routes.
- Docker is required for deployment and runtime verification. Image build is a developer/CI workflow (see `Dockerfile` and the GitHub Actions workflow). Do not print the actual secret or use `nginx -T` on a live instance when sharing diagnostic output.
