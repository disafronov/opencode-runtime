# OpenCode runtime + code-server + Git authorization proxy

Requires rootful Docker Engine 29.5 or newer (file subpath mount fix: https://github.com/moby/moby/issues/52546) and Docker Compose with volume.subpath support.

Keep your existing `config/opencode.jsonc` and `config/dcp.jsonc`. Preserve the `home` and `workspace` volumes; do not run `docker compose down -v`.

## Environment

Create `.env`, `.env.opencode` and `.env.code-server` from the corresponding examples, merging existing values instead of overwriting them. Make them private (`chmod 600`). Set unique nonempty passwords in the two service files. Move the existing OpenCode-specific environment variables from `.env` into `.env.opencode`. Do not put Git PATs into either service env file.

Local environment files and configuration secrets are ignored by Git and excluded from the build context.

## Git secret

In `.env`, uncomment the relevant entry in `GIT_AUTH_CONFIG` and replace the placeholder with Base64 of `username:PAT`. Generate it without putting the PAT in the shell command history (Bash):

```bash
read -r -p 'Git username: ' git_user
read -r -s -p 'Git PAT: ' git_pat; printf '\n'
printf '%s:%s' "$git_user" "$git_pat" | base64 -w0; printf '\n'
unset git_user git_pat
```

The resulting string is itself a secret. Use separate restricted PATs. Each entry must have a unique lowercase DNS hostname and a quoted Basic header, or an empty quoted value for an explicitly anonymous upstream. Unlisted hosts are not proxied. Remove the old `GIT_AUTH_CONFIG` from `.env` when migrating.

The network-isolated `config-init` service reads the secret and the read-only templates in `templates/`, then generates Git and Nginx configuration in separate named volumes. Preserve the required substitution markers `@@URLS@@` and `@@LOCATIONS@@`, each exactly once. Credentials are not written to either generated file. Both Git clients mount the generated file directly at `/etc/gitconfig` using read-only volume subpath mounts. Only `config-init` and `proxy` receive the file-based secret. The standard Nginx master reads it as root; its root filesystem is read-only. Old local `config/gitconfig` and `config/git-proxy.conf` are no longer used.

## Start and verify

Git Smart HTTP is served internally at `http://proxy:8080/git/<hostname>/...`. Canonical Git remotes stay unchanged; system Git configuration rewrites supported upstream URLs automatically. When migrating from the former `git-proxy` service, stop the old stack with `docker compose down --remove-orphans` (without `-v`) and start the new stack to remove the old proxy and remount the generated Git configuration.

```sh
docker compose config --quiet
docker compose up -d --build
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
    docker compose exec "$service" sh -c 'test ! -e /run/secrets/git-auth && test -z "${GIT_AUTH_CONFIG+x}"'
done
docker compose exec opencode sh -c 'command -v codebase-memory-mcp && codebase-memory-mcp --version'
```

The MCP command should resolve to `/opt/runtime/bin/codebase-memory-mcp`. The application config must invoke that command, not the lazy Python wrapper by absolute path or `uvx`.

## Scope

- Only OpenCode is built locally. The init job, code-server and Nginx use upstream images.
- OpenCode has a separate home, no SSH client installed explicitly, read-only root, dropped capabilities and executable `/tmp`. code-server has its own home and a shared `/srv` workspace; no additional hardening is imposed on it. Do not share trusted credentials through the workspace.
- The proxy does not publish a host port; any client able to reach it can use its Git permissions. `insteadOf` is routing convenience, not a security boundary. Direct egress is not blocked; Git branch restrictions belong at the upstream. Git Smart HTTP only; no REST API, Git LFS or arbitrary upstream routing.
- Docker Compose runtime, live GitHub/GitLab authentication and the actual image builds were not tested in the authoring environment. Do not print the actual secret or use `nginx -T` on a live instance when sharing diagnostic output.
