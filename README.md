# Corporate AI Platform

Reusable corporate AI platform behind the Banking Contract Explainer and Process Navigator. It will provide RAG, ingestion, models, a generic agent runtime, tools and MCP, memory, guardrails, evals, and FinOps to its consumers.

Today it is a bare FastAPI application with no endpoints of its own.

## Prerequisites

- Python 3.12
- [uv](https://docs.astral.sh/uv/)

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

## Checks

```bash
uv run ruff check .
uv run ruff format --check .
uv run pyright
```

All three should finish without errors. There are no automated tests yet.
