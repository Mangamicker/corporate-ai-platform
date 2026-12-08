# Corporate AI Platform

Reusable corporate AI platform behind the Banking Contract Explainer and Process Navigator. It will provide RAG, ingestion, models, a generic agent runtime, tools and MCP, memory, guardrails, evals, and FinOps to its consumers.

Today it is a FastAPI application with a health endpoint and a document retrieval endpoint that validates requests but does not search yet.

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

## Retrieve request

`POST /v1/rag/retrieve` takes a knowledge base, a question, and optionally how many passages to return (`top_k`, 1 to 20, default 5). Search is not built yet, so a valid request is answered with `501`:

```bash
curl -s -w '\n%{http_code}\n' -X POST http://127.0.0.1:8001/v1/rag/retrieve \
  -H 'Content-Type: application/json' \
  -d '{"knowledge_base":"credit-contracts","query":"How do I prepay my loan?"}'
```

```text
{"detail":"Retrieval is not implemented yet."}
501
```

A malformed request is rejected with `422`, and each entry in `detail` names a wrong field in `loc`. For example, an empty question:

```bash
curl -s -w '\n%{http_code}\n' -X POST http://127.0.0.1:8001/v1/rag/retrieve \
  -H 'Content-Type: application/json' \
  -d '{"knowledge_base":"credit-contracts","query":""}'
```

```text
{"detail":[{"type":"string_too_short","loc":["body","query"],"msg":"String should have at least 1 character","input":"","ctx":{"min_length":1}}]}
422
```

The full rules are in the interactive docs.

## Request collection

`collections/bruno/` holds a Bruno collection with the platform's requests. With the server running:

1. Open Bruno and open the collection folder `collections/bruno/`. It loads as `Corporate AI Platform`.
2. Keep the `Local` environment selected. It points at `http://127.0.0.1:8001`.
3. Send `Get health`. The response is `200` with `{"status":"ok"}`, and the Tests tab shows both tests passing.
4. Send `Retrieve`, which expects `501`, and the four `Retrieve with ...` requests, which expect `422` naming the wrong field. Their tests all pass. You can also run the whole collection at once.

If the server is stopped, the requests show a connection error and the tests do not pass.

## Checks

```bash
uv run ruff check .
uv run ruff format --check .
uv run pyright
uv run pytest
```

All four should finish without errors. `uv run pytest` runs the automated tests in `tests/`. It needs no running server or network, and it fails with the name of each broken test.
