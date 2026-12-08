# AGENTS.md

Instructions for `corporate-ai-platform`. Rules shared by every repository live in the workspace `AGENTS.md`; this file covers only this repository.

## Responsibility

The reusable corporate AI platform: RAG, ingestion, models, the generic agent runtime, tools and MCP, memory, guardrails, evals, and FinOps. It knows nothing about banking: banking tools, workflows, and calculations live in `banking-api`.

Owned artifacts: the platform API and its workers, and the platform OpenAPI document.

## Current folders

```text
corporate-ai-platform/
  .cursor/specs/      Specs for this repository
  src/api/            FastAPI application (`api.main:app`)
    health.py         `GET /health` router and `HealthResponse`
    rag.py            `POST /v1/rag/retrieve` router, `RetrieveRequest`, `NotImplementedResponse`
  collections/bruno/  Bruno collection `Corporate AI Platform`, OpenCollection YAML
    environments/     `Local` environment (`baseUrl`)
    get-health.yml    `Get health` request and its tests
    retrieve*.yml     `Retrieve` (501) and four invalid retrieve requests (422), with tests
  tests/              Pytest suite
    conftest.py       `client` fixture: in-memory `TestClient` over `api.main:app`
    unit/             API tests that need no server, network, or adapter
  pyproject.toml      Project metadata, dependencies, Ruff, Pytest, and Pyright settings
  uv.lock             Locked dependencies, committed
  .python-version     Python 3.12
```

Create the other folders from section 23 of `BANKING_AI_PLATFORM_SPEC_v2.md` only when an increment needs them.

## Commands

Run from the repository root. Requires Python 3.12 and `uv`.

| Purpose | Command |
| --- | --- |
| Install | `uv sync` |
| Run | `uv run uvicorn api.main:app --reload --port 8001` |
| Lint | `uv run ruff check .` and `uv run ruff format --check .` |
| Type check | `uv run pyright` |
| Test | `uv run pytest` |
| Health check (server running) | `curl -s http://127.0.0.1:8001/health` |
| Retrieve check (server running) | `curl -s -X POST http://127.0.0.1:8001/v1/rag/retrieve -H 'Content-Type: application/json' -d '{"knowledge_base":"credit-contracts","query":"How do I prepay my loan?"}'` |

The health check prints `{"status":"ok"}`. The retrieve check prints `{"detail":"Retrieval is not implemented yet."}` with status `501`. With the server running, the docs are at `http://127.0.0.1:8001/docs`. The test command needs no running server: tests call the app in memory and exit non-zero on any failure.

### Bruno collection

Uses the Bruno desktop app (4.x); the Bruno CLI is not set up yet (roadmap 01.08). With the server running:

1. In Bruno, open the collection folder `collections/bruno/`.
2. Keep the `Local` environment selected. It is the collection default.
3. Send `Get health`. The Tests tab shows `status is 200` and `body reports ok` passing.
4. Send each `Retrieve` request, or run the whole collection. Every request's tests pass: `Retrieve` expects `501`, the four invalid ones expect `422` naming the wrong field.

## Contracts

- Owns the platform OpenAPI, served at `/openapi.json`. Title `Corporate AI Platform`, version `0.1.0`.
- `GET /health`: no authentication, returns `200` with `{"status":"ok"}` (schema `HealthResponse`). It reports only that the process is alive and exposes no configuration, version, or host details.
- `POST /v1/rag/retrieve`: no authentication yet; it must be protected (phase 02) before it returns any document content. Body `RetrieveRequest`, strict, unknown fields rejected: `knowledge_base` (required, 1 to 64 characters, `^[a-z0-9]+(-[a-z0-9]+)*$`), `query` (required, 1 to 2000 characters, not blank), `top_k` (optional integer, 1 to 20, default 5). A valid request returns `501` with `NotImplementedResponse` until search exists (roadmap 06.01); an invalid one returns FastAPI's default `422` body.
- `corporate-ai-sdk` checks compatibility against this document. Change it only in a backward-compatible way or under a new API version.

## Repository rules

- Python 3.12 only: `requires-python = ">=3.12,<3.13"`.
- Pyright runs in `strict` mode over `src/` and `tests/`. Ruff targets `py312`.
- Every behavior change adds or updates a test under `tests/`. Tests assert the status and the exact body or error location, and use synthetic data only.
- The test client needs `httpx2`, not `httpx`: Starlette builds `TestClient` on it, and with `httpx` Pyright strict cannot type the client.
- Add dependencies with `uv add` (or `uv add --dev`) so `pyproject.toml` and `uv.lock` change together.
- Uvicorn binds to `127.0.0.1`. Do not expose the API on the network locally.
- Pyright is installed as `pyright[nodejs]`, which bundles Node, so type checking works offline.
- Bruno collection files use OpenCollection YAML only; never mix in `.bru` files. Keep them valid against the OpenCollection v1.0.0 JSON schema.
- No tokens, passwords, API keys, or cookies in collection files. Requests read addresses from environment variables, and private values use Bruno secret variables, which the app stores outside the files.
- Every new endpoint gets a request with tests in the collection.

## Specs

```text
.cursor/specs/
  00001-fastapi-bootstrap/spec.md   AI-00001, roadmap 01.01
  00002-health-endpoint/spec.md     AI-00002, roadmap 01.02
  00003-bruno-collection/spec.md    AI-00003, roadmap 01.03
  00004-retrieve-request-validation/spec.md   AI-00004, roadmap 01.04
  00005-pytest/spec.md              AI-00005, roadmap 01.05
```
