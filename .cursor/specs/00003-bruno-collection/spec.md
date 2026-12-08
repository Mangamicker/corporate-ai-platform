# Bruno collection

## Outcome

`corporate-ai-platform` holds a Bruno collection with a `Local` environment and one `Get health` request. A developer opens the collection in the Bruno desktop app, sends the request against the API running locally, and sees its tests pass, or fail when the API is stopped.

## Out of scope

- A production environment: roadmap 01.13, after the first cloud deployment
- Bruno CLI, Node, and running the collection in CI: roadmap 01.08
- Requests for any endpoint other than `GET /health`, and any change to the API itself
- Automated Python tests (01.05)

## Reference

- User story: `AI-00003` (`user-stories/AI-00003-repeat-platform-health-request-in-bruno.md`)
- Roadmap increment 01.03, Bruno collection
- `BANKING_AI_PLATFORM_SPEC_v2.md` section 23: `collections/bruno/` location; "SDD coordination": collections versioned, local and production environments, no tokens in Git
- Endpoint under test: `GET /health` from `.cursor/specs/00002-health-endpoint/spec.md`
- Bruno 4.3.0 (installed), OpenCollection YAML format, the default for new collections since Bruno 3.1: [OpenCollection YAML](https://docs.usebruno.com/opencollection-yaml/overview), [environment variables](https://docs.usebruno.com/variables/environment-variables)

## Contract

- Collection `Corporate AI Platform`, root `collections/bruno/`, format OpenCollection YAML (`opencollection.yml` and `.yml` files; no `.bru` files)
- Default environment `Local`, set in `opencollection.yml` at `extensions.bruno.presets.defaultEnvironment`, the only key Bruno's parser reads for it (`@usebruno/filestore`, `parseCollection.ts`)
- Environment `Local`: one plain (not secret) variable, `baseUrl` = `http://127.0.0.1:8001`
- Request `Get health`: `GET {{baseUrl}}/health`, no body, no `auth` field (the collection has no auth to inherit), `seq: 1`
- Every file validates against the [OpenCollection v1.0.0 JSON schema](https://schema.opencollection.com/opencollection/v1.0.0.json): the collection root, `get-health.yml` as `HttpRequest`, and `local.yml` as `Environment`
- Tests in the request:
  - `status is 200`: `res.status` equals `200`
  - `body reports ok`: `res.body` deep-equals `{"status":"ok"}`
- Documented use: open the collection in Bruno, keep `Local` selected, send `Get health`, read the Tests tab

## Data model

N/A

## Security

- Environment files hold only `baseUrl`. No tokens, passwords, API keys, or cookies in any collection file
- Values that must stay private in later increments use Bruno secret variables (`secret: true`, stored encrypted by the app, not in the file). This spec adds none
- Bruno's collection-level `.env` file, if anyone creates one, stays out of Git through the existing `.env` rule in `.gitignore`

## Business rules

- The request reads the API address only from `{{baseUrl}}`; switching environments needs no edit to the request
- The tests pass only on status `200` with exactly `{"status":"ok"}`
- With the API stopped, the request ends in a connection error and its tests do not pass
- The API, its commands, and the existing checks from specs 00001 and 00002 do not change

## Acceptance checks

- Manual, in the Bruno app: open `collections/bruno/`; it loads as `Corporate AI Platform` with `Local` selected and no format or parse warning
- Manual: with the API running, `Get health` returns `200` and `{"status":"ok"}`, and the Tests tab shows both tests passing
- Manual: with the API stopped, `Get health` shows a connection error and no passing tests
- `rg -i "token|password|secret: true|apikey|authorization" collections/bruno` finds nothing
- `git status` shows only the collection files, `AGENTS.md`, `README.md`, and this spec; Bruno writes no extra files into the repository after the run
- `uv run ruff check .`, `uv run ruff format --check .`, `uv run pyright` exit with code 0, and `curl -s http://127.0.0.1:8001/health` still prints `{"status":"ok"}`
- The steps in `AGENTS.md` and `README.md` work as written
- No automated tests in this increment (01.05 adds Pytest)

## Files

- `collections/bruno/opencollection.yml`: collection name, OpenCollection version, default environment `Local`
- `collections/bruno/environments/local.yml`: environment `Local` with `baseUrl`
- `collections/bruno/get-health.yml`: the `Get health` request and its two tests
- `AGENTS.md`: `collections/bruno/` in the current folders, how to run the collection, the no-secrets rule for collection files, this spec in the `.cursor/specs/` tree
- `README.md`: the steps to open the collection and run `Get health`

## Approach

1. Apply `.cursor/specs/00002-health-endpoint/spec.md` first; it is `AUDITED` and committed.
2. Write the three collection files by hand in OpenCollection YAML, following the Bruno docs above. Where the docs and the JSON schema disagree, such as the `enabled` and `secret: false` flags on environment variables, follow the schema, and validate the files against it with a one-off `uv run --no-project --with pyyaml --with jsonschema` script that adds nothing to the project. The schema leaves `extensions` free-form, so check Bruno-specific keys against Bruno's parser source (`@usebruno/filestore`, `src/formats/yml/`), not against the docs examples.
3. Start the API with the documented command and run the manual checks in the Bruno app. If Bruno rewrites a file on open or save, keep Bruno's version so the files match what the app produces.
4. Run the secrets search, Ruff, Pyright, and the `curl` health check.
5. Update `AGENTS.md` and `README.md`, then follow their steps once more as written.
6. Leave the changes unstaged for review; commit with `create-commit` after approval.

No new dependency. The Bruno desktop app is free, runs offline, and is already installed; nothing is added to `pyproject.toml` or `uv.lock`.
