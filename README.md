# Corporate AI Platform

[![CI](https://github.com/Mangamicker/corporate-ai-platform/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Mangamicker/corporate-ai-platform/actions/workflows/ci.yml)

Reusable corporate AI platform behind the Banking Contract Explainer and Process Navigator. It will provide RAG, ingestion, models, a generic agent runtime, tools and MCP, memory, guardrails, evals, and FinOps to its consumers.

Today it is a FastAPI application with a health endpoint and a document retrieval endpoint that validates requests but does not search yet.

## Prerequisites

- Python 3.12
- [uv](https://docs.astral.sh/uv/)
- [Bruno](https://www.usebruno.com/) desktop app 4.x, free and offline, to run the request collection
- To run in a container: Docker Engine inside [Colima](https://github.com/abiosoft/colima), a Linux virtual machine for the Mac. Both are free and open source. Docker Desktop is not needed
- To check the infrastructure code: [Terraform](https://developer.hashicorp.com/terraform) 1.17 or later in 1.x, free for this use

No cloud account, Node, or paid service is needed.

### Docker Engine with Colima

Check first. You are ready when `docker version` shows both a `Client` and a `Server` section, and `docker buildx version` and `docker compose version` each print a version. Otherwise:

1. If `brew --version` fails, install Homebrew with the command on [brew.sh](https://brew.sh/). It asks for your Mac admin password. Then run the "Next steps" it prints to add `brew` to your PATH.
2. Install Colima, the Docker CLI, the BuildKit builder, and Docker Compose:

   ```bash
   brew install colima docker docker-buildx docker-compose
   ```

3. Let Docker find the builder and Compose. In `~/.docker/config.json`, create it if missing, add this key and keep any others:

   ```json
   "cliPluginsExtraDirs": ["/opt/homebrew/lib/docker/cli-plugins"]
   ```

4. Start the virtual machine. The first start downloads it and takes about a minute:

   ```bash
   colima start
   ```

5. Run the three checks above again.

Colima keeps using memory while it runs. Stop it with `colima stop` when you are done, and run `colima start` before the next session.

### Terraform

Check first. You are ready when `terraform version` prints `Terraform v1.17` or a later 1.x. Otherwise, install it from HashiCorp's own Homebrew source, because Homebrew's main catalogue no longer carries it:

```bash
brew tap hashicorp/tap
brew install hashicorp/tap/terraform
```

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

## Run in a container

With Colima started, build the image from the repository root:

```bash
docker build -f infrastructure/docker/Dockerfile -t corporate-ai-platform:local .
```

The image installs exactly the versions in `uv.lock`, without the test and lint tools, and runs the API as a regular user, not root. Then run it:

```bash
docker run --rm --name corporate-ai-platform -p 127.0.0.1:8001:8001 corporate-ai-platform:local
```

The API answers on <http://127.0.0.1:8001>, only from this Mac. The health, retrieve, and collection checks in this README work unchanged, for example:

```bash
curl -s http://127.0.0.1:8001/health
```

Stop the container with `Ctrl+C`, or `docker stop corporate-ai-platform` from another terminal.

Stop the local `uv run uvicorn` server before running the container. With Colima, `docker run` does not fail when port 8001 is taken, and your requests keep reaching the local server. `docker logs corporate-ai-platform` shows each request the container received.

## Run with Compose

`compose.yaml` groups the local services into profiles. Today the `core` profile holds only the platform API. With Colima started, from the repository root:

```bash
docker compose --profile core up -d --wait
```

This rebuilds the image from your current code, starts the API in the background on <http://127.0.0.1:8001>, and returns once its health check passes. If the API does not become healthy, the command fails and says the container is unhealthy.

| Purpose | Command |
| --- | --- |
| Status | `docker compose --profile core ps` |
| Logs | `docker compose --profile core logs -f platform-api` |
| Stop | `docker compose --profile core down` |

Status shows `Up ... (healthy)` while the API answers. The checks and the request collection in this README work unchanged. In the logs, the `GET /health` line from `127.0.0.1` every 10 seconds is the health check itself.

The core profile uses port 8001, like the local run and the plain container, so run only one of the three at a time.

## Request collection

`collections/bruno/` holds a Bruno collection with the platform's requests. With the server running:

1. Open Bruno and open the collection folder `collections/bruno/`. It loads as `Corporate AI Platform`.
2. Keep the `Local` environment selected. It points at `http://127.0.0.1:8001`.
3. Send `Get health`. The response is `200` with `{"status":"ok"}`, and the Tests tab shows both tests passing.
4. Send `Retrieve`, which expects `501`, and the four `Retrieve with ...` requests, which expect `422` naming the wrong field. Their tests all pass. You can also run the whole collection at once.

If the server is stopped, the requests show a connection error and the tests do not pass.

### Run the collection from the command line

With the core profile running (see "Run with Compose"), from the repository root:

```bash
docker run --rm --network host -v "$PWD/collections/bruno:/collection" -w /collection node:24-slim npx -y @usebruno/cli@4.4.0 run --env local
```

This runs the Bruno command-line tool inside a Node container, so you do not need Node on your Mac. It sends every request in the collection, prints each test, and ends with a summary such as `6 (6 Passed)` and `12/12`. The first run downloads the Node image and the tool, which can take a few minutes.

## Checks

```bash
uv run ruff check .
uv run ruff format --check .
uv run pyright
uv run pytest
```

All four should finish without errors. `uv run pytest` runs the automated tests in `tests/`. It needs no running server or network, and it fails with the name of each broken test.

## Terraform checks

`infrastructure/terraform/` is the starting point for the platform's cloud infrastructure. Today it only pins the Terraform and AWS provider versions and declares the AWS region as an input; it creates nothing. Check it from the repository root:

```bash
terraform fmt -check -recursive -diff infrastructure/terraform
terraform -chdir=infrastructure/terraform init -backend=false -input=false -lockfile=readonly
terraform -chdir=infrastructure/terraform validate
```

The format check prints each badly formatted file with the change it needs. Init downloads the AWS provider version recorded in `.terraform.lock.hcl` into an ignored `.terraform/` folder, with no remote state. Validate ends with `Success! The configuration is valid.`, or names the file and line of each error. None of the three needs an AWS account or credentials. Do not run `terraform plan` or `apply` yet.

## Continuous integration

GitHub Actions runs three jobs on every pull request into `main` and every push to `main`:

- `checks` runs the same four checks, after installing from `uv.lock`.
- `container` starts the core profile, which builds the image and waits until it is healthy, then runs the collection from the command line as above. If something fails, it prints the container logs. It always stops the profile at the end.
- `terraform` runs the three Terraform checks with Terraform 1.17.3.

If any step fails, the run fails and names the step; a failing test or request is named in its log.

See the results in the pull request's Checks tab, next to each commit on `main`, in the [Actions tab](https://github.com/Mangamicker/corporate-ai-platform/actions/workflows/ci.yml), or in the badge at the top of this README. If the four checks, the collection, and the Terraform checks pass on your machine, they pass in CI.
