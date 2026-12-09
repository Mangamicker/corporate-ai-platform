# Compose core profile

## Outcome

`docker compose --profile core up -d --wait` builds the image from the current code, starts the platform API on `127.0.0.1:8001`, and returns only once its health check passes; it exits non-zero if the API turns unhealthy. `docker compose --profile core ps` shows the service as `healthy`, and `docker compose --profile core down` removes it and frees port 8001.

## Out of scope

- Other profiles (rag, memory, messaging, ai-local, observability, mcp, full): each arrives with its first service, such as the vector database in roadmap 05.11
- Starting the platform with the banking API: roadmap 01B.05, in `banking-api`
- Reloading on code changes (`develop.watch`), extra hardening flags (read-only root file system, dropped capabilities), environment variables and secrets
- Any change to the Dockerfile, `.dockerignore`, `src/`, or `tests/`

## Reference

- User story: `AI-00007` (`user-stories/AI-00007-start-platform-core-profile-with-compose.md`)
- Roadmap increment 01.07, Compose profiles
- `BANKING_AI_PLATFORM_SPEC_v2.md` section 5: profile names and `docker compose --profile core --profile rag up -d`; section 23: the Compose file sits at the repository root, as in `banking-api`
- Image and run settings to reproduce: `.cursor/specs/00006-dockerfile/spec.md`
- [Compose file reference](https://docs.docker.com/reference/compose-file/services/): `profiles`, `healthcheck`, `pull_policy`; [`docker compose up --wait`](https://docs.docker.com/reference/cli/docker/compose/up/)

## Contract

- Prerequisites: Docker Engine with Colima and BuildKit from spec 00006, plus the Docker Compose plugin (Apache-2.0). Ready when `colima status` reports running and `docker compose version` prints a version. Install steps, only if a check fails:
  1. `colima start`
  2. `brew install docker-compose`. Homebrew puts the plugin in `/opt/homebrew/lib/docker/cli-plugins`, which `~/.docker/config.json` already lists from spec 00006; if that key is missing, add it as spec 00006 describes
  3. `docker compose version` prints a version
- `compose.yaml` at the repository root, project `name: corporate-ai-platform`, one service:

| Key | Value | Why |
| --- | --- | --- |
| service | `platform-api` | |
| `profiles` | `[core]` | Starts only when the core profile is selected |
| `build` | context `.`, dockerfile `infrastructure/docker/Dockerfile` | Same build as spec 00006 |
| `image` | `corporate-ai-platform:local` | Same tag as spec 00006 |
| `pull_policy` | `build` | Rebuilds on every `up`, so the container never runs stale code; the dependency layer stays cached |
| `ports` | `"127.0.0.1:8001:8001"` | Reachable from this Mac only |
| `healthcheck.test` | `["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8001/health', timeout=2)"]` | The slim image has no `curl`; `urlopen` raises on a refused connection or an error status, so the check exits `1` |
| `healthcheck` timing | `interval: 10s`, `timeout: 3s`, `retries: 3`, `start_period: 10s`, `start_interval: 1s` | Healthy about 1 second after start; unhealthy after 3 failed checks |

- Commands, from the repository root:

| Purpose | Command |
| --- | --- |
| Start | `docker compose --profile core up -d --wait` |
| Status | `docker compose --profile core ps` |
| Logs | `docker compose --profile core logs -f platform-api` |
| Stop | `docker compose --profile core down` |

## Rollout and rollback

Local only. To roll back, `docker compose --profile core down`, then delete `compose.yaml`. The spec 00006 build and run commands are unchanged.

## Security

- Same image, so the API still runs as UID `10001` with only `/app/.venv`
- The port is published on `127.0.0.1` only. No `environment`, `env_file`, or secret in `compose.yaml`
- `compose.yaml` stays out of the build context, as the `.dockerignore` allowlist already ensures

## Business rules

- Every command passes `--profile core`, so it always targets the same services, including when later profiles are added
- The health check lives in `compose.yaml`, not in the Dockerfile, so the image does not change and PROD can define its own check
- Port 8001 is shared with the local `uv run` server and the spec 00006 container. With Colima a taken port does not make `up` fail, and requests reach the other server, so stop it first and confirm requests in the logs

## Acceptance checks

- Install: `docker compose version` prints a version
- From a clean clone with Colima started, the start command builds and returns `0`; `ps` shows `platform-api` as `Up ... (healthy)`
- `curl -s -w '\n%{http_code}\n' http://127.0.0.1:8001/health` prints `{"status":"ok"}` and `200`; the valid retrieve `curl` from `README.md` prints `501`; the logs show both requests
- The Bruno collection, `Local` environment, passes every test
- `docker compose --profile core exec platform-api id -u` prints `10001`; `docker compose --profile core port platform-api 8001` prints `127.0.0.1:8001`, and `curl` to the Mac's LAN address on port 8001 fails to connect
- Temporary break: point the health check at `/missing`. The start command exits non-zero, and `ps` shows `unhealthy`. Revert it to `/health`, and the start command passes again
- After the stop command, `docker ps -a` lists no `corporate-ai-platform` container, and `lsof -nP -iTCP:8001 -sTCP:LISTEN` prints nothing
- `uv run pytest`, `uv run ruff check .`, `uv run ruff format --check .`, `uv run pyright` exit `0`; the spec 00006 build and run commands still work
- The commands in `AGENTS.md` and `README.md` work as written

## Files

- `compose.yaml`: the service above
- `AGENTS.md`: `compose.yaml` in the current folders, the Compose prerequisite, a Compose commands table, the rule that every local service goes in `compose.yaml` under its section 5 profile and publishes on `127.0.0.1` only, this spec in the tree
- `README.md`: `docker-compose` added to the `brew install` step and `docker compose version` to the checks, and a "Run with Compose" section with the four commands

## Approach

1. Spec 00006 must be applied first; it is `AUDITED` and committed.
2. Ask the user to stop the local `uv run uvicorn` server on port 8001, and continue once nothing listens on that port.
3. Run the prerequisite checks and install what fails, following the install steps above. None needs the admin password.
4. Write `compose.yaml`, start the core profile, and run the acceptance checks, including the temporary health check break and its revert.
5. Update `AGENTS.md` and `README.md`, run their commands as written, and leave the changes unstaged.
