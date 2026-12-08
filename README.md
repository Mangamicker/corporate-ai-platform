# Corporate AI Platform

Reusable corporate AI platform behind the Banking Contract Explainer and Process Navigator. It will provide RAG, ingestion, models, a generic agent runtime, tools and MCP, memory, guardrails, evals, and FinOps to its consumers.

Today it is a FastAPI application with a single health endpoint.

## Prerequisites

- Python 3.12
- [uv](https://docs.astral.sh/uv/)
- [Bruno](https://www.usebruno.com/) desktop app 4.x, free and offline, to run the request collection

No cloud account, Node, or paid service is needed.

## Setup

From the repository root:

```bash
uv sync
```

This creates `.venv/` and installs the locked dependencies from `uv.lock`.

## Run

```bash
uv run uvicorn api.main:app --reload --port 8001
```

Open the interactive docs at <http://127.0.0.1:8001/docs>. The OpenAPI document is at <http://127.0.0.1:8001/openapi.json>.

To check that the API is alive, with the server running:

```bash
curl -s http://127.0.0.1:8001/health
```

It prints:

```json
{"status":"ok"}
```

## Request collection

`collections/bruno/` holds a Bruno collection with the platform's requests. With the server running:

1. Open Bruno and open the collection folder `collections/bruno/`. It loads as `Corporate AI Platform`.
2. Keep the `Local` environment selected. It points at `http://127.0.0.1:8001`.
3. Send `Get health`. The response is `200` with `{"status":"ok"}`, and the Tests tab shows both tests passing.

If the server is stopped, the request shows a connection error and the tests do not pass.

## Checks

```bash
uv run ruff check .
uv run ruff format --check .
uv run pyright
```

All three should finish without errors. There are no automated tests yet.
