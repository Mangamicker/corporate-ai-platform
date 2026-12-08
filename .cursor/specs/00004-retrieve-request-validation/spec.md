# Retrieve request validation

## Outcome

`POST /v1/rag/retrieve` accepts a validated `RetrieveRequest`. A malformed body gets `422` naming each wrong field; a valid one gets `501` with a short "not implemented" message and no results. The request, its limits, and both responses show in `/docs`, and Bruno requests repeat the valid and invalid cases.

## Out of scope

- Searching documents and returning passages: roadmap 06.01. Sign-in and scopes: phase 02. Knowledge base existence and ACL: 06.03
- A common error format (Problem Details): `422` keeps FastAPI's default body
- Automated tests (01.05), request size limits, and any change to `GET /health`

## Reference

- User story: `AI-00004` (`user-stories/AI-00004-platform-rejects-invalid-retrieve-requests.md`)
- Roadmap increment 01.04, Request validation
- `BANKING_AI_PLATFORM_SPEC_v2.md` section 20 (`POST /v1/rag/retrieve`), section 6 (`knowledge_base`, `query`, `top_k=5` in the SDK example)
- Code to mirror: `src/api/health.py` (router module with its model), `collections/bruno/get-health.yml` (request with tests)

## Contract

- `POST /v1/rag/retrieve`, tag `rag`, `application/json`, no authentication
- `RetrieveRequest`, strict, unknown fields forbidden:

| Field | Type | Required | Rules |
| --- | --- | --- | --- |
| `knowledge_base` | string | yes | 1 to 64 characters, `^[a-z0-9]+(-[a-z0-9]+)*$`, such as `credit-contracts` |
| `query` | string | yes | 1 to 2000 characters, at least one non-whitespace character |
| `top_k` | integer | no | 1 to 20, default 5. Strict: `"5"`, `5.0`, and `true` are rejected |

- `501`: `NotImplementedResponse`, `{"detail":"Retrieval is not implemented yet."}`. Never a result list
- `422`: FastAPI's `HTTPValidationError`, one `detail` entry per error with `loc` such as `["body","query"]`. Also for a missing body or invalid JSON
- Both responses and a synthetic request example appear in `/openapi.json`

## Data model

`RetrieveRequest` and `NotImplementedResponse` are Pydantic models. Nothing is persisted or searched.

## Security

- Open without sign-in only while it returns no document content; phase 02 protects it before 06.01 adds search
- FastAPI's `422` body echoes the rejected `input`. Examples and Bruno requests use synthetic text only, and the endpoint logs nothing
- Strict validation and `extra="forbid"` stop silent coercion and misspelled fields

## Business rules

- Validation runs before the handler; an invalid request does nothing else
- A valid request always gets `501`, whatever the knowledge base name
- The limits above are the public contract; later changes are backward compatible or go under a new version

## Acceptance checks

With the API running, each `curl -s -w '\n%{http_code}\n' -X POST http://127.0.0.1:8001/v1/rag/retrieve -H 'Content-Type: application/json' -d '<body>'`:

- `{"knowledge_base":"credit-contracts","query":"How do I prepay my loan?"}` and the same with `"top_k":5`: `501` and the message
- Empty or whitespace `query`, missing `query`, or 2001 characters: `422`, `loc` `body.query`
- Missing `knowledge_base`, or `Credit_Contracts`: `422`, `loc` `body.knowledge_base`
- `top_k` of `0`, `21`, `"5"`, or `5.5`: `422`, `loc` `body.top_k`
- An extra field `topk`: `422`, type `extra_forbidden`. Body `{not json`: `422`, type `json_invalid`
- `/openapi.json` lists `/v1/rag/retrieve` with `RetrieveRequest` (limits and example), `501` with `NotImplementedResponse`, and `422`
- Bruno, all requests pass with `Local` selected; `Get health` still passes
- `uv run ruff check .`, `uv run ruff format --check .`, `uv run pyright` exit 0; `curl -s http://127.0.0.1:8001/health` still prints `{"status":"ok"}`
- New Bruno files validate against the OpenCollection schema; the secrets search finds nothing
- No automated tests in this increment (01.05 adds Pytest)

## Files

- `src/api/rag.py`: new; `RetrieveRequest`, `NotImplementedResponse`, `APIRouter(prefix="/v1/rag", tags=["rag"])` with `POST /retrieve`
- `src/api/main.py`: includes the rag router
- `collections/bruno/`: new requests, each with tests for status and `loc`: `retrieve.yml` (501), `retrieve-empty-query.yml`, `retrieve-invalid-knowledge-base.yml`, `retrieve-top-k-out-of-range.yml`, `retrieve-unknown-field.yml` (422)
- `AGENTS.md`: `rag.py` and the requests in the current folders, the endpoint under contracts, this spec in the tree
- `README.md`: a `curl` example for each response and the Bruno requests

## Approach

1. Apply `.cursor/specs/00003-bruno-collection/spec.md` first; it is `AUDITED` and committed.
2. Add `src/api/rag.py`: `RetrieveRequest` with `ConfigDict(extra="forbid", strict=True)` and `Annotated[..., Field(...)]` limits; the handler takes the request, declares `status_code=501` and `response_model=NotImplementedResponse`, and returns the message.
3. Include the router in `src/api/main.py`. No middleware, settings, or exception handlers.
4. Run the `curl` checks, Ruff, and Pyright until clean.
5. Add the Bruno requests with `seq` 2 to 6, validate them against the schema, then run them in the Bruno app (manual).
6. Update `AGENTS.md` and `README.md`, run their steps as written, and leave the changes unstaged.

No new dependency: FastAPI ships Pydantic.
