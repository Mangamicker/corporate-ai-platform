# AGENTS.md

Instructions for `corporate-ai-platform`. Rules shared by every repository live in the workspace `AGENTS.md`; this file covers only this repository.

## Responsibility

The reusable corporate AI platform: RAG, ingestion, models, the generic agent runtime, tools and MCP, memory, guardrails, evals, and FinOps. It knows nothing about banking: banking tools, workflows, and calculations live in `banking-api`.

Owned artifacts: the platform API and its workers, and the platform OpenAPI document.

## Current folders

```text
corporate-ai-platform/
  .cursor/specs/      Specs for this repository
  .github/workflows/ci.yml   CI workflow: Python checks, container and collection, Terraform checks, on pull requests and pushes to `main`; image publishing and PROD deployment on pushes to `main`
  src/api/            FastAPI application (`api.main:app`)
    health.py         `GET /health` router and `HealthResponse`
    rag.py            `POST /v1/rag/retrieve` router, `RetrieveRequest`, `NotImplementedResponse`
  collections/bruno/  Bruno collection `Corporate AI Platform`, OpenCollection YAML
    opencollection.yml   Collection settings: default environment `Local`; SigV4 auth (`execute-api`, `us-east-2`) from the `awsAccessKeyId`, `awsSecretAccessKey`, `awsSessionToken` variables, inherited by every request
    environments/     `Local` (`baseUrl`, empty AWS variables, so unsigned) and `Cloud` (the PROD address, AWS variables from `process.env`)
    get-health.yml    `Get health` request and its tests
    retrieve*.yml     `Retrieve` (501) and four invalid retrieve requests (422), with tests
  tests/              Pytest suite
    conftest.py       `client` fixture: in-memory `TestClient` over `api.main:app`
    unit/             API tests that need no server, network, or adapter
  infrastructure/docker/Dockerfile   Two-stage image: locked runtime dependencies, non-root user, Lambda Web Adapter 1.1.0 pinned by digest
  infrastructure/lambda/events/   Synthetic API Gateway REST proxy events for direct invocations: `get-health.json`, `post-retrieve.json`
  infrastructure/terraform/   Platform root module
    github_oidc.tf    GitHub OIDC provider and role `corporate-ai-platform-github-actions`: trusted only for pushes to `main`; inline policies `publish-platform-image`, `deploy-platform-api`, and `call-platform-api`
    ecr.tf            ECR repository `corporate-ai-platform`: immutable tags, AES256, scan on push off, `prevent_destroy`; lifecycle policy: untagged expire after 1 day, keep the newest `prod-` tagged image, keep the 9 most recent
    lambda.tf         PROD function `corporate-ai-platform-api`: image by digest, set by CI's `deploy` job (Terraform ignores `image_uri` and uses the newest image only when it creates the function), 512 MB, x86_64, 35 s; role `corporate-ai-platform-api-lambda` with only `write-own-logs`; log group kept 30 days; repository policy letting Lambda pull for this function only
    api_gateway.tf    PROD entry point: Regional REST API `corporate-ai-platform-api`, `ANY /` and `ANY /{proxy+}` with `AWS_IAM`, Lambda proxy integrations in `STREAM` mode, stage `prod` with a 5/s, burst 5 target; resource policy denying every principal but `AccountFullAccessRole` and the pipeline role; Lambda permissions for the `prod` stage and the console's `test-invoke-stage`
    budgets.tf        Budget `account-monthly-cost`: $11 a month for the whole account, before credits and refunds, email alerts at 50% and 100% actual and 100% forecast, `prevent_destroy`
    outputs.tf        `github_actions_role_arn`, copied into the `AWS_ROLE_ARN` repository secret; `platform_api_url`, the PROD address
    versions.tf       Terraform `~> 1.17` and AWS provider `~> 6.75`
    providers.tf      `aws` provider, region from `var.aws_region`
    variables.tf      `aws_region` input, default `us-east-2`; `budget_alert_emails`, sensitive, no default
    alerts.auto.tfvars   Local only, ignored by Git: the alert addresses, loaded automatically by plan and apply
    backend.tf        S3 backend, key `platform/terraform.tfstate`, native lock; bucket given at init
    .terraform.lock.hcl   Exact AWS provider build and hashes (`darwin_arm64`, `linux_amd64`), committed
    state-store/      Root module for the state bucket, with its own lock file
      main.tf         Bucket `corporate-ai-platform-tfstate-<account ID>`: versioned, AES256, public access blocked, HTTPS only, `prevent_destroy`
      backend.tf      S3 backend in its own bucket, key `state-store/terraform.tfstate`
      versions.tf, providers.tf, variables.tf, outputs.tf   Same pins and region as the platform; output `bucket`
  docs/adr/           Architecture decision records
    0001-platform-compute-and-networking.md   Accepted stack: Lambda with LWA, REST API with `AWS_IAM` and streaming, no VPC; costs, limits, out of scope (AI-00013)
    comparison.md     Every compute, entry point, network, streaming, and authentication option analyzed, with costs
  .dockerignore       Allowlist of the build context: `pyproject.toml`, `uv.lock`, `README.md`, `src/`
  compose.yaml        Local services by profile; today only `platform-api` in `core`, with its health check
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

### Terraform

Requires Terraform `1.17` or a later 1.x (`brew tap hashicorp/tap && brew install hashicorp/tap/terraform`; Homebrew's core catalogue has no `terraform` formula). Ready when `terraform version` prints it.

| Purpose | Command |
| --- | --- |
| Terraform format | `terraform fmt -check -recursive -diff infrastructure/terraform` |
| Terraform init | `terraform -chdir=infrastructure/terraform init -backend=false -input=false -lockfile=readonly` |
| Terraform validate | `terraform -chdir=infrastructure/terraform validate` |
| Same for the state store | init and validate above with `-chdir=infrastructure/terraform/state-store` |
| Refresh the lock file (after a provider change) | `terraform -chdir=infrastructure/terraform providers lock -platform=darwin_arm64 -platform=linux_amd64`, and the same in `state-store/` |

None needs AWS credentials: init skips the backend, and validate does not configure the provider. One exception: in a working copy already initialized against the store, the offline init still contacts S3 and fails without a session. Validate keeps working offline. Sign in first, or delete that root module's `.terraform/` to get back to an offline-only copy like CI's. Format prints each unformatted file with its diff and exits non-zero. Init fails if `.terraform.lock.hcl` does not match `versions.tf`. Validate prints `Success! The configuration is valid.` or each error with its file and line. Validate does not check the root module's `provider` blocks: an undeclared variable or an unknown argument there passes, and shows up only at the first `plan`. Review provider blocks by hand. Validate does not check backend values either: a wrong key or region fails only at init against the store.

### Terraform state and AWS sign-in

Plan and apply need AWS CLI `2.32` or later (`brew install awscli`; an AWS CLI 1.x earlier in `PATH` must be removed). The account is a project from AWS's new sign-up experience: `aws login` signs in with the user's AWS Builder ID and returns a short-lived session for `AccountFullAccessRole`. There are no IAM users or access keys. The profile `aws-tech-learn`, region `us-east-2`, exists only on the Mac and is shared by every repository in the workspace. Run from the repository root:

| Purpose | Command |
| --- | --- |
| Sign in | `aws login --profile aws-tech-learn`, then `export AWS_PROFILE=aws-tech-learn` |
| Check the account | `aws sts get-caller-identity` |
| Init against the store | `terraform -chdir=infrastructure/terraform init -input=false -lockfile=readonly -backend-config="bucket=corporate-ai-platform-tfstate-$(aws sts get-caller-identity --query Account --output text)"` |
| Plan | `terraform -chdir=infrastructure/terraform plan` |
| Same for the state store | init and plan above with `-chdir=infrastructure/terraform/state-store` |

Both plans print `No changes.` today. The platform plan needs the local `alerts.auto.tfvars` (see "AWS budget"); without it, plan asks for `budget_alert_emails`, or fails with `-input=false`. A second run while the state is locked fails with `Error acquiring the state lock`. A Terraform process that is killed, not cancelled, leaves its `.tflock` behind: confirm that no run is active, then use `terraform force-unlock <ID>`. The agent's shell stops background processes when a command ends, so never leave an apply waiting in the background. The restore steps, with `aws s3api list-object-versions` and `copy-object`, are in the README under "Terraform state".

### Pipeline sign-in to AWS

The `CI` workflow signs in to AWS through GitHub OIDC, never with access keys. The role `corporate-ai-platform-github-actions` trusts only tokens whose `aud` is `sts.amazonaws.com` and whose `sub` is `repo:Mangamicker@102830288/corporate-ai-platform@1488714497:ref:refs/heads/main`, the immutable format GitHub uses for repositories created after 2026-07-15. Pull requests, other branches, tags, and environments get a different `sub`, and AWS refuses them. It has three inline policies. `publish-platform-image` allows `ecr:GetAuthorizationToken` on `*`, the only resource that action accepts, and `ecr:BatchCheckLayerAvailability`, `InitiateLayerUpload`, `UploadLayerPart`, `CompleteLayerUpload`, `PutImage`, `BatchGetImage`, and `DescribeImages` on the `corporate-ai-platform` repository only. `deploy-platform-api` allows `lambda:UpdateFunctionCode` and `GetFunctionConfiguration` on the function `corporate-ai-platform-api` only, and `ecr:BatchGetImage` and `GetDownloadUrlForLayer` on the repository, which AWS requires of the identity that sets a function's image. `call-platform-api` allows `execute-api:Invoke` on the entry point's `prod` stage only (`<API>/prod/*/*`), for the smoke test. `deploy` also uses `publish-platform-image`'s `BatchGetImage` and `PutImage` to tag an image `prod-<commit>`, and its `DescribeImages` to find a digest's commit; a rollback needs only `deploy-platform-api`. The role cannot create, delete, configure, invoke, or publish versions of a function, pass a role, or call another API or stage.

| Purpose | Command |
| --- | --- |
| Current subject prefix | `gh api repos/Mangamicker/corporate-ai-platform/actions/oidc/customization/sub` |
| Store the role ARN after an apply | `terraform -chdir=infrastructure/terraform output -raw github_actions_role_arn \| gh secret set AWS_ROLE_ARN` |
| Inspect the role | `aws iam get-role --role-name corporate-ai-platform-github-actions`, `aws iam get-role-policy --role-name corporate-ai-platform-github-actions --policy-name publish-platform-image` (or `deploy-platform-api`, `call-platform-api`) |

`AWS_ROLE_ARN` is a repository secret only so that GitHub masks the account ID in public logs; it is not a credential. Pipe it as above so the ARN is never printed. If AWS answers `Not authorized to perform sts:AssumeRoleWithWebIdentity` on `main`, compare the subject prefix with `github_oidc.tf`.

### AWS budget

`budgets.tf` defines `account-monthly-cost`, the account's only budget. Its amount is the sum of the approved monthly ceilings, today $11: $10 from ADR 0001 and $1 from `corporate-ai-sdk`'s ADR 0001 for its package registry. It counts spend before credits and refunds, because the free plan credits would otherwise show $0. It emails the addresses in `alerts.auto.tfvars` when actual spend passes 50% and 100%, and when the forecast passes 100%. Budgets and email alerts are free; budgets with actions and budget reports are not, and are not used.

| Purpose | Command |
| --- | --- |
| Create the address file (once per Mac) | `echo 'budget_alert_emails = ["you@example.com"]' > infrastructure/terraform/alerts.auto.tfvars` |
| Inspect the budget | `aws budgets describe-budget --account-id "$(aws sts get-caller-identity --query Account --output text)" --budget-name account-monthly-cost` |
| Inspect the alerts | `aws budgets describe-notifications-for-budget --account-id "$(aws sts get-caller-identity --query Account --output text)" --budget-name account-monthly-cost` |

A new address receives nothing until it is verified with AWS: confirm AWS's verification email right after the apply that adds it. An alert that fires before then is lost, and AWS sends each alert only once a month. `describe-notifications-for-budget` prints `None` as the threshold type of the three alerts: AWS omits the default, `PERCENTAGE`. AWS refreshes budget spend up to three times a day, so an alert can arrive hours after the spend. The forecast alert stays silent until AWS has several weeks of usage history. An alert does not stop or limit anything: find the spending service in the billing console, and if a forecast or bill passes an approved ceiling, reopen that decision before more is spent.

### Image registry

`ecr.tf` defines the private ECR repository `corporate-ai-platform`, the platform's first paid resource: about $0.05 a month for at most 10 images, inside the ADR 0001 ceiling. The `publish` CI job pushes one image per push to `main`, tagged with the full commit SHA; nothing else pushes. Tags are immutable, so a tag always names the same digest: pushing a different digest under it fails with `ImageTagAlreadyExistsException`, and pushing the same digest again changes nothing. Deployments use the digest, never the tag.

| Purpose | Command |
| --- | --- |
| Digest of a commit's image | `aws ecr describe-images --repository-name corporate-ai-platform --image-ids imageTag="$(git rev-parse <commit>)" --query 'imageDetails[0].imageDigest' --output text` |
| List images | ``aws ecr describe-images --repository-name corporate-ai-platform --query 'sort_by(imageDetails,&imagePushedAt)[].[join(`,`, imageTags \|\| [`untagged`]),imageDigest,imageSizeInBytes,imagePushedAt]' --output table`` |
| Expiry rule | `aws ecr get-lifecycle-policy --repository-name corporate-ai-platform --query lifecyclePolicyText --output text` |
| Preview the expiry rule | `aws ecr start-lifecycle-policy-preview --repository-name corporate-ai-platform`, then `aws ecr get-lifecycle-policy-preview --repository-name corporate-ai-platform` until `status` is `COMPLETE` |
| Inspect the manifest | `aws ecr batch-get-image --repository-name corporate-ai-platform --image-ids imageDigest=<digest> --query 'images[0].imageManifest' --output text` |

`describe-images` fails with `ImageNotFoundException` for a commit that was never published or whose image expired. ECR applies the expiry rule within 24 hours after an image qualifies. Images are about 51 MB compressed. The preview's `--lifecycle-policy-text` tries a different rule without applying it. An image that matches a rule's tag selection is never expired by a lower-priority rule, which still counts it: that is how rule 1 keeps untagged images for a day, and how rule 2 protects `prod-` images from rule 3. `deploy` tags an image `prod-<commit>` only after its smoke test passes, so the newest `prod-` image, by push date, is the one PROD runs and the one a rollback returns to. Rule 2 keeps it and expires older `prod-` images; rule 3 keeps the 9 most recent; so at most 10 images stay, and the image PROD runs never expires. A new image between its deploy and its tag is the newest pushed, which rule 3 keeps. An image has two tags once it passes: read a commit from its tags with ``imageTags[?!starts_with(@, `prod-`)] | [0]``, never `imageTags[0]`. Never print the repository URI or the registry address: both contain the account ID.

### PROD function

`lambda.tf` defines the Lambda function `corporate-ai-platform-api`, which runs the published image as ADR 0001 decides. CI's `deploy` job sets its image on every push to `main` (see "Continuous integration"). The function's `image_uri` is the repository URL with the digest of `data.aws_ecr_image.platform` (`most_recent = true`), used only when Terraform creates the function; `lifecycle.ignore_changes = [image_uri]` keeps Terraform from undoing a deploy, so a plan after one prints `No changes`. Lambda puts a function in `Failed` when its image disappears, which the `prod-` expiry rule prevents. The function has no function URL. Its resource-based policy, from `api_gateway.tf`, lets only the entry point's `prod` stage and its console tests invoke it, besides principals of this account. Its role can only create streams in and write to its own log group. The Lambda service, not the role, pulls the image, under a repository policy limited by `aws:SourceArn` to this function.

| Purpose | Command |
| --- | --- |
| Deploy | Merge to `main`; the run's summary shows the deployed commit and digest, and a "Rollback" table if it rolled back |
| Commit PROD runs | ``aws ecr describe-images --repository-name corporate-ai-platform --image-ids imageDigest="sha256:$(aws lambda get-function-configuration --function-name corporate-ai-platform-api --query CodeSha256 --output text)" --query 'imageDetails[0].imageTags[?!starts_with(@, `prod-`)] \| [0]' --output text`` |
| Invoke with a synthetic event | `aws lambda invoke --function-name corporate-ai-platform-api --payload fileb://infrastructure/lambda/events/get-health.json --log-type Tail --query LogResult --output text /tmp/get-health.out \| base64 --decode`, then `tr '\0' '\|' < /tmp/get-health.out` |
| Logs | `aws logs tail /aws/lambda/corporate-ai-platform-api --since 1h --format short` |
| Configuration | `aws lambda get-function-configuration --function-name corporate-ai-platform-api --query '{mem:MemorySize,arch:Architectures,timeout:Timeout,sha:CodeSha256,state:State}'` |
| Remove the deployment | `terraform -chdir=infrastructure/terraform apply -destroy -target=aws_api_gateway_rest_api.platform -target=aws_lambda_function.platform_api -target=aws_iam_role.platform_api -target=aws_cloudwatch_log_group.platform_api -target=aws_ecr_repository_policy.platform` |

The function is in response stream mode, and the AWS CLI 2.x has no streaming invoke, so `aws lambda invoke` gets the response buffered. The output file holds LWA's prelude (`{"statusCode":200,"headers":{...},"cookies":[]}`), eight null bytes, then the body: `{"status":"ok"}` for `get-health.json`, and `501` with `{"detail":"Retrieval is not implemented yet."}` for `post-retrieve.json`. `CodeSha256` is the deployed digest without `sha256:`. Measured on 2026-12-11: a cold start adds 1.4 to 2.2 s of `Init Duration`, a warm request takes about 3 ms, and Lambda sometimes starts environments ahead of a burst, whose first request then shows no `Init Duration`. Container-image functions log no `INIT_START`; a cold start shows Uvicorn's startup and LWA's readiness `GET /health` before `EXTENSION Name: lambda-adapter State: Ready`. LWA's `app is not ready after 2000ms` at a cold start is informational. The removal includes the entry point, whose integrations and permissions depend on the function (18 resources, with the function role's inline policy and the pipeline's `call-platform-api`). The next apply recreates everything, so a lasting removal also deletes `api_gateway.tf`, `lambda.tf`, the `platform_api_url` output, `collections/bruno/environments/cloud.yml`, the `deploy` job, and the `deploy-platform-api` and `call-platform-api` policies in a commit. Until then, every push to `main` fails at "Check function exists" with `The function corporate-ai-platform-api does not exist`, and nothing is created.

### PROD entry point

`api_gateway.tf` defines the REST API `corporate-ai-platform-api`, Regional, on the address AWS assigned: `https://yiibzq3c9i.execute-api.us-east-2.amazonaws.com/prod` (output `platform_api_url`). `ANY /` and `ANY /{proxy+}` send every path and method to the function through Lambda proxy integrations whose URI is the function's `response_streaming_invoke_arn` and whose `response_transfer_mode` is `STREAM`, with the default 29 s timeout. Both methods are `AWS_IAM`, with no API key or authorizer. The resource policy has one statement, `DenyAllButAllowedCallers`: deny `execute-api:Invoke` to any principal whose `aws:PrincipalArn` is neither `AccountFullAccessRole`'s ARN (path `/managed/`) nor the pipeline role's (`AI-00020`, for the smoke test). Without it, four unused roles with `PowerUserAccess` (`PowerUserRole`, `PowerUser-lambda-1`, and two `AmplifyGen3Execution-*`, assumable only by the Lambda and Amplify services, created outside this project) could call the API. The deployment's `triggers` hash only the fields the file sets plus the policy document, and the deployment `depends_on` the policy, because a resource policy takes effect only in a later deployment.

| Purpose | Command |
| --- | --- |
| Signed request | `( eval "$(aws configure export-credentials --profile aws-tech-learn --format env)"; curl -s --aws-sigv4 "aws:amz:us-east-2:execute-api" --variable %AWS_ACCESS_KEY_ID --variable %AWS_SECRET_ACCESS_KEY --variable %AWS_SESSION_TOKEN --expand-user '{{AWS_ACCESS_KEY_ID}}:{{AWS_SECRET_ACCESS_KEY}}' --expand-header 'x-amz-security-token: {{AWS_SESSION_TOKEN}}' https://yiibzq3c9i.execute-api.us-east-2.amazonaws.com/prod/health )` |
| Console-style test | `aws apigateway test-invoke-method --rest-api-id yiibzq3c9i --resource-id "$(aws apigateway get-resources --rest-api-id yiibzq3c9i --query "items[?path=='/{proxy+}'].id" --output text)" --http-method GET --path-with-query-string /health --query '{status:status,body:body}'` |
| Methods | `aws apigateway get-resources --rest-api-id yiibzq3c9i --embed methods` |
| Resource policy | `aws apigateway get-rest-api --rest-api-id yiibzq3c9i --query policy --output text` (holds the account ID: do not paste it anywhere) |
| Stage throttling | `aws apigateway get-stage --rest-api-id yiibzq3c9i --stage-name prod --query 'methodSettings'` |
| Function policy | `aws lambda get-policy --function-name corporate-ai-platform-api --query Policy --output text` (holds the account ID) |
| Remove the entry point | `terraform -chdir=infrastructure/terraform apply -destroy -target=aws_api_gateway_rest_api.platform` |

The signed request prints `{"status":"ok"}`; it needs curl 8.3 or later for `--variable` (macOS has 8.7.1), which keeps the keys off the command line, and the subshell ends their life with the command. `export-credentials` returns the session's current keys, valid at most about 15 minutes. Unsigned requests get `403` `{"message":"Missing Authentication Token"}`, made-up keys get `403` `The security token included in the request is invalid`, and neither reaches the function. A signed but denied caller gets a `403` naming its ARN, which holds the account ID: never paste it. Results on 2026-12-11: the first signed request after the apply took 2.3 s (cold start), later ones about 0.2 s from the Mac. The stage throttle (5/s, burst 5) is a best-effort target and refused none of 30 parallel requests nor of 60 at about 12/s; the account's 10 concurrent Lambda executions refused 18 of the 30 as `500` (Lambda `Throttles`), before the app ran. `test-invoke-method`, like the console's Test tab, skips the signature and the throttle, needs `apigateway:POST` on the API, and returns the body through `STREAM`. Removing the entry point destroys 13 resources, including the pipeline's `call-platform-api`, and keeps the function; until it is back, every deploy fails its smoke test, and a lasting removal also deletes the smoke test steps. a re-created API gets a new ID, so update the address here, in the README, and in `cloud.yml` together. The simulator does not fill in `aws:PrincipalArn` by itself: pass `--resource-policy` and the role's ARN as that context key to check a caller.

### Container

Requires Docker Engine in a Colima virtual machine, with the `docker` CLI and `docker-buildx` (Homebrew: `brew install colima docker docker-buildx docker-compose`, where `docker-compose` is needed only for Compose below). Docker Desktop is not used. Ready when `docker version` shows a `Server` section and `docker buildx version` prints a version. Install steps are in the README.

| Purpose | Command |
| --- | --- |
| Start the engine | `colima start` (stop it with `colima stop`) |
| Build | `docker build -f infrastructure/docker/Dockerfile -t corporate-ai-platform:local .` |
| Run | `docker run --rm --name corporate-ai-platform -p 127.0.0.1:8001:8001 corporate-ai-platform:local` |
| Stop | `Ctrl+C`, or `docker stop corporate-ai-platform` |
| Logs | `docker logs corporate-ai-platform` |

With the container running, the health, retrieve, and Bruno checks above work unchanged. Stop the local `uv run uvicorn` server first: with Colima, a taken port 8001 does not make `docker run` fail, and requests keep reaching the local server. `docker logs` shows whether the container received them.

The image carries Lambda Web Adapter (LWA) 1.1.0 at `/opt/extensions/lambda-adapter`, as [ADR 0001](docs/adr/0001-platform-compute-and-networking.md) decides. In Lambda, the adapter receives each invocation and forwards it as HTTP to Uvicorn. Outside Lambda nothing starts it: Docker runs only `CMD`, so the image behaves the same locally, in Compose, and in CI, and the logs show only Uvicorn. It reads three settings from the image's `ENV`: `AWS_LWA_INVOKE_MODE=response_stream`, `AWS_LWA_PORT=8001`, and `AWS_LWA_READINESS_CHECK_PATH=/health`. Any status from 100 to 499 on `/health` counts as ready, LWA's default.

| Purpose | Command |
| --- | --- |
| Adapter in the image | `docker run --rm corporate-ai-platform:local ls -lA /opt/extensions` |
| Adapter settings | `docker image inspect corporate-ai-platform:local --format '{{json .Config.Env}}'` |
| Digest of an adapter version | `docker buildx imagetools inspect public.ecr.aws/awsguru/aws-lambda-adapter:<version>`, the top `Digest` line |

The adapter's `COPY` names its tag and its manifest list digest. The digest decides the content, and covers both `linux/arm64` (the Mac) and `linux/amd64` (CI and Lambda). The update steps are in the README under "Lambda Web Adapter".

### Compose

Also requires the Docker Compose plugin (`brew install docker-compose`), found through the same `cliPluginsExtraDirs` key. Ready when `docker compose version` prints a version. Pass `--profile core` on every command.

| Purpose | Command |
| --- | --- |
| Start | `docker compose --profile core up -d --wait` |
| Status | `docker compose --profile core ps` |
| Logs | `docker compose --profile core logs -f platform-api` |
| Stop | `docker compose --profile core down` |

Start rebuilds the image from the current code (`pull_policy: build`) and returns only once the health check passes. It exits non-zero if the API turns unhealthy, about 30 seconds after a failing start. Status shows `Up ... (healthy)`. In the logs, `GET /health` lines from `127.0.0.1` are the health check, every 10 seconds; requests from the Mac come from the Docker network gateway, such as `172.18.0.1`. Port 8001 is shared with the local run and the plain container, so run only one of the three.

### Continuous integration

`.github/workflows/ci.yml` (workflow `CI`) runs on every pull request into `main` and every push to `main`, on `ubuntu-24.04`, with five jobs. The first three run in parallel, `publish` waits for them, and `deploy` waits for `publish`:

- `checks`: Checkout, Set up uv (`0.13.1`), Install (`uv sync --locked`), Lint, Format, Type check, and Test, running the same commands as the table above. The first failing step fails the job and the later ones are skipped.
- `container`: Checkout, Start core profile (`docker compose --profile core up -d --wait`), Run Bruno collection (the command in the Bruno section), Record image ID (job output `image-id` and the summary), Save image and Upload image (only on pushes to `main`: `docker save` to artifact `platform-image`, kept 1 day), Show container logs (only when a step failed), and Stop core profile (always). It uses the runner's own Docker Engine and Compose with the same `compose.yaml` and Dockerfile. The runner uses Docker's classic image store, so the image ID is the config digest that the pushed manifest keeps.
- `terraform`: Checkout, Set up Terraform (`1.17.3`, wrapper off), Format, Init, Validate, Init state store, and Validate state store, running the offline Terraform commands above. It never signs in to AWS.
- `publish`: only on pushes to `main`, after `checks`, `container`, and `terraform` pass; skipped on pull requests. No checkout. Download image, Load image (fails unless the ID equals `container`'s and the image is `linux/amd64`), Sign in to AWS (`aws-actions/configure-aws-credentials`, role from the `AWS_ROLE_ARN` secret, `us-east-2`, 15-minute session, account ID masked), Sign in to registry (address built from the session into `$GITHUB_ENV`, password piped to `docker login`), Push image (tag = full commit SHA), Record published image (fails unless the manifest is a single image whose config digest equals the tested ID, then writes commit, tag, digest, image ID, media type, and size to the summary, and the digest to job output `digest`), Check role has no other access (fails if `aws s3api list-buckets` succeeds), and Sign out of registry (always). Re-running it for a published commit pushes the same digest under the same tag, which ECR accepts as a no-op; `imagePushedAt` does not change.
- `deploy`: only on pushes to `main`, after `publish`. 20-minute limit, so a slow deploy, a rollback, and two smoke tests fit; a job that times out skips its rollback. Concurrency group `deploy-prod`, `cancel-in-progress: false`: one runs at a time across runs, and a newer pending one cancels an older pending one. Check commit is head of main (`gh api repos/$GITHUB_REPOSITORY/commits/main` with the run's read-only `GH_TOKEN` on this step only; if `main` moved, the summary says `Not deployed` and every later step is skipped), Sign in to AWS (as in `publish`, but a 30-minute session), Check function exists (`get-function-configuration`; `ResourceNotFoundException` fails with `The function corporate-ai-platform-api does not exist`), Record previous image (`CodeSha256` and that digest's 40-character commit tag, or `not in the registry`, as outputs `digest` and `commit`; logs `corporate-ai-platform-api runs <digest> from <commit> before this deploy.`), Checkout, Deploy image (image URI built from the session and `publish`'s `digest`, `update-function-code --image-uri`, then `wait function-updated`, printing `LastUpdateStatusReason` if it fails), and Record deployed image (fails unless `CodeSha256` equals the digest and `LastUpdateStatus` is `Successful`, then writes commit, digest, function, and status to the summary), Smoke test PROD (3-minute limit: the Bruno command with `--env cloud --bail --reporter-json "$RUNNER_TEMP/smoke.json" --reporter-skip-all-headers`, the session keys passed by name with `-e`), Tag image as passed in PROD (only when everything before passed: `batch-get-image` for the manifest, then `put-image --image-tag prod-$GITHUB_SHA --image-digest`; `ImageAlreadyExistsException` counts as tagged), Roll back (only when Deploy image, Record deployed image, or Smoke test PROD failed, and Record previous image ran; 6-minute limit; refuses with `already ran <digest> before this run, so there is no earlier image to restore` or `Cannot roll back: <digest> ... is no longer in the registry`; otherwise `update-function-code` to the previous digest, `wait function-updated`, the same checks as Record deployed image, and a "Rollback" table with the removed and restored commit and digest), Smoke test after rollback (only after a rollback; the same command with report `smoke-after-rollback.json`; on failure prints `Rolling back did not fix PROD`), and Record smoke tests (always: one table per report found, "Smoke test" and "Smoke test after rollback", each with request, status, and tests passed, then the totals). Re-running an older run deploys and checks nothing, because its commit is no longer the head of `main`. The smoke test runs inside `deploy-prod`, so it checks the image that job deployed, and a newer `deploy` starts only after the rollback ends. A failing request stops the run: the log shows the request, its status, and the failed test, for example `get-health (403 Forbidden)`, `✕ status is 200`, `Bail: Stopping run, test failure in "Get health"`. An unanswered request fails in about 30 s, when API Gateway answers `504`. The run stays red after a rollback, and PROD runs the previous commit until a fix or a `git revert` is merged and deployed. A failure before Deploy image, or in the tag step, rolls nothing back.

Results show in the pull request's Checks tab, as the commit status on `main`, in the repository's Actions tab, and in the README badge. To read them from the terminal: `gh run list --workflow ci.yml` and `gh run view <run-id> --log-failed`. Opening a pull request that changes `.github/workflows/` with `gh` needs the `workflow` token scope (`gh auth refresh -h github.com -s workflow`); without it GitHub answers with a generic server error instead of a permission message. `gh pr close --delete-branch` also deletes the local branch and switches to `main`, so take anything you need from the branch before closing.

### Bruno collection

From the command line, with the core profile running, run Bruno CLI `4.4.0` in a Node container, so no Node install is needed:

```bash
docker run --rm --network host -v "$PWD/collections/bruno:/collection" -w /collection node:24-slim npx -y @usebruno/cli@4.4.0 run --env local
```

It prints each request and test, ends with `6 (6 Passed)` and `12/12`, and exits non-zero if any test fails. `--network host` joins the network where the core profile publishes `127.0.0.1:8001`: the Colima virtual machine on the Mac, the runner in CI. So the `Local` environment works unchanged in both. `--env` takes the environment's file name, `local` for `environments/local.yml`, not its display name `Local`; the CI runner's file system is case-sensitive, so `--env Local` passes on the Mac and fails in CI. The first run downloads the Node image and the CLI and can take a few minutes. CI runs this exact command; change both together, and keep the CLI version pinned. Before each request it prints `Required Auth Fields are not present`: `Local` sets the AWS variables to empty strings, and Bruno signs only when the key and the secret are non-empty, so local requests, and CI's, go unsigned. An undefined variable would not do: Bruno leaves an unresolved `{{...}}` as literal text and signs with it.

Against PROD, signed in, from the repository root:

```bash
( eval "$(aws configure export-credentials --profile aws-tech-learn --format env)"; docker run --rm -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_SESSION_TOKEN -v "$PWD/collections/bruno:/collection" -w /collection node:24-slim npx -y @usebruno/cli@4.4.0 run --env cloud )
```

It ends with `6 (6 Passed)` and `12/12`, as locally (measured on 2026-12-11; the first request takes about 2.3 s on a cold start). `-e NAME` passes each key by name, never on the command line; `cloud.yml` reads them as `{{process.env.AWS_*}}`. Bruno's `profileName` is not used: the CLI's container has no `~/.aws`. In the desktop app (4.3.0 installed), start Bruno from such a subshell so it inherits the keys: `( eval "$(aws configure export-credentials --profile aws-tech-learn --format env)"; /Applications/Bruno.app/Contents/MacOS/Bruno >/dev/null 2>&1 & )`, then select `Cloud`. An app opened from the Dock or Finder does not see them. The keys expire with the session's current credentials, at most about 15 minutes; restart Bruno the same way when requests get `403` with an expired token.

In the Bruno desktop app (4.x), with the server running:

1. In Bruno, open the collection folder `collections/bruno/`.
2. Keep the `Local` environment selected. It is the collection default.
3. Send `Get health`. The Tests tab shows `status is 200` and `body reports ok` passing.
4. Send each `Retrieve` request, or run the whole collection. Every request's tests pass: `Retrieve` expects `501`, the four invalid ones expect `422` naming the wrong field.

## Contracts

- Owns the platform OpenAPI, served at `/openapi.json`. Title `Corporate AI Platform`, version `0.1.0`.
- `GET /health`: no authentication, returns `200` with `{"status":"ok"}` (schema `HealthResponse`). It reports only that the process is alive and exposes no configuration, version, or host details.
- `POST /v1/rag/retrieve`: no authentication yet; it must be protected (phase 02) before it returns any document content. Body `RetrieveRequest`, strict, unknown fields rejected: `knowledge_base` (required, 1 to 64 characters, `^[a-z0-9]+(-[a-z0-9]+)*$`), `query` (required, 1 to 2000 characters, not blank), `top_k` (optional integer, 1 to 20, default 5). A valid request returns `501` with `NotImplementedResponse` until search exists (roadmap 06.01); an invalid one returns FastAPI's default `422` body.
- In PROD, every path is reached through `https://yiibzq3c9i.execute-api.us-east-2.amazonaws.com/prod` and needs a SigV4 signature for `execute-api` in `us-east-2`, including `/health`, from an allowed caller: today `AccountFullAccessRole` and the pipeline role `corporate-ai-platform-github-actions`. The app itself does not check the signature.
- `corporate-ai-sdk` checks compatibility against this document. Change it only in a backward-compatible way or under a new API version.

## Repository rules

- Python 3.12 only: `requires-python = ">=3.12,<3.13"`.
- Pyright runs in `strict` mode over `src/` and `tests/`. Ruff targets `py312`.
- Every behavior change adds or updates a test under `tests/`. Tests assert the status and the exact body or error location, and use synthetic data only.
- The test client needs `httpx2`, not `httpx`: Starlette builds `TestClient` on it, and with `httpx` Pyright strict cannot type the client.
- Add dependencies with `uv add` (or `uv add --dev`) so `pyproject.toml` and `uv.lock` change together.
- Uvicorn binds to `127.0.0.1`. Do not expose the API on the network locally.
- In the container, Uvicorn listens on `0.0.0.0` so the host can reach it, and `docker run` publishes the port on `127.0.0.1` only. Never publish it as `-p 8001:8001`, which opens it to the network.
- The image runs as UID `10001`, never root, and holds only `/app/.venv` and the root-owned adapter at `/opt/extensions/lambda-adapter`. A new file reaches the build only by adding it to the `.dockerignore` allowlist; never allow `.env*`, `.git/`, `.venv/`, or `tests/`.
- The `uv` version is the same in three places: local, the Dockerfile's `uv` image tag, and `version` in `ci.yml`'s Set up uv step. Update all three together.
- CI steps run exactly the commands in the Commands table. When a command changes there, change `ci.yml` in the same commit.
- CI keeps `permissions: contents: read`, checkout with `persist-credentials: false`, and the `pull_request` trigger, never `pull_request_target`. Only `publish` and `deploy` get `id-token: write` and read a secret, `AWS_ROLE_ARN`, and they run only on pushes to `main`, after the other jobs pass. `deploy` also keeps `contents: read` and passes the run's token as `GH_TOKEN` to its head check only. No other job reads secrets, and no AWS access key is ever stored. Every `uses:` is pinned to a full 40-character commit SHA with its version as a comment.
- Every local service goes in `compose.yaml` under a profile from section 5 of `BANKING_AI_PLATFORM_SPEC_v2.md` (core, rag, memory, messaging, ai-local, observability, mcp, full), and publishes its ports on `127.0.0.1` only. Add a profile with its first service, never empty. No `environment`, `env_file`, or secret value is written in `compose.yaml`.
- Terraform `plan` and `apply` run only from the Mac with short-lived credentials from `aws login`, never in CI and never with access keys. No new resource is created without cost approval. Never commit `.terraform/`, state, plans, or `.tfvars` files.
- The bucket name and account ID never go into Git: the bucket is passed at init with `-backend-config`, built from the signed-in account. Never set `profile` in a `provider` or `backend` block; choose it with `AWS_PROFILE`.
- The API runs in AWS as [ADR 0001](docs/adr/0001-platform-compute-and-networking.md) decides: Lambda container image with LWA, API Gateway REST API with `AWS_IAM` and streaming, no VPC, and a ceiling of $10 a month. A different compute, entry point, or network, or a cost above the ceiling, needs a new ADR first.
- The state bucket is persistent. Never remove its `prevent_destroy`, and never let a cleanup of temporary resources delete it.
- The budget `account-monthly-cost` is persistent too: keep its `prevent_destroy`, and never let a cleanup delete it. Every approval that adds a monthly ceiling raises `limit_amount` to the new sum in the same change; it covers the whole account, including banking-api.
- The ECR repository `corporate-ai-platform` is persistent too: keep `prevent_destroy` and `force_delete = false`, and never let a cleanup delete it. Keep tags immutable, never add a moving tag such as `latest`, and deploy only by digest. `publish` pushes the image `container` tested and never builds its own. The pipeline role gets only the ECR actions listed under "Pipeline sign-in to AWS"; a later increment adds its own permissions in the same file. If 10 times the newest image's size passes 0.5 GB, lower the kept count or reopen the cost decision. The kept images must include the one PROD runs: only `deploy` adds a `prod-` tag, only after its smoke test passes, and rule 2 keeps the newest `prod-` image ahead of the count rule. Never add a `prod-` tag by hand, never use the `prod-` prefix for another tag, and keep rule 2 above the count rule.
- Only CI's `deploy` job sets the PROD function's image: to the digest `publish` pushed in the same run, while that run's commit is the head of `main`, or, when that deploy or its smoke test fails, back to the digest the function ran when the job started, read from Lambda itself. Never roll back further, or to a digest taken from an input or a file. Never run `aws lambda update-function-code` from the Mac, and never cancel a running `deploy`. The pipeline never runs Terraform and never creates a function: a missing function fails `deploy`. Terraform owns every other setting and keeps `ignore_changes = [image_uri]`; never remove it while `deploy` exists. The pipeline role gets only `deploy-platform-api` for Lambda; never add `CreateFunction`, `UpdateFunctionConfiguration`, `DeleteFunction`, or `iam:PassRole`. The function sets no environment variables: LWA settings come only from the image. Its role gets only what a route uses, in the increment that adds the route; today, only its own logs. The timeout is the 30 s run deadline plus 5 s; a route that needs longer raises it in its own spec. Never add a function URL; callers arrive through the API Gateway entry point (`AI-00018`). Never widen the repository policy beyond Lambda pulling for this function. The function, its role, its log group, and the repository policy hold no data and may be removed; the registry, state bucket, and budget stay.
- The PROD entry point keeps `AWS_IAM` on every method, never `NONE`, an API key, or an authorizer, and both integrations in `STREAM`; switching to `BUFFERED` needs a new decision. A new caller is added in its own increment in two places: its ARN in the `ArnNotEquals` list of `DenyAllButAllowedCallers`, and `execute-api:Invoke` on this API in its own role. Never add an `Allow` statement to the resource policy: with `AWS_IAM`, an `Allow` for any principal admits signed callers from every AWS account. The Lambda permissions accept only the `prod` stage and `test-invoke-stage`. The stage throttle is a best-effort target, not a ceiling; the account's Lambda concurrency limit of 10 is the limit that holds. The integration timeout stays at the default 29 s until a streaming route sets its own in its spec. The entry point holds no data and may be removed; its address is written in this file, the README, and `cloud.yml`, so change all three if the API is re-created.
- Alert addresses are personal data: they live only in the local `alerts.auto.tfvars` and in the state. Never commit that file, never print it, and keep `budget_alert_emails` sensitive.
- The region `us-east-2` is written in both `backend.tf` files, both `aws_region` defaults, the collection's SigV4 auth in `opencollection.yml`, the `Cloud` address, and the signed request commands here and in the README. Change them together. The AWS account is a project from AWS's new sign-up experience: AWS fixed its home region to `us-east-2` and denies regional resources anywhere else, so never move resources to another region.
- `.terraform.lock.hcl` is committed in both root modules. Change provider versions only in `versions.tf`, keep the two root modules on the same pins, then refresh both lock files for both platforms and commit them together.
- CI installs Terraform `1.17.3` exactly; `required_version` is `~> 1.17` so a newer local Homebrew 1.x works. Raise both together.
- Lambda Web Adapter is pinned by tag and manifest list digest together; change both in the same commit, never the tag alone. The image sets only the LWA settings ADR 0001 lists, and `src/` holds no Lambda-specific code.
- Health checks live in `compose.yaml`, not in the Dockerfile. The image has no `curl`, so checks call the endpoint with Python's `urllib`.
- Pyright is installed as `pyright[nodejs]`, which bundles Node, so type checking works offline.
- Bruno collection files use OpenCollection YAML only; never mix in `.bru` files. Keep them valid against the OpenCollection v1.0.0 JSON schema.
- No tokens, passwords, API keys, or cookies in collection files. Requests read addresses from environment variables. AWS session keys come only from `{{process.env.AWS_*}}`, set for one command in a subshell; other private values use Bruno secret variables, which the app stores outside the files.
- Every new endpoint gets a request with tests in the collection.
- `deploy` runs the whole collection against PROD after every deploy, so every request must only read, and each test must pass in both `Local` and `Cloud`. A request that writes, calls a model, or costs money per call gets a tag, excluded from the smoke test with `--exclude-tags` in the spec that adds it.

## Specs

```text
.cursor/specs/
  00001-fastapi-bootstrap/spec.md   AI-00001, roadmap 01.01
  00002-health-endpoint/spec.md     AI-00002, roadmap 01.02
  00003-bruno-collection/spec.md    AI-00003, roadmap 01.03
  00004-retrieve-request-validation/spec.md   AI-00004, roadmap 01.04
  00005-pytest/spec.md              AI-00005, roadmap 01.05
  00006-dockerfile/spec.md          AI-00006, roadmap 01.06
  00007-compose-core-profile/spec.md   AI-00007, roadmap 01.07
  00008-ci-checks/spec.md           AI-00008, roadmap 01.08
  00009-ci-container-checks/spec.md   AI-00009, roadmap 01.08
  00010-terraform-validation/spec.md   AI-00010, roadmap 01.09
  00011-terraform-remote-state/spec.md   AI-00011, roadmap 01.10
  00012-github-oidc-role/spec.md    AI-00012, roadmap 01.10
  00013-compute-cost-comparison/spec.md   AI-00013, roadmap 01.11
  00014-aws-budget-alerts/spec.md   AI-00014, FinOps FIN-01
  00015-lambda-web-adapter/spec.md   AI-00015, roadmap 01.12
  00016-publish-platform-image/spec.md   AI-00016, roadmap 01.12
  00017-platform-api-lambda-function/spec.md   AI-00017, roadmap 01.13
  00018-platform-api-gateway-entry-point/spec.md   AI-00018, roadmap 01.13
  00019-deploy-on-merge/spec.md     AI-00019, roadmap 01.14
  00020-prod-smoke-tests/spec.md    AI-00020, roadmap 01.15
  00021-rollback-on-failure/spec.md   AI-00021, roadmap 01.16
  00022-budget-includes-sdk-registry/spec.md   AI-00025, roadmap 01B.11
```
