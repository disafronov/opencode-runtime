# OpenCode runtime

Docker image source for a generic OpenCode runtime.

The image is published to `ghcr.io/disafronov/opencode-runtime` by the
[Docker workflow](.github/workflows/docker.yml).

## What's included

- Node.js base image (`node:*-slim`) with system packages: `bash`, `ca-certificates`,
  `curl`, `direnv`, `git`, `jq`, `make`, `python3`, `python3-venv`,
  `python-is-python3`, and `ripgrep`.
- `uv` and `uvx` in `/usr/local/bin`.
- npm dependencies installed at build time into `/opt/runtime/node_modules` from
  `package.json` and `package-lock.json`.
- Python dependencies installed at build time into `/opt/runtime/venv` from
  `pyproject.toml` and `uv.lock` using the system Python. The build works even
  when the Python dependency list is empty.
- `PATH` includes `/home/node/bin`, `/home/node/.local/bin`,
  `/opt/runtime/venv/bin`, and `/opt/runtime/node_modules/.bin`.
- `NPM_CONFIG_PREFIX=/home/node/.local` for user-installed npm tools.

## Runtime

- Runs as the `node` user.
- Working directory: `/srv`.
- Home directory: `/home/node` (declared as a volume).
- Exposed port: `4096`.
- Entrypoint starts `opencode serve --hostname 0.0.0.0 --port 4096`.
- `OPENCODE_PASSWORD` must be set to a non-empty value.

## Usage notes

The image provides a generic OpenCode runtime, not a fixed MCP/plugin bundle.
Configure MCP servers and plugins in your OpenCode configuration.

Local MCP servers can be started with standard OpenCode local MCP configuration
using `uvx` or `npx`. Package downloads happen on demand and use writable caches
under `/home/node`.

Example local MCP servers:

```jsonc
{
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
}
```

When a package requires a different Python version than the one bundled in the
image, `uv` may download it into its user cache under `/home/node`.

<!-- refactor: deps -->

