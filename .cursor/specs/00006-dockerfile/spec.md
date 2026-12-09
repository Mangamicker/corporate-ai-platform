# Dockerfile

## Outcome

One `docker build` command turns the repository into an image, `corporate-ai-platform:local`, and one `docker run` command starts the API from it on `127.0.0.1:8001`. In the container, `GET /health` returns `200` with `{"status":"ok"}` and `POST /v1/rag/retrieve` behaves as in spec 00004. The image runs as a non-root user and holds only Python, the locked runtime dependencies, and the installed `api` package.

## Out of scope

- Compose profiles: roadmap 01.07. Building the image in CI, and linting or scanning it (Hadolint, Trivy): 01.08 or later
- Registry push, digest pinning, multi-architecture builds (`linux/amd64` for PROD): 01.12. Deployment: 01.13
- A container `HEALTHCHECK`: added with Compose in 01.07, which is the first thing that reads it
- Settings the API does not have yet. No environment variable is added in this spec
- Any change to API behavior, `src/`, or `tests/`

## Reference

- User story: `AI-00006` (`user-stories/AI-00006-platform-api-runs-in-a-container.md`)
- Roadmap increment 01.06, Dockerfile
- `BANKING_AI_PLATFORM_SPEC_v2.md` section 5: build once, configuration outside the image; section 23: `infrastructure/{terraform,docker}/`
- Behavior to reproduce: `.cursor/specs/00002-health-endpoint/spec.md`, `.cursor/specs/00004-retrieve-request-validation/spec.md`
- [uv in Docker](https://docs.astral.sh/uv/guides/integration/docker/): copy the `uv` binary from its image, install the locked dependencies before the source, multi-stage build with a non-editable install

## Contract

- Prerequisite: Docker Engine (open source, free at any company size) running in a Colima Linux virtual machine, with the `docker` CLI and the BuildKit builder (`docker-buildx`). Ready when `docker version` shows a `Server` section and `docker buildx version` prints a version. Not Docker Desktop, whose licence is paid in larger companies. Install steps, only if a check fails:
  1. If `brew --version` fails, install Homebrew with the command on [brew.sh](https://brew.sh/), which asks for the Mac admin password, then run the "Next steps" it prints to add `brew` to the PATH.
  2. `brew install colima docker docker-buildx`
  3. Register the BuildKit plugin: in `~/.docker/config.json`, create it if missing, set `"cliPluginsExtraDirs": ["/opt/homebrew/lib/docker/cli-plugins"]`, keeping any other keys.
  4. `colima start`. It creates the virtual machine with Colima's defaults (2 CPUs, 2 GiB memory) and points the `docker` CLI at it. Run `colima stop` to free the memory when done, and `colima start` again before the next session.
  5. `docker version` shows both `Client` and `Server`, and `docker buildx version` prints a version.
- Build, from the repository root: `docker build -f infrastructure/docker/Dockerfile -t corporate-ai-platform:local .`
- Run: `docker run --rm --name corporate-ai-platform -p 127.0.0.1:8001:8001 corporate-ai-platform:local`. Stop with `Ctrl+C` or `docker stop corporate-ai-platform`
- Base images: `python:3.12-slim-trixie` for both stages; `ghcr.io/astral-sh/uv:0.13.1` (the local `uv` version) only in the build stage
- Stages:

| Stage | Does |
| --- | --- |
| `builder` | Copies `pyproject.toml` and `uv.lock`, runs `uv sync --locked --no-dev --no-install-project`; then copies `README.md` and `src/`, runs `uv sync --locked --no-dev --no-editable`. Produces `/app/.venv` |
| runtime | Creates user `app` (UID `10001`, no home, no login shell), copies only `/app/.venv` from `builder`, owned by root and read-only to `app`. `USER 10001`, `EXPOSE 8001`, exec-form `CMD ["uvicorn", "api.main:app", "--host", "0.0.0.0", "--port", "8001"]` |

- `.dockerignore` at the repository root is an allowlist: ignore everything, then allow `pyproject.toml`, `uv.lock`, `README.md`, and `src/`, and ignore `**/__pycache__` again

## Rollout and rollback

Local only; nothing is pushed or deployed. To roll back, delete the two new files and `docker rmi corporate-ai-platform:local`. The local `uv run uvicorn` run is unchanged.

## Security

- Non-root user with a numeric UID, so a platform can enforce "must not run as root"
- The build context excludes `.env*`, `.git/`, `.venv/`, caches, and tests by allowlist, so no secret file can reach the image by accident. No `ARG` or `ENV` holds a secret
- Inside the container Uvicorn listens on `0.0.0.0`, which is required for the host to reach it. The run command publishes the port on host `127.0.0.1` only, so the API stays off the network as in the local run

## Business rules

- `--locked` fails the build if `uv.lock` does not match `pyproject.toml`, so the image always has the tested versions
- Dependencies install before the source is copied, so a code-only change rebuilds without downloading dependencies again
- Uvicorn runs as process 1 in exec form, so `docker stop` shuts it down cleanly instead of killing it after 10 seconds
- If port 8001 on the Mac is already used, for example by the local `uv run` server, Colima's run command does not fail: the container starts, but requests to `127.0.0.1:8001` still reach the other server. Stop the other server first, and confirm with `docker logs corporate-ai-platform` that the container received the requests

## Acceptance checks

- The build command succeeds from a clean clone, and so does a rebuild after a change to `src/` only, which reuses the dependency layer
- With the container running: `curl -s -w '\n%{http_code}\n' http://127.0.0.1:8001/health` prints `{"status":"ok"}` and `200`; the retrieve `curl` checks from `README.md` print `501` and `422`; `docker logs corporate-ai-platform` shows the three requests
- The Bruno collection, `Local` environment, passes every test against the container
- `docker run --rm corporate-ai-platform:local id -u` prints `10001`
- `docker run --rm corporate-ai-platform:local ls -A /app` prints only `.venv`; `... python -c "import pytest"` fails with `ModuleNotFoundError`; `... ls -A /` shows no `.env`, `.git`, `tests`, or `src`
- `docker port corporate-ai-platform` prints `8001/tcp -> 127.0.0.1:8001`, and `curl` to the Mac's LAN address on port 8001 fails to connect
- `time docker stop corporate-ai-platform` returns in under 2 seconds
- `uv run pytest`, `uv run ruff check .`, `uv run ruff format --check .`, `uv run pyright` exit `0`; `uv run uvicorn api.main:app --port 8001` still works; `git diff src/ tests/` is empty
- The build and run commands in `AGENTS.md` and `README.md` work as written

## Files

- `infrastructure/docker/Dockerfile`: the two stages above
- `.dockerignore`: the allowlist above
- `AGENTS.md`: `infrastructure/docker/` and `.dockerignore` in the current folders, the engine prerequisite, build and run commands, the container rule (listen on `0.0.0.0` inside, publish on `127.0.0.1` only) next to the Uvicorn rule, this spec in the tree
- `README.md`: Docker Engine with Colima under Prerequisites, with the install steps, the two checks, and `colima start` and `colima stop`, and a "Run in a container" section with the build, run, and `curl` commands

## Approach

1. Spec 00005 must be applied first; it is `AUDITED` and committed.
2. Run `docker version` and `docker buildx version`. If either fails, the user follows the install steps in Contract, because Homebrew needs the admin password. Continue only once both checks pass.
3. Write `.dockerignore`, then the Dockerfile. Build, run, and go through the acceptance checks.
4. Change one line in `src/`, rebuild to confirm the dependency layer is cached, then revert it.
5. Update `AGENTS.md` and `README.md`, run their commands as written, and leave the changes unstaged.
