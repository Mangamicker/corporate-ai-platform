# Pytest

## Outcome

`uv run pytest` runs an offline test suite from the repository root, with no running server. It checks `GET /health` and the `POST /v1/rag/retrieve` validation from spec 00004, passes on the current code, and fails with a non-zero exit code and the failing test's name when that behavior breaks.

## Out of scope

- Running tests in CI: roadmap 01.08. Bruno CLI: with 01.08
- Coverage targets and reports, markers, plugins other than Pytest itself
- Any change to API behavior, and tests for behavior that does not exist yet (search, sign-in)

## Reference

- User story: `AI-00005` (`user-stories/AI-00005-platform-api-automated-tests.md`)
- Roadmap increment 01.05, Pytest
- Behavior under test: `.cursor/specs/00002-health-endpoint/spec.md`, `.cursor/specs/00004-retrieve-request-validation/spec.md`
- `BANKING_AI_PLATFORM_SPEC_v2.md` section 23: `tests/{unit,...}` layout; section 4: Pytest in the stack
- [FastAPI testing](https://fastapi.tiangolo.com/tutorial/testing/): `TestClient` calls the app in memory. Starlette 1.10 builds it on `httpx2` (its typing imports `httpx2`; plain `httpx` is a deprecated fallback supported only below 0.29), and FastAPI's own extras require `httpx2>=2.0.0`

## Contract

- Command, from the repository root: `uv run pytest`. Exit `0` when all pass, non-zero on any failure
- Dev dependencies, added with `uv add --dev`: `pytest`, `httpx2`. No runtime dependency changes. With `httpx` instead, the test client warns that it is deprecated and Pyright strict reports its methods as unknown
- `pyproject.toml`: `[tool.pytest.ini_options]` with `testpaths = ["tests"]`; Pyright `include` becomes `["src", "tests"]`, still `strict`
- Fixture `client` in `tests/conftest.py`: a `TestClient` over `api.main:app`
- Test cases:

| File | Case | Expected |
| --- | --- | --- |
| `test_health.py` | `GET /health` | `200`, body exactly `{"status":"ok"}` |
| `test_health.py` | `GET /does-not-exist`; `POST /health` | `404`; `405` |
| `test_rag.py` | Valid body, with and without `"top_k":5` | `501`, body exactly `{"detail":"Retrieval is not implemented yet."}` |
| `test_rag.py` | `query` empty, blank, missing, 2001 characters | `422`, one error at `body.query` |
| `test_rag.py` | `knowledge_base` missing, `Credit_Contracts` | `422`, one error at `body.knowledge_base` |
| `test_rag.py` | `top_k` `0`, `21`, `"5"`, `5.5` | `422`, one error at `body.top_k` |
| `test_rag.py` | Extra field `topk`; body `{not json` | `422`, type `extra_forbidden` at `body.topk`; type `json_invalid` |

Invalid cases are one `pytest.mark.parametrize` table, each with an id that names the case.

## Data model

N/A

## Security

- Tests use only synthetic knowledge base names and questions
- No network: `TestClient` calls the app in memory; no server, port, or external service

## Business rules

- Tests describe current behavior; no file under `src/` changes
- Each test asserts the status and the exact body or error location, so a change to the contract fails a test
- Test code meets the same Ruff rules and Pyright strict mode as `src/`

## Acceptance checks

- `uv sync` then `uv run pytest`: every test passes, exit `0`, with no warnings and no server needed
- Temporary break: add `status_code=503` to the health route, run `uv run pytest`: `test_health` fails by name, exit non-zero. Revert, and `git diff src/` is empty
- `uv run ruff check .`, `uv run ruff format --check .`, `uv run pyright` exit `0`, with `tests/` in Pyright's checked files
- `curl` checks from specs 00002 and 00004 and the Bruno collection still pass
- The test command in `AGENTS.md` and `README.md` runs as written

## Files

- `pyproject.toml`: dev dependencies, Pytest settings, Pyright `include`
- `uv.lock`: updated by `uv add --dev`
- `tests/conftest.py`: the `client` fixture
- `tests/unit/test_health.py`, `tests/unit/test_rag.py`: the cases above
- `AGENTS.md`: `tests/` in the current folders, the test command, the rule that every behavior change adds or updates a test, this spec in the tree
- `README.md`: the test command under Checks, replacing "no automated tests yet"

## Approach

1. Apply `.cursor/specs/00004-retrieve-request-validation/spec.md` first; it is `AUDITED` and committed.
2. `uv add --dev pytest httpx2`; add the Pytest settings and widen Pyright `include`.
3. Write `tests/conftest.py`, then `tests/unit/test_health.py` and `tests/unit/test_rag.py`, with typed fixtures and parameters.
4. Run `uv run pytest`, Ruff, and Pyright until clean; then the temporary break and its revert.
5. Update `AGENTS.md` and `README.md`, run their commands as written, and leave the changes unstaged.

`tests/unit/` follows section 23. The tests exercise the API in memory with no adapters, so they are unit tests here; `tests/integration/` waits for real adapters such as a database.
