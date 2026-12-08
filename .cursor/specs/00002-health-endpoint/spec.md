# Health endpoint

## Outcome

With the platform API running locally, `GET /health` returns 200 and `{"status":"ok"}` without sign-in. The endpoint appears in the generated docs, and the command in `AGENTS.md` and `README.md` that checks it works as written.

## Out of scope

- Readiness checks for databases, model providers, or other dependencies: the platform has none yet
- Bruno collection (01.03), automated tests (01.05), Dockerfile health check (01.06)
- SDK health client: `corporate-ai-sdk`, roadmap 01B.02
- Authentication, settings, logging, and any business endpoint

## Reference

- User story: `AI-00002` (`user-stories/AI-00002-platform-api-reports-health.md`)
- Roadmap increment 01.02, Health endpoint
- Existing code to mirror: `src/api/main.py` from `.cursor/specs/00001-fastapi-bootstrap/spec.md`
- `BANKING_AI_PLATFORM_SPEC_v2.md` section 23: `src/api/` location, illustrative platform port 8001

## Contract

- `GET /health`, no request body, no parameters, no authentication
  - `200`, `application/json`: `{"status":"ok"}`
  - Schema `HealthResponse`: `status`, required, `Literal["ok"]`
  - Tag `health`, listed in `/docs` and `/openapi.json`
- Any undefined path, such as `GET /does-not-exist`: `404` with FastAPI's default `{"detail":"Not Found"}`
- The OpenAPI document `paths` changes from `{}` to `{"/health": ...}`. This replaces the empty-paths check in spec 00001 once both are applied
- Documented check command: `curl -s http://127.0.0.1:8001/health`

## Data model

`HealthResponse`, a Pydantic model with one field, `status: Literal["ok"]`. Nothing is persisted.

## Security

- No authentication on purpose: Docker, the deployment pipeline, and the SDK call it before any identity exists. Business endpoints added later are protected before they are exposed
- The body holds only `status`. No configuration values, versions, hostnames, environment variables, or exception details
- Answers only `GET`; other methods on `/health` return FastAPI's default `405`

## Business rules

- Reports only that the process is alive. It calls no database, provider, file, or network service
- The response is the same on every call and does not depend on settings or the environment

## Acceptance checks

- With the API running, `curl -s -w '\n%{http_code}\n' http://127.0.0.1:8001/health` prints `{"status":"ok"}` and `200`
- The body has only the `status` key: no configuration, version, hostname, or environment value
- `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8001/does-not-exist` prints `404`
- `curl -s http://127.0.0.1:8001/openapi.json` lists `/health` under `paths` and `HealthResponse` under `components.schemas`
- `uv run ruff check .`, `uv run ruff format --check .`, and `uv run pyright` exit with code 0
- The health command in `AGENTS.md` and `README.md` runs as written and returns the same response
- No automated tests in this increment (01.05 adds Pytest)

## Files

- `src/api/health.py`: new; `HealthResponse` and an `APIRouter` with `GET /health`
- `src/api/main.py`: includes the health router
- `AGENTS.md`: health check command, `src/api/health.py` in the current folders, owned contract now has `GET /health`, this spec in the `.cursor/specs/` tree
- `README.md`: the health check command and its expected response

## Approach

1. Apply `.cursor/specs/00001-fastapi-bootstrap/spec.md` first. This spec assumes its repository, `pyproject.toml`, and `src/api/main.py` exist.
2. Add `src/api/health.py` with `HealthResponse` and a router function annotated `-> HealthResponse`, using `response_model` so the schema shows in OpenAPI.
3. Include the router in `src/api/main.py` with `app.include_router(...)`. No prefix, middleware, or dependencies.
4. Start the server and run the `curl` checks; run Ruff and Pyright until clean.
5. Update `AGENTS.md` and `README.md`, then run the documented command once more as written.
6. Leave the changes unstaged for review; commit with `create-commit` after approval.

No new dependency: FastAPI already ships Pydantic.
