# OpenCode runtime + code-server + Git authorization proxy

Overlay these files onto the existing project. The supplied npm and uv manifests/lockfiles are unchanged; the uploaded `pyproject(1).toml` is included under its intended name `pyproject.toml`.

Keep your existing `.python-version`, `config/opencode.jsonc` and `config/dcp.jsonc`: they were not provided and are required by the Dockerfile/Compose. Keep the `home` and `workspace` volumes; do not run `docker compose down -v`.

## Environment

Create `.env`, `.env.opencode` and `.env.code-server` from the corresponding examples, merging existing values instead of overwriting them. Make them private (`chmod 600`). Set unique nonempty passwords in the two service files. Move the existing OpenCode-specific environment variables from `.env` into `.env.opencode`. Do not put Git PATs into either service env file.

Ensure the following are ignored by the existing `.gitignore` (append only missing patterns):

```gitignore
/.env
/.env.opencode
/.env.code-server
```

Also exclude these three files from the Docker build context in your existing `.dockerignore` (same names without the leading `/` are sufficient). Example files contain no real secrets.

## Git secret

In `.env`, uncomment the relevant entry in `GIT_AUTH_CONFIG` and replace the placeholder with Base64 of `username:PAT`. Generate it without putting the PAT in the shell command history (Bash):

```bash
read -r -p 'Git username: ' git_user
read -r -s -p 'Git PAT: ' git_pat; printf '\n'
printf '%s:%s' "$git_user" "$git_pat" | base64 -w0; printf '\n'
unset git_user git_pat
```

The resulting string is itself a secret. Use separate restricted PATs if both hosts are used. A host without a map entry is accessed anonymously. Keep the surrounding single quotes and multiline syntax in `.env`.

Compose uses an environment-sourced secret with UID/GID 101 and mode 0400, visible only to `git-proxy`. It is not passed as a runtime environment variable to any of the services. In standalone Docker Compose, this kind of secret is copied into the container filesystem, not kept exclusively in memory. The Nginx root filesystem must be writable for this mechanism; OpenCode still has `read_only: true`. No ACL or manual ownership changes are needed on the host. This follows https://docs.docker.com/reference/compose-file/container-spec/#secrets and the explicit `service.ReadOnly` check in https://github.com/docker/compose/blob/main/pkg/compose/secrets.go.

## Start and verify

```sh
docker compose config --quiet
docker compose up -d --build
docker compose exec git-proxy nginx -t
docker compose exec git-proxy stat -c '%u:%g %a' /run/secrets/git-auth
```

Expected secret metadata: `101:101 400`. After changing the Git secret, recreate the proxy:

```sh
docker compose up -d --force-recreate git-proxy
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

- Only OpenCode is built locally. code-server and Nginx use their official upstream images and entrypoints.
- OpenCode has a separate home, no SSH client installed explicitly, read-only root, dropped capabilities and executable `/tmp`. code-server has its own home and a shared `/srv` workspace; no additional hardening is imposed on it. Do not share trusted credentials through the workspace.
- The proxy does not publish a host port; any client able to reach it can use its Git permissions. `insteadOf` is routing convenience, not a security boundary. Direct egress is not blocked; Git branch restrictions belong at the upstream. Git Smart HTTP only; no REST API, Git LFS or arbitrary upstream routing.
- Docker Compose runtime, live GitHub/GitLab authentication and the actual image builds were not tested in the authoring environment. Do not print the actual secret or use `nginx -T` on a live instance when sharing diagnostic output.
