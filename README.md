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
- To plan or apply the infrastructure: [AWS CLI](https://aws.amazon.com/cli/) 2.32 or later, and access to the project's AWS account

Running, testing, and checking the code need no cloud account, Node, or paid service. Only Terraform plan and apply need AWS.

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

### AWS CLI and sign-in

Needed only to plan or apply the infrastructure. You are ready when `aws --version` prints `aws-cli/2.32` or later. Otherwise:

```bash
brew install awscli
```

If `aws --version` still prints `aws-cli/1.x`, an older copy comes first in your `PATH`, often in `~/.local/bin`. Remove it, for example with `pip uninstall awscli`, and open a new terminal.

You sign in with short-lived credentials, never with access keys. The project's AWS account was created with AWS's new sign-up experience, so you sign in with your AWS Builder ID and get the account's full-access role. Then:

```bash
aws login --profile aws-tech-learn
export AWS_PROFILE=aws-tech-learn
aws sts get-caller-identity
```

`aws login` opens the browser, where you sign in with your AWS Builder ID. The first time, it asks for a region: answer `us-east-2`, and accept if it offers to switch to the account's home region. Decline its offer to configure AWS skills or an MCP server for coding agents. The session refreshes itself for up to 12 hours, then asks you to sign in again. The last command prints the account and the role you are signed in as, `assumed-role/AccountFullAccessRole/...`. `aws-tech-learn` is a profile name on your Mac only, shared by every repository of this project.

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

### Lambda Web Adapter

The platform API will run on AWS Lambda from this same image ([ADR 0001](docs/adr/0001-platform-compute-and-networking.md)). For that, the image includes Lambda Web Adapter 1.1.0, a small program from AWS that receives each Lambda invocation and passes it to Uvicorn as an ordinary HTTP request. Lambda starts it from `/opt/extensions/`. Docker never does, so locally, in Compose, and in CI the image runs exactly as before, and the logs show only Uvicorn.

The adapter reads three settings from the image:

| Setting | Value | Meaning |
| --- | --- | --- |
| `AWS_LWA_INVOKE_MODE` | `response_stream` | Responses are streamed back to the caller as the API writes them |
| `AWS_LWA_PORT` | `8001` | The port Uvicorn listens on |
| `AWS_LWA_READINESS_CHECK_PATH` | `/health` | Lambda sends the first request only after this path answers |

The Dockerfile copies the adapter from `public.ecr.aws/awsguru/aws-lambda-adapter`, naming both its version tag and its digest. The digest fixes the exact content, so a re-published tag cannot change the image, and it covers both the Mac's `arm64` and the `amd64` build used by CI and Lambda.

To update the adapter:

1. Read the release notes on [GitHub](https://github.com/awslabs/aws-lambda-web-adapter/releases) for renamed or new settings.
2. Get the new digest: `docker buildx imagetools inspect public.ecr.aws/awsguru/aws-lambda-adapter:<version>`. Take the top `Digest` line, the one above `Manifests`.
3. In the Dockerfile, replace both the tag and the digest in the adapter's `COPY` line.
4. Rebuild, check the adapter with `docker run --rm corporate-ai-platform:local ls -lA /opt/extensions`, and run the Compose and collection checks.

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

This runs the Bruno command-line tool inside a Node container, so you do not need Node on your Mac. It sends every request in the collection, prints each test, and ends with a summary such as `6 (6 Passed)` and `12/12`. The first run downloads the Node image and the tool, which can take a few minutes. It also prints `Required Auth Fields are not present` before each request: that is expected, because the `Local` environment sends requests unsigned (see below).

### Run the collection against the cloud

The `Cloud` environment points at the PROD entry point (see "PROD entry point") and signs every request with your AWS session. The collection's files hold no key: `environments/cloud.yml` reads the session's temporary keys from the environment of the process that runs Bruno. `environments/local.yml` sets them to empty values, so local requests go unsigned, on your Mac and in CI.

From the command line, signed in as in "AWS CLI and sign-in", from the repository root:

```bash
( eval "$(aws configure export-credentials --profile aws-tech-learn --format env)"
  docker run --rm -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_SESSION_TOKEN \
    -v "$PWD/collections/bruno:/collection" -w /collection node:24-slim \
    npx -y @usebruno/cli@4.4.0 run --env cloud )
```

`aws configure export-credentials` puts your session's temporary keys in environment variables, and the parentheses run everything in a subshell, so the keys disappear when it ends. `-e NAME` without a value hands that variable to the container without writing the key on the command line. The run ends with `6 (6 Passed)` and `12/12`, the same as locally; the first request takes about 2 seconds when the function starts cold.

In the desktop app, Bruno must start from a shell that holds the keys: an app opened from the Dock or Finder does not see them. Quit Bruno, then:

```bash
( eval "$(aws configure export-credentials --profile aws-tech-learn --format env)"
  /Applications/Bruno.app/Contents/MacOS/Bruno >/dev/null 2>&1 & )
```

Select the `Cloud` environment and send a request or run the collection. The exported keys last at most about 15 minutes. When requests start getting `403` with `The security token included in the request is expired`, quit Bruno and start it the same way again.

## Checks

```bash
uv run ruff check .
uv run ruff format --check .
uv run pyright
uv run pytest
```

All four should finish without errors. `uv run pytest` runs the automated tests in `tests/`. It needs no running server or network, and it fails with the name of each broken test.

## Terraform checks

The infrastructure code has two parts, each with its own provider lock file:

- `infrastructure/terraform/`: the platform's cloud infrastructure, in `us-east-2`, the only region the project's AWS account allows. Today it holds the role the pipeline uses to sign in to AWS (see "Pipeline sign-in to AWS"), the image registry (see "Published images"), the PROD function and its entry point (see "PROD function" and "PROD entry point"), and the account's budget (see "Budget alerts").
- `infrastructure/terraform/state-store/`: the S3 bucket that holds the Terraform state of both parts (see "Terraform state").

Check both from the repository root:

```bash
terraform fmt -check -recursive -diff infrastructure/terraform
terraform -chdir=infrastructure/terraform init -backend=false -input=false -lockfile=readonly
terraform -chdir=infrastructure/terraform validate
terraform -chdir=infrastructure/terraform/state-store init -backend=false -input=false -lockfile=readonly
terraform -chdir=infrastructure/terraform/state-store validate
```

The format check prints each badly formatted file with the change it needs. Init downloads the AWS provider version recorded in `.terraform.lock.hcl` into an ignored `.terraform/` folder, without connecting to the state bucket. Validate ends with `Success! The configuration is valid.`, or names the file and line of each error. None of these needs an AWS account or credentials, with one exception: once you have initialized a folder against the state bucket (see "Terraform state"), its offline init still contacts S3 and fails without a session. Sign in first, or delete that folder's `.terraform/` to go back to offline-only checks.

## Terraform state

Terraform records what it created in a state file. Both parts keep theirs in one private S3 bucket, `corporate-ai-platform-tfstate-<account ID>`: the platform under `platform/terraform.tfstate`, the bucket itself under `state-store/terraform.tfstate`. The bucket is encrypted, versioned, HTTPS only, and closed to the public, and Terraform refuses to delete it. The bucket name and account ID are never written in Git: init builds the name from the account you are signed in to, so a wrong profile fails at init instead of touching another account's state.

Plan and apply run only from your Mac, never in CI. Sign in first (see "AWS CLI and sign-in"), then from the repository root:

```bash
terraform -chdir=infrastructure/terraform init -input=false -lockfile=readonly \
  -backend-config="bucket=corporate-ai-platform-tfstate-$(aws sts get-caller-identity --query Account --output text)"
terraform -chdir=infrastructure/terraform plan
```

For the bucket itself, run the same two commands with `-chdir=infrastructure/terraform/state-store`. Today both plans end with `No changes.`

While a command changes the state, Terraform locks it with a `.tflock` file next to it in the bucket. A second plan or apply fails with `Error acquiring the state lock` and shows who holds the lock. If a crashed run leaves the lock behind, and you are sure nothing else is running, release it with `terraform force-unlock <lock ID>` from the same folder.

To restore an earlier state, with no Terraform command running:

```bash
BUCKET=corporate-ai-platform-tfstate-$(aws sts get-caller-identity --query Account --output text)
aws s3api list-object-versions --bucket "$BUCKET" --prefix platform/terraform.tfstate \
  --query 'Versions[].[VersionId,LastModified,IsLatest]' --output table
aws s3api copy-object --bucket "$BUCKET" --key platform/terraform.tfstate \
  --copy-source "$BUCKET/platform/terraform.tfstate?versionId=<version ID>"
```

The copy becomes the latest version, and the replaced one stays in the history. Run a plan afterwards to see how the restored state compares with AWS.

## Pipeline sign-in to AWS

The pipeline signs in to AWS without any stored key, through GitHub OIDC. On each run, GitHub gives the workflow a short-lived signed token that says which repository, branch, and event it comes from. AWS trusts GitHub as an identity provider and lets one role, `corporate-ai-platform-github-actions`, be assumed only with a token from this repository on a push to `main`. A pull request, another branch, a fork, or another repository is refused. The role can only publish and tag images (see "Published images"), switch the PROD function to a published image (see "PROD function"), call the PROD API to smoke test it (see "Smoke test"), and switch the function back when that fails (see "Rollback"). Later steps add exactly what they need.

The provider and the role are defined in `infrastructure/terraform/github_oidc.tf` and applied from your Mac, as in "Terraform state". GitHub needs the role's ARN, which contains the account ID, so it is kept as the repository secret `AWS_ROLE_ARN` instead of in Git. GitHub masks secrets in its public logs. After an apply that creates or renames the role, store it without printing it:

```bash
terraform -chdir=infrastructure/terraform output -raw github_actions_role_arn | gh secret set AWS_ROLE_ARN
gh secret list
```

To check a run, open the `publish` job of the latest push to `main` in the Actions tab. "Sign in to AWS" succeeds, and "Check role has no other access" confirms that the role cannot list buckets. The account ID appears only as `***`.

## Published images

Every push to `main` whose checks pass publishes the platform image to a private Amazon ECR repository, `corporate-ai-platform`, defined in `infrastructure/terraform/ecr.tf`. The `publish` job does not build anything. It takes the exact image that the `container` job tested in the same run, checks that its image ID matches, and pushes it tagged with the full commit SHA. A pull request, or a push whose checks fail, publishes nothing.

Tags are immutable: pushing a different image under an existing tag is refused, and there is no `latest`. Re-running `publish` for the same commit pushes the identical image again, which changes nothing. Each image is identified by its digest, which later deployments use, never the tag. The image is a single `linux/amd64` image, the format Lambda runs.

The run's summary, at the bottom of the run page in the Actions tab, shows the commit, the tag, the digest, and the image ID. To find the digest of the image built from a commit, signed in as in "AWS CLI and sign-in":

```bash
aws ecr describe-images --repository-name corporate-ai-platform \
  --image-ids imageTag="$(git rev-parse <commit>)" --query 'imageDetails[0].imageDigest' --output text
```

`<commit>` can be any name Git understands, such as `HEAD` or a short SHA. `git rev-parse` turns it into the full SHA of the tag. An error saying the image does not exist means that commit was not published, or that its image has expired.

The pipeline's role can sign in to the registry, push to this repository, add tags, and read this repository's images. It cannot delete an image, change the repository or its rules, push to another repository, or read any other AWS resource.

Once an image passes its smoke test in PROD (see "Smoke test"), `deploy` gives it a second tag, `prod-` followed by the commit SHA. Like every tag, it never moves. So an image tagged `prod-...` has worked in PROD, and the newest of them is the image PROD runs, and the one a rollback returns to (see "Rollback").

Old images expire automatically, by three rules. ECR removes untagged images, such as leftovers from a failed push, a day after they arrive. It always keeps the newest image tagged `prod-...`, even when it is older than every other kept image, and expires older `prod-...` images. It also keeps the 9 most recent images. So the image PROD runs is never expired, even after many failed deploys, and the registry holds at most 10 images, under the 0.5 GB that ADR 0001 prices, about $0.05 a month. ECR applies the rules within a day after an image qualifies. To check the rules and the images:

```bash
aws ecr get-lifecycle-policy --repository-name corporate-ai-platform --query lifecyclePolicyText --output text
aws ecr describe-images --repository-name corporate-ai-platform \
  --query 'sort_by(imageDetails,&imagePushedAt)[].[join(`,`, imageTags || [`untagged`]),imageDigest,imageSizeInBytes,imagePushedAt]' --output table
```

The repository is persistent, like the state bucket: Terraform refuses to destroy it, and AWS refuses to delete it while it holds images. It is applied from your Mac, as in "Terraform state".

## PROD function

In PROD, the platform API runs as the Lambda function `corporate-ai-platform-api`, defined in `infrastructure/terraform/lambda.tf`, as [ADR 0001](docs/adr/0001-platform-compute-and-networking.md) decides: the published image, 512 MB, x86_64, and a 35-second timeout, the 30-second run deadline plus time to close the response. Inside the function, the Lambda Web Adapter turns each invocation into an HTTP request to Uvicorn. The function has no address of its own: callers reach it through the HTTPS entry point (see "PROD entry point"), and anyone signed in to the account can also invoke it directly, as below. Its role can only write its logs, which are kept for 30 days. Idle, it costs nothing; at a few thousand requests a month, about $0.02.

The function runs one image, by its digest, and every merge to `main` deploys it. After `publish`, the `deploy` job switches the function to the digest that run just published, waits until Lambda reports the update as successful, and checks that the function runs that digest. The run's summary then shows the deployed commit and digest. Nothing else changes: the pipeline never runs Terraform, so the function's memory, timeout, role, logs, and entry point stay as `lambda.tf` and `api_gateway.tf` define them.

Merges deploy in order. Only one `deploy` runs at a time, and each one deploys only if its commit is still the latest on `main`. Otherwise its summary says "Not deployed", because the newer commit's run deploys. Re-running an older run therefore never puts an older image back. If the newer commit then fails its checks, PROD stays on the last deployed commit until the next merge passes. A `deploy` shown as cancelled means a newer one was queued behind it.

Terraform still defines the function and applies every setting from your Mac, but ignores which image it runs, so a plan after an automatic deploy prints `No changes`. If Terraform has to create the function again, it uses the newest published image. Never change the image from your Mac with `aws lambda update-function-code`: only `deploy` changes it, to its own image or, when that fails, back to the one before (see "Rollback"). A Terraform apply that changes the function while a `deploy` runs can fail with `ResourceConflictException`; apply again once the run finishes.

To find which commit PROD runs, signed in as in "AWS CLI and sign-in":

```bash
aws ecr describe-images --repository-name corporate-ai-platform \
  --image-ids imageDigest="sha256:$(aws lambda get-function-configuration --function-name corporate-ai-platform-api --query CodeSha256 --output text)" \
  --query 'imageDetails[0].imageTags[?!starts_with(@, `prod-`)] | [0]' --output text
```

It prints the full commit SHA. `CodeSha256` is the deployed digest without its `sha256:` prefix. The query skips the image's `prod-...` tag, if it has one.

If the function does not exist, for example because you removed it to stop its costs, `deploy` fails at "Check function exists" with `The function corporate-ai-platform-api does not exist`. The pipeline's role cannot create a function, so nothing is created. Bring it back by applying from your Mac, or remove the `deploy` job as below.

To invoke it with the synthetic events in `infrastructure/lambda/events/`, signed in as in "AWS CLI and sign-in":

```bash
aws lambda invoke --function-name corporate-ai-platform-api \
  --payload fileb://infrastructure/lambda/events/get-health.json \
  --log-type Tail --query LogResult --output text /tmp/get-health.out | base64 --decode
tr '\0' '|' < /tmp/get-health.out; echo
```

The first command prints the end of the invocation's log, ending with a `REPORT` line that shows the duration, and, on a cold start, `Init Duration`. The second prints the response the way API Gateway receives it: a JSON prelude with `"statusCode":200` and the headers, eight null bytes shown as `||||||||`, then `{"status":"ok"}`. `post-retrieve.json` gets `"statusCode":501` and `{"detail":"Retrieval is not implemented yet."}`. A cold start, the first request in a new execution environment, adds about 1.5 to 2 seconds while Uvicorn starts; later requests take a few milliseconds.

To read the logs:

```bash
aws logs tail /aws/lambda/corporate-ai-platform-api --since 1h --format short
```

On a cold start, Uvicorn's startup and the adapter's own `GET /health` readiness check come first, then `EXTENSION Name: lambda-adapter State: Ready`, then the request between `START` and `END`.

The function holds no data. To remove it and stop its costs, plan and apply from your Mac:

```bash
terraform -chdir=infrastructure/terraform apply -destroy -target=aws_api_gateway_rest_api.platform \
  -target=aws_lambda_function.platform_api -target=aws_iam_role.platform_api \
  -target=aws_cloudwatch_log_group.platform_api -target=aws_ecr_repository_policy.platform
```

It destroys the entry point, which cannot work without the function (see "PROD entry point"), then the function, its role and the role's policy, its logs, and the registry policy that lets Lambda pull the image. The registry, its images, the state bucket, and the budget stay. The next apply creates everything again, so to keep it removed, also delete `api_gateway.tf`, `lambda.tf`, the `platform_api_url` output, `collections/bruno/environments/cloud.yml`, the `deploy` job in `.github/workflows/ci.yml`, and the `deploy-platform-api` and `call-platform-api` policies in `github_oidc.tf` in a commit. Until that commit, every merge fails at "Check function exists".

## Smoke test

Right after each deploy, the `deploy` job checks PROD the way a consumer would: it runs the request collection against the `Cloud` environment, over HTTPS through the entry point, signed with the pipeline's own session. Every request in the collection only reads, so the check changes nothing in PROD. It runs inside the same job, before any other deploy can start, so it checks the image that job just deployed. A run that did not deploy, because a newer commit had reached `main`, checks nothing, and pull requests never call PROD.

When every request passes, the run's summary shows a "Smoke test" table under the deployed image: each request, its status, and its tests, ending with `6 of 6 requests passed, 12/12 tests.` The first request is usually a cold start of 2 to 3 seconds.

When a request fails, the run stops there and turns red. To read it, open the `deploy` job of the run, then the "Smoke test PROD" step. It names the request, the status it got, and the failed test, for example:

```text
get-health (403 Forbidden) - 621 ms
Tests
   ✕ status is 200
      expected 403 to equal 200
   ✕ body reports ok
      expected { Object (message) } to deeply equal { status: 'ok' }
Bail: Stopping run, test failure in "Get health". Remaining 5 request(s) skipped.
```

The summary's table shows the same request with its status, and the rest as `skipped`. A `5xx` status usually means the new image does not start or answer in Lambda: read the function's logs (see "PROD function"). If PROD does not answer at all, API Gateway gives up after 29 seconds with `504`, so the step fails in about half a minute.

A failed smoke test puts PROD back on the image it ran before (see "Rollback"). When every request passes, `deploy` tags the image `prod-...` (see "Published images").

To try the check from your Mac, run the collection against `Cloud` as in "Run the collection against the cloud". Without credentials, it shows exactly what a failure looks like: every request is unsigned, so `Get health` gets `403` and the run stops.

## Rollback

When a deploy or its smoke test fails, the same `deploy` job puts PROD back on the image it ran before. Before switching, the job records which image the function runs and its commit; the log shows it as `corporate-ai-platform-api runs sha256:... from <commit> before this deploy.` If "Deploy image", "Record deployed image", or "Smoke test PROD" then fails, the "Roll back" step switches the function back to that digest, waits until Lambda reports the update as successful, and checks it. "Smoke test after rollback" then runs the collection again against the restored image.

The run stays red, so the broken commit stays visible. Its summary shows a "Rollback" table with the removed commit and digest and the restored commit and digest, then a "Smoke test" table for the failed check and a "Smoke test after rollback" table for the second one. PROD now runs an older commit than `main`; the commit lookup in "PROD function" prints it. Fix forward: merge a fix, or a `git revert` of the commit that broke it. That merge deploys and smoke tests its own image as usual. A merge waiting behind the rollback starts only after it ends, so the rollback never replaces a newer image.

Read the second table to tell where the problem is:

- It passes: the new image was the problem, and PROD answers again. Read the failed request in "Smoke test PROD" and the function's logs (see "PROD function").
- It fails too, and "Smoke test after rollback" ends with `Rolling back did not fix PROD`: the cause is outside the image, such as the entry point, its resource policy, or the pipeline's permissions. PROD keeps the restored image. Check "PROD entry point" from your Mac.

The job does not roll back, and says why, in two cases. `already ran sha256:... before this run, so there is no earlier image to restore` means the run re-deployed the image PROD already ran, for example on a re-run. `Cannot roll back: sha256:... is no longer in the registry` means the earlier image expired. In both cases PROD keeps the new image: fix forward.

A failure before the image changes, such as "Check function exists", changes nothing and rolls nothing back. A failure in "Tag image as passed in PROD" turns the run red, but the image passed its smoke test, so PROD keeps it. Re-run the job to tag it. Never cancel a running `deploy`: a cancelled job skips its rollback. If one is cancelled after "Deploy image", re-run it or merge again. Never switch the image from your Mac.

## PROD entry point

Callers reach the platform API over HTTPS at:

```text
https://yiibzq3c9i.execute-api.us-east-2.amazonaws.com/prod
```

This is an API Gateway REST API, `corporate-ai-platform-api`, defined in `infrastructure/terraform/api_gateway.tf`, as [ADR 0001](docs/adr/0001-platform-compute-and-networking.md) decides. It sends every path and method to the PROD function, so `/health`, `/v1/rag/retrieve`, and any route added later work with no change to the entry point. It costs nothing while idle, and about a cent a month at a few thousand requests. `terraform -chdir=infrastructure/terraform output -raw platform_api_url` prints the same address.

Every request must be signed with AWS Signature Version 4 (SigV4): the caller signs it with its own short-lived AWS credentials, and API Gateway checks the signature with IAM, so there is no password or key to create or store. A request without a valid signature gets `403`, with `Missing Authentication Token` or `The security token included in the request is invalid`, and never reaches the function. `/health` still has no authentication inside the app, but in the cloud it needs a signature like everything else.

Two callers are allowed today: your `aws login` session, as `AccountFullAccessRole`, and the pipeline's role, `corporate-ai-platform-github-actions`, which runs the smoke test after each deploy (see "Smoke test"). The API's resource policy refuses every other principal, even a role in this account whose own permissions would allow it, and no other account can call it. banking-api gets access in 01B.07 the same way the pipeline did: its role is added to the resource policy's list and given `execute-api:Invoke` on this API.

To send a signed request from the command line, signed in as in "AWS CLI and sign-in", from the repository root:

```bash
( eval "$(aws configure export-credentials --profile aws-tech-learn --format env)"
  curl -s --aws-sigv4 "aws:amz:us-east-2:execute-api" \
    --variable %AWS_ACCESS_KEY_ID --variable %AWS_SECRET_ACCESS_KEY --variable %AWS_SESSION_TOKEN \
    --expand-user '{{AWS_ACCESS_KEY_ID}}:{{AWS_SECRET_ACCESS_KEY}}' \
    --expand-header 'x-amz-security-token: {{AWS_SESSION_TOKEN}}' \
    https://yiibzq3c9i.execute-api.us-east-2.amazonaws.com/prod/health; echo )
```

It prints `{"status":"ok"}`. As in "Run the collection against the cloud", the keys live only in the subshell. curl reads them from the environment with `--variable`, so they never appear on the command line; this needs curl 8.3 or later, and macOS ships 8.7. For the retrieve endpoint, add `-X POST -H 'Content-Type: application/json' -d '...'` with a body as in "Retrieve request", and change the path. To send the same request without a signature, drop every option but `-s`: it gets `403`.

The connection between API Gateway and the function uses response streaming. A long answer from a later phase can then stream past the 29 seconds API Gateway allows for a response returned whole. Today's responses are short and arrive through the same path unchanged.

The stage has a rate cap of 5 requests per second with a burst of 5, but AWS applies stage limits only as best-effort targets. In tests, it refused none of 30 requests sent at once, nor of 60 sent at about 12 a second. The ceiling that holds today is the account's Lambda concurrency limit, 10 requests running at once across all its functions: a request beyond it gets `500` from API Gateway and never reaches the app.

In the API Gateway console, the Test tab of a method also works, for example `ANY /{proxy+}` with method `GET` and path `health`. Like a direct invoke of the function, it skips the signature and the rate cap.

The entry point holds no data. To remove it and stop its costs, plan and apply from your Mac:

```bash
terraform -chdir=infrastructure/terraform apply -destroy -target=aws_api_gateway_rest_api.platform
```

It destroys the API with its stage, methods, and resource policy, the function's two permissions for API Gateway, and the pipeline's permission to call the API. The function, the registry, the state bucket, and the budget stay. Until the entry point is back, every deploy fails its smoke test. The next apply creates it again with a new address, so to keep it removed, delete `api_gateway.tf`, the `platform_api_url` output, and `collections/bruno/environments/cloud.yml` in a commit. A re-created API has a new address: update it here, in `AGENTS.md`, and in `cloud.yml` in the same commit.

## Budget alerts

The AWS account has one monthly budget, `account-monthly-cost`, defined in `infrastructure/terraform/budgets.tf`. It is $11, the sum of the approved monthly ceilings: $10 for the API in [ADR 0001](docs/adr/0001-platform-compute-and-networking.md) and $1 for the SDK's package registry in [`corporate-ai-sdk`'s ADR 0001](https://github.com/Mangamicker/corporate-ai-sdk/blob/main/docs/adr/0001-sdk-package-registry.md). It counts spend before credits and refunds, so the free plan credits do not hide anything. AWS emails an alert when the month's actual spend passes $5.50 and $11, and when its forecast for the month passes $11. Budgets and email alerts cost nothing.

The addresses are personal data and this repository is public, so they live only in a local file that Git ignores. Create it once on your Mac, from the repository root, before any plan or apply:

```bash
echo 'budget_alert_emails = ["you@example.com"]' > infrastructure/terraform/alerts.auto.tfvars
```

Terraform reads it automatically and never prints the addresses. After the apply that adds an address, AWS asks that address to confirm by email. Confirm it right away: an alert that fires before then is lost, and AWS sends each alert only once a month. To change an address, edit the file. To change the amount, edit `limit_amount` in `budgets.tf`. Then plan and apply as in "Terraform state". Raise the amount only together with a new cost approval, to the sum of every approved monthly ceiling.

To check the budget and its spend:

```bash
aws budgets describe-budget --account-id "$(aws sts get-caller-identity --query Account --output text)" \
  --budget-name account-monthly-cost
```

An alert is a warning, not a limit: AWS keeps every resource running and billing. When one arrives, find the service that is spending in the billing console. If the forecast or the bill passes an approved ceiling, stop and reopen that decision before spending more. AWS refreshes the spend up to three times a day, so an alert can arrive hours after the spend, and the forecast alert needs several weeks of history before it can fire.

## Continuous integration

GitHub Actions runs five jobs on every push to `main`. Pull requests into `main` run the first three:

- `checks` runs the same four checks, after installing from `uv.lock`.
- `container` starts the core profile, which builds the image and waits until it is healthy, then runs the collection from the command line as above, and records the tested image's ID in the run's summary. On pushes to `main` it also hands the image to `publish`. If something fails, it prints the container logs. It always stops the profile at the end.
- `terraform` runs the Terraform checks for both parts with Terraform 1.17.3. It never signs in to AWS.
- `publish`, only on pushes to `main` and only after the other three pass, signs in to AWS with the role above and publishes the tested image (see "Published images").
- `deploy`, after `publish`, switches the PROD function to the image `publish` just pushed, one run at a time and only for the latest commit on `main` (see "PROD function"), then smoke tests PROD (see "Smoke test"). If either fails, it puts back the image PROD ran before and smoke tests it again (see "Rollback").

If any step fails, the run fails and names the step; a failing test or request is named in its log.

See the results in the pull request's Checks tab, next to each commit on `main`, in the [Actions tab](https://github.com/Mangamicker/corporate-ai-platform/actions/workflows/ci.yml), or in the badge at the top of this README. If the four checks, the collection, and the Terraform checks pass on your machine, they pass in CI.

## Architecture decisions

Decisions that later steps build on are recorded in `docs/adr/`:

- [0001: Platform API compute, streaming, and authentication](docs/adr/0001-platform-compute-and-networking.md): how the API runs in AWS and how requests reach it: Lambda with the Lambda Web Adapter, an API Gateway REST API with IAM authentication and streaming, and no VPC, with its costs and limits.
- [Options compared](docs/adr/comparison.md): every compute, entry point, network, streaming, and authentication option analyzed, by cost, request duration, and authentication.
