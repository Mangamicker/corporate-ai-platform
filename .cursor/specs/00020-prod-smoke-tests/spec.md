# Smoke test the PROD API after each automatic deploy

## Outcome

After `deploy` switches the function to a new image, the same job runs the Bruno collection against the `Cloud` environment with the pipeline's own signed session. The requests go over HTTPS through the API Gateway entry point, as consumers' requests do. The run stops at the first failing request, fails the job, and names the request, the status it got, and the failed test. When every request passes, the run's summary shows a table of requests, statuses, and tests under the deployed image. The pipeline role can call this API's `prod` stage and nothing else, and the entry point's resource policy now admits it next to `AccountFullAccessRole`. A run whose deploy was skipped, and every pull request, sends nothing to PROD.

## Out of scope

- Rolling back when a check fails: 01.16
- Requests that write, call a model, or cost money per call; each future endpoint decides in its own spec whether to exclude its request
- Load tests (16.01), canary (16.03), alarms and dashboards between deploys (phase 13), banking-api smoke tests (01B.07)
- Any change to `src/`, `tests/`, the Dockerfile, `compose.yaml`, the collection's files, the function, the entry point's address, methods, or throttle, the registry, the state store, or the budget

## Reference

- User story: `AI-00020` (`user-stories/AI-00020-pipeline-smoke-tests-the-prod-api-after-each-deploy.md`)
- Roadmap increment 01.15, Smoke tests ("Deployment failure detected"). `BANKING_AI_PLATFORM_SPEC_v2.md` section 5: deploy, smoke tests, rollback on failure
- Mirrors the `deploy` job (spec 00019), the Bruno command in `container`, the `Cloud` run in `AGENTS.md` (spec 00018), and the caller rule in `api_gateway.tf`
- Checked while writing this spec, on 2026-12-12:
  - Bruno CLI 4.4.0 `run --help`: `--bail` stops after a failing request, test, or assertion; `--reporter-json <path>`; `--reporter-skip-all-headers` keeps headers, including the signature and the session token, out of the report
  - From the Mac, the collection with `--env cloud --bail --reporter-json ... --reporter-skip-all-headers` and no credentials: Bruno sends unsigned requests, PROD answers `403`, the output shows `✕ status is 200, expected 403 to equal 200` and `Bail: Stopping run, test failure in "Get health". Remaining 5 request(s) skipped.`, and the run exits non-zero in 1.6 s. The report is `[{iterationIndex, results, summary}]`, each result with `name`, `path`, `response.status` (or `"skipped"`), `error`, and `testResults[]` with `description` and `status`
  - The `Cloud` environment reads `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, and `AWS_SESSION_TOKEN` from the process, which `configure-aws-credentials` exports to later steps

## Contract

| File | Holds |
| --- | --- |
| `.github/workflows/ci.yml` | `deploy`, after Record deployed image, each step with `if: steps.head.outputs.current == 'true'`: **Checkout** (same pin, `persist-credentials: false`). **Smoke test PROD** (`timeout-minutes: 3`): `docker run --rm -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_SESSION_TOKEN -v "$PWD/collections/bruno:/collection" -v "$RUNNER_TEMP:/reports" -w /collection node:24-slim npx -y @usebruno/cli@4.4.0 run --env cloud --bail --reporter-json /reports/smoke.json --reporter-skip-all-headers`. **Record smoke test** (`if: always()` and the same condition, and only if the report exists): from the report, writes a "Smoke test" table to the summary, one row per request with its name, status, and tests passed out of total, then the totals. The job keeps its concurrency group, so no other deploy can change PROD during the checks |
| `infrastructure/terraform/github_oidc.tf` | New `data.aws_iam_policy_document.github_actions_smoke` and `aws_iam_role_policy.github_actions_smoke`, named `call-platform-api`: one statement, `CallPlatformApi`, `execute-api:Invoke` on `${aws_api_gateway_rest_api.platform.execution_arn}/${local.platform_api_stage_name}/*/*` only |
| `infrastructure/terraform/api_gateway.tf` | `DenyAllButAllowedCallers`: the `ArnNotEquals` values become the engineer role's ARN and `aws_iam_role.github_actions.arn`. Still no `Allow`. The deployment's trigger already hashes the policy, so the stage redeploys with it |

No new variable or output, and no change to the collection.

## Cost

\$0.00 in practice: 6 REST requests and 6 short Lambda invocations per push to `main`, at \$3.50 per million requests, well under a cent a month, and inside Lambda's free allowance. The job gets about a minute longer, mostly downloading the Bruno CLI. No new resource, so `limit_amount` stays at 10 and no cost approval is needed.

## Security

- The pipeline role gets `execute-api:Invoke` on this API's `prod` stage only. It still has no `lambda:InvokeFunction`, so it reaches the app only through the entry point, with a SigV4 signature
- The resource policy stays deny-only and admits exactly two principals: `AccountFullAccessRole` and the pipeline role. Every other role in the account, and every other account, is still refused
- The session keys reach the Bruno container only by name (`-e NAME`), never on a command line or in a file. The report skips every header, stays in `$RUNNER_TEMP`, and is never uploaded. The summary shows only request names, statuses, and test counts
- The account ID is masked by the sign-in step; a `403` for a denied caller names its ARN, which the mask covers
- Pull requests still get no OIDC token and run no smoke test

## Rollout and rollback

Apply from the Mac before pushing: the plan adds `call-platform-api`, updates the resource policy, and replaces the deployment, which moves the `prod` stage to the new deployment with no gap (`create_before_destroy`). Then the engineer's signed health request must still return `200`. The commit's own push run is the first smoke test. To undo: revert the commit and apply; the policy and the caller go away together.

## Business rules

- The smoke test runs only right after a deploy in the same job, inside `deploy-prod`, so it checks the image that job deployed. A skipped deploy skips it
- Every request in the collection runs against PROD on every deploy, so each must only read. A future request that writes, calls a model, or costs money per call gets a tag, excluded here with `--exclude-tags`, in its own spec
- A failure fails the run and leaves PROD on the new image: there is no rollback until 01.16. Read the failed request in the log, then fix forward: merging a fix, or a `git revert` of the bad commit, publishes and deploys a new image, which is smoke tested in turn. The Mac still never changes the image
- The first request after a deploy is a cold start of about 2 to 3 s. API Gateway answers `504` after 29 s if the function never responds, and `--bail` stops there, so a dead deployment fails in about 30 s; the step's 3-minute limit covers a hung download
- A new allowed caller still needs both changes: its ARN in `ArnNotEquals` and `execute-api:Invoke` in its own role
- Stop and report if the simulator or the apply is denied, or if the engineer's signed request stops returning `200` after the apply

## Acceptance checks

- Before applying, `aws iam simulate-principal-policy` for `AccountFullAccessRole` (`aws:RequestedRegion=us-east-2`) allows `iam:PutRolePolicy` on the pipeline role and `apigateway:PUT`, `PATCH`, `POST`, `DELETE` on the API. For the pipeline role with the planned policy as input: `execute-api:Invoke` on `<API>/prod/GET/health` and `<API>/prod/POST/v1/rag/retrieve` allowed; on another API, on another stage of this API, and `lambda:InvokeFunction` on the function denied. The results go in this spec
- The offline Terraform checks pass. The plan adds one policy, updates the resource policy, replaces the deployment, and changes nothing else. After apply, `No changes`, and the engineer's signed health request returns `200`
- The simulator over every role outside `/aws-service-role/`, with the API's resource policy and `aws:PrincipalArn`: only `AccountFullAccessRole` and the pipeline role are allowed
- From the Mac, the Smoke test PROD command with no credentials fails, names `Get health` and `403`, skips the rest, and exits non-zero; the Record smoke test commands on its report write a table with `Get health`, `403`, `0/2`
- `actionlint` passes on `ci.yml`. Ruff, Pyright, and the tests pass
- After the commit: its push run passes all five jobs, the summary shows the deployed image and a "Smoke test" table with 6 requests and `12/12` tests, and the first request is the cold start. The function's logs show the six requests arriving through API Gateway. No log or summary holds the account ID or a credential
- The `AGENTS.md` and README steps to read a failed smoke test work as written
- Results on 2026-12-12, before the commit:
  - Simulator for `AccountFullAccessRole`, `us-east-2`: `apigateway:PUT`, `PATCH`, `POST`, `DELETE`, `GET` on the API, `PATCH` on its `prod` stage, and `iam:PutRolePolicy`, `GetRolePolicy` on the pipeline role: allowed
  - Simulator for `corporate-ai-platform-github-actions` with the planned policy as input: `execute-api:Invoke` on `yiibzq3c9i/prod/GET/health` and `yiibzq3c9i/prod/POST/v1/rag/retrieve` allowed. `implicitDeny`: the same paths on another API and on a `test` stage of this one, and `lambda:InvokeFunction` on the function. Without `aws:RequestedRegion`, `lambda:InvokeFunction` is an `explicitDeny` from the organization; both refuse it
  - Format and validate pass. The plan added `call-platform-api`, updated the resource policy in place, replaced the deployment, and updated the stage's `deployment_id` (2 to add, 2 to change, 1 to destroy), nothing else. The apply was not denied, and the next plan reports `No changes`. The engineer's signed `GET /health` returns `200` `{"status":"ok"}`; unsigned, `403` `Missing Authentication Token`
  - Simulator with the live resource policy and `aws:PrincipalArn` over the 12 roles outside `/aws-service-role/`: only `AccountFullAccessRole` and `corporate-ai-platform-github-actions` allowed. The other 10, including `PowerUserRole`, `PowerUser-lambda-1`, the two `AmplifyGen3Execution-*`, and the function's own role, are `explicitDeny`
  - From the Mac with no credentials, the Smoke test PROD command printed `get-health (403 Forbidden)`, `✕ status is 200 expected 403 to equal 200`, and `Bail: Stopping run, test failure in "Get health". Remaining 5 request(s) skipped.`, then `6 (1 Failed, 5 Skipped (Bail))`, `0/2`, and exited 1. The Record smoke test commands on its report wrote a table with `Get health`, `403`, `0/2`, and the other five as `skipped`, then `0 of 6 requests passed, 0/2 tests.` The report holds no header, signature, or key
  - Removal plans, read-only: the entry point alone now destroys 13 resources, and the whole deployment 18, both including `call-platform-api`; `AGENTS.md` and the README give the new counts
  - `actionlint` 1.7.7, with shellcheck, passes on `ci.yml`. Ruff, Pyright, and the 17 tests pass. No changed file contains the account ID
- Results on 2026-12-12, after the commit:
  - First smoke test: `b8598c8`'s push run (49059954165) passed all five jobs in about 2 minutes. `deploy` logged `b8598c8... is the head of main.`, switched the function to `sha256:032efbea...`, and confirmed `CodeSha256` and `Successful` at 03:09:31 UTC. The pipeline role's `call-platform-api` and the resource policy let it through: no request was refused
  - Smoke test PROD, 56 s for the whole job, most of it pulling `node:24-slim` and the Bruno CLI: `get-health (200 OK)` in 3465 ms, the cold start, then `retrieve (501)` and the four `422` validation requests in 178 to 286 ms each. `6 (6 Passed)`, `12/12`, 5.3 s. Record smoke test passed and found the report, so the summary got its table
  - The function's logs for those seconds show Uvicorn starting and LWA's readiness `GET /health` from `127.0.0.1`, then the six requests arriving through API Gateway with matching statuses, one `REPORT` each
  - The deploy log holds no account ID and nothing shaped like an access key. A plan from the Mac reports `No changes`

## Files

- `.github/workflows/ci.yml`; `infrastructure/terraform/github_oidc.tf`, `api_gateway.tf`
- `AGENTS.md`: the CI section (`deploy` steps), the pipeline role's policies, the entry point's allowed callers, the Bruno rule that every request must only read, and this spec in the tree
- `README.md`: the same, and what to do when a smoke test fails
- Workspace: `PROGRESS.md`, 01.15 with `AI-00020` and its status

## Approach

1. Spec 00019 is `AUDITED`.
2. Sign in, run the simulator, and record it. Stop if anything is denied.
3. Change the Terraform, run the offline checks, plan, apply, and check the engineer's signed request and the caller simulator.
4. Change `ci.yml`, run `actionlint`, the failing smoke run from the Mac, and the local checks. Update `AGENTS.md` and `README.md`, and leave the changes unstaged on `main` for your audit.
5. After your commit, check the first smoke test in its push run and record the results here.
