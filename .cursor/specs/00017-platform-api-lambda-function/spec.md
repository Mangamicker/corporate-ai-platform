# Run the platform API as a Lambda function

## Outcome

PROD has one Lambda function, `corporate-ai-platform-api`, that runs the image published for one commit, by its digest, with 512 MB, x86_64, and a 35-second timeout. Its own role can only write to its log group, which keeps logs for 30 days. A repository policy lets the Lambda service pull images only for this function. The commit and digest PROD runs are written in `lambda.tf`, and the expiry rule never removes that commit's image. A direct `aws lambda invoke` with a synthetic health event returns `200` and `{"status":"ok"}`, and the spec records the cold start and warm durations.

## Out of scope

- The HTTPS entry point, its IAM check, streaming through it, and its permission to invoke the function: `AI-00018`, the next spec
- Deploying on merge (01.14), pipeline smoke tests (01.15), rollback by versions or aliases (01.16)
- Bedrock, S3, SQS, or database access; X-Ray tracing (phase 13); provisioned concurrency, SnapStart, a concurrency raise, Arm64
- Any change to `src/`, `tests/`, the Dockerfile, `compose.yaml`, the collection, `ci.yml`, the pipeline role, the state store, or the budget

## Reference

- User story: `AI-00017` (`user-stories/AI-00017-platform-api-runs-as-a-lambda-function.md`)
- Roadmap increment 01.13, Early PROD deployment. `BANKING_AI_PLATFORM_SPEC_v2.md` section 5 (image by digest), section 16 (30 s deadline), section 22 (P95 simple ≤ 5 s)
- [ADR 0001](../../../docs/adr/0001-platform-compute-and-networking.md): 512 MB, x86_64, LWA with `response_stream`, no VPC, logs kept 30 days, concurrency limit 10 with nothing reservable, cold start estimated at 1 to 3 s. Registry and its expiry rule: `.cursor/specs/00016-publish-platform-image/spec.md`
- Checked while writing this spec, on 2026-12-11:
  - [Lambda container images](https://docs.aws.amazon.com/lambda/latest/dg/images-create.html): in the same account, either the execution role or the repository policy grants `ecr:BatchGetImage` and `ecr:GetDownloadUrlForLayer`, and if neither does, Lambda tries to add a repository statement itself. Lambda fetches the image again from time to time, and if it is gone, the function enters `Failed` and every invocation fails. The image must run on a read-only file system, as a default non-root user that can read every file
  - [Response streaming](https://docs.aws.amazon.com/lambda/latest/dg/configuration-response-streaming.html): streamed through `InvokeWithResponseStream`, function URLs, or API Gateway. The console, which uses `Invoke`, always shows the response buffered
  - The local AWS CLI 2.43.5 has no `invoke-with-response-stream` command, so this spec uses the buffered `aws lambda invoke`
  - Newest image on `main`: commit `620cef9ee05589185c6159508d09dc8efbf2e00f`, digest `sha256:91213e28b215969541d1fe7f9f0f7815b8dfe231f2b3736b32ac1d8aaf900b1a`, published by that commit's push run at 22:19 (UTC-5). The first draft named `c4baa83`, an older image

## Contract

| File | Holds |
| --- | --- |
| `infrastructure/terraform/lambda.tf` (new) | `locals`: `platform_image_commit` and `platform_image_digest`, the values above, changed together to deploy. `data.aws_caller_identity.current`. `data.aws_ecr_image.platform` by `image_tag = local.platform_image_commit`, with a postcondition that `image_digest` equals `local.platform_image_digest`. `aws_cloudwatch_log_group.platform_api`: `/aws/lambda/corporate-ai-platform-api`, `retention_in_days = 30`. `aws_iam_role.platform_api`: `corporate-ai-platform-api-lambda`, trusted by `lambda.amazonaws.com` only. `aws_iam_role_policy.platform_api_logs`, named `write-own-logs`: `logs:CreateLogStream` and `logs:PutLogEvents` on the log group's streams only. `aws_ecr_repository_policy.platform`: one statement, `LambdaPullsPlatformApiImage`, for the service `lambda.amazonaws.com`, allowing `ecr:BatchGetImage` and `ecr:GetDownloadUrlForLayer`, with `ArnLike` `aws:SourceArn` on the function's ARN and the ARN followed by `:*`. The ARN is built from the account and `var.aws_region`. `aws_lambda_function.platform_api`: `corporate-ai-platform-api`, `package_type = "Image"`, `image_uri` = repository URL + `@` + the digest, `architectures = ["x86_64"]`, `memory_size = 512`, `timeout = 35`, `logging_config` on the log group in `Text` format, no environment variables, no VPC, no reserved concurrency, `publish = false`, `depends_on` the log group, the role policy, and the repository policy |
| `infrastructure/terraform/ecr.tf` | Lifecycle rules: 1, untagged after 1 day, unchanged. 2, new: `tagged`, `tagPatternList = [local.platform_image_commit]`, `imageCountMoreThan` 1, so the deployed image is the only one it selects and never expires. 3, was 2: `any`, keep the 9 most recent, so at most 10 images stay |
| `infrastructure/lambda/events/get-health.json` (new) | API Gateway REST proxy event for `GET /health`: `resource` `/{proxy+}`, `path` `/health`, `httpMethod`, `headers`, `pathParameters`, a `requestContext` with `resourcePath`, `httpMethod`, `path` `/health`, `stage` `prod`, a zero request ID, and the documentation source IP `192.0.2.10`, `body` null. No account ID, host, or credential |
| `infrastructure/lambda/events/post-retrieve.json` (new) | The same for `POST /v1/rag/retrieve`, with `Content-Type: application/json` and the body of the README's retrieve check |

- No new output and no new variable: the repository URL and the function's ARN hold the account ID.

## Cost

About \$0.02 a month at ADR 0001's scenario A (2,000 requests of 1 s at 512 MB: 1,000 GB-seconds at \$0.0000166667 is \$0.017, requests \$0.0004, 0.01 GB of logs at \$0.50 per GB is \$0.005), and \$0.00 while idle. Lambda's always-free allowance covers the duration and the requests. With the registry's \$0.05, the platform stays far inside the \$10 ceiling, so `limit_amount` stays at 10. This spec's checks run about 50 invocations, under \$0.01. You approved this cost on 2026-12-11.

## Security

- The function has no address: no function URL and no resource-based policy, so only a principal of this account with `lambda:InvokeFunction` can call it. `AI-00018` adds API Gateway's permission
- The function's role writes only its own log streams. It cannot read the registry, Bedrock, S3, or any other log group. The Lambda service, not the role, pulls the image, and the repository policy limits that to this function
- The function runs the default non-root Lambda user, on a read-only file system, and gets its LWA settings only from the image's `ENV`
- The account ID lives only in the state and the plan's terminal output on the Mac. It never goes into Git, this spec, the event files, or a summary. The logs hold no account ID

## Rollout and rollback

Apply from the Mac: the plan adds the role, its policy, the log group, the repository policy, and the function, and replaces the lifecycle policy, because the provider cannot update one in place. For about a second there is no rule, so nothing expires. To deploy another published commit, change both locals and apply. To remove the deployment, `terraform apply -destroy` with `-target` on the function, the role, the log group, and the repository policy, then delete `lambda.tf` and rule 2 in a commit, or the next apply recreates them. The registry, its images, the state bucket, and the budget stay.

## Business rules

- PROD runs exactly `local.platform_image_digest`. Deploy only with Terraform from the Mac, never with `aws lambda update-function-code`, which Terraform would undo
- Deploy only an image that `publish` listed. The plan fails if the commit's tag does not exist, for example because it expired, or if the tag names another digest
- The deployed commit's image never expires, and rule 3 keeps 9 others, so 10 images of about 51 MB stay under the 0.5 GB ADR 0001 prices
- The timeout is the 30 s run deadline plus 5 s to close the response. Every route answers in milliseconds today. A route that needs longer raises it in its own spec
- Stop and report if the simulator or the apply is denied, or if Lambda cannot pull the image. Never widen the repository policy without approval. After apply, the repository policy holds only this spec's statement: if Lambda added one, report it
- If a cold start passes 5 s, record it and report it. Provisioned concurrency needs its own cost decision

## Acceptance checks

- Before applying, `aws iam simulate-principal-policy` for `AccountFullAccessRole` with `aws:RequestedRegion=us-east-2` allows creating, reading, updating, and deleting the function, the role and its inline policy, `iam:PassRole`, the log group and its retention, the repository policy, and the lifecycle policy and its preview, plus `lambda:InvokeFunction`. The results go in this spec
- The same simulator for the function's role, after apply: `logs:CreateLogStream` and `PutLogEvents` allowed on its log group and denied on another one. `bedrock:InvokeModel`, `s3:ListAllMyBuckets`, `s3:GetObject`, `ecr:BatchGetImage`, and `ecr:GetDownloadUrlForLayer` denied
- The offline Terraform checks pass. After apply, the plan reports `No changes`. `aws lambda wait function-active-v2` returns, and `Configuration.CodeSha256` equals the digest without `sha256:`
- `aws lambda invoke` with `get-health.json` returns `StatusCode` 200, and the output holds LWA's prelude with `statusCode` 200, 8 null bytes, then `{"status":"ok"}`. With `post-retrieve.json`: `statusCode` 501 and `{"detail":"Retrieval is not implemented yet."}`. If the output's shape differs, record what Lambda returned
- The logs show, before the first `START`, Uvicorn's startup, its readiness `GET /health`, and the adapter extension as ready, then the request, with no error or traceback
- Cold start: the first invocation after apply, then three at once, record `Init Duration` and `Duration` from `--log-type Tail` and the time the command took on the Mac. Five warm invocations record `Duration`. All are compared with 5 s
- `get-function-configuration` shows 512 MB, x86_64, 35 s, and no environment. `get-policy` and `get-function-url-config` return `ResourceNotFoundException`. `describe-log-groups` shows 30 days. `get-repository-policy` shows only `LambdaPullsPlatformApiImage`
- Expiry: put the deployed manifest, re-serialized, under `expiry-check-00017` with `put-image`, as in spec 00016, so a tagged image is newer than the deployed one. A preview with rule 3 lowered to 1 spares `620cef9...` and keeps `expiry-check-00017`, and the same preview without rule 2 expires `620cef9...`. Then delete `expiry-check-00017`
- A destroy plan with the four targets lists only those resources and the role's inline policy
- `uv run pytest` and every pipeline job still pass. No file in Git, summary, or log contains the account ID. The README steps work as written
- Results on 2026-12-11, before the commit:
  - Simulator for `AccountFullAccessRole`, `us-east-2`: allowed, also by the organization: `lambda:CreateFunction`, `GetFunction`, `GetFunctionConfiguration`, `UpdateFunctionCode`, `UpdateFunctionConfiguration`, `DeleteFunction`, `InvokeFunction`, `ListVersionsByFunction`, `GetFunctionCodeSigningConfig`, `GetPolicy`, `GetFunctionUrlConfig`, `TagResource`, `ListTags`. `iam:CreateRole`, `GetRole`, `DeleteRole`, `PutRolePolicy`, `GetRolePolicy`, `DeleteRolePolicy`, `ListRolePolicies`, `ListAttachedRolePolicies`, `ListInstanceProfilesForRole`, `PassRole`, `TagRole`, `SimulatePrincipalPolicy`. `logs:CreateLogGroup`, `PutRetentionPolicy`, `DeleteLogGroup`, `ListTagsForResource`, `TagResource`, `FilterLogEvents`, `GetLogEvents` (on a stream), and `DescribeLogGroups` (on `*`; on the group's ARN the simulator says `implicitDeny`, because the action takes no group). `ecr:SetRepositoryPolicy`, `GetRepositoryPolicy`, `DeleteRepositoryPolicy`, `PutLifecyclePolicy`, `GetLifecyclePolicy`, `StartLifecyclePolicyPreview`, `GetLifecyclePolicyPreview`, `DescribeImages`, `BatchGetImage`, `GetDownloadUrlForLayer`, `PutImage`, `BatchDeleteImage`
  - Format, both validates, and the event JSON pass. The plan added exactly the 5 resources and replaced the lifecycle policy, and the postcondition passed. The apply was not denied, Lambda pulled the image under the conditional repository policy, and the next plan reports `No changes`
  - `function-active-v2` returned. Configuration: 512 MB, `x86_64`, 35 s, no environment, no VPC, `Image`, `Text` logs in the group, `CodeSha256` `91213e28...`, no reserved concurrency. `get-policy` and `get-function-url-config`: `ResourceNotFoundException`. Log group: 30 days. Repository policy: only `LambdaPullsPlatformApiImage`. Role: only `write-own-logs`, nothing attached
  - Simulator for the function's role: `CreateLogStream` and `PutLogEvents` allowed on its group, `implicitDeny` on `/aws/lambda/TestTask`. `bedrock:InvokeModel`, `s3:ListAllMyBuckets`, `s3:GetObject`, `ecr:BatchGetImage`, and `ecr:GetDownloadUrlForLayer`: `implicitDeny`
  - `get-health.json`: `StatusCode` 200, output `{"statusCode":200,"headers":{...},"cookies":[]}`, 8 null bytes, `{"status":"ok"}`. `post-retrieve.json`: `statusCode` 501, `{"detail":"Retrieval is not implemented yet."}`
  - Logs: LWA's `app is not ready after 2000ms`, Uvicorn's startup, `GET /health` 200 from `127.0.0.1`, `EXTENSION Name: lambda-adapter State: Ready`, then `START`, the request, `END`, and `REPORT`. Container-image functions log no `INIT_START`. No error, traceback, or permission message
  - Cold start: the first invocation, `Init Duration` 2,149 ms, `Duration` 44 ms, `Max Memory Used` 78 MB, 4.0 s on the Mac. Of three at once, two were new environments with no `Init Duration` and a first request of 46 to 48 ms: Lambda had started them ahead. Of five at once, one cold start of 1,359 ms. Warm: `Duration` 2.6 to 3.4 ms, and 1.6 s on the Mac, which is the CLI's own start and the network. Both cold starts are under the 5 s target, inside ADR 0001's 1 to 3 s estimate. Billed duration includes the init: 2,194 ms for the first, under \$0.0001
  - Expiry previews, with `expiry-check-00017` (`sha256:e4c16b49...`) pushed after `620cef9...`: with rules 1 to 3 and rule 3 at 1, only `c4baa83...` and `expiry-check` expire. Without rule 2, `620cef9...` expires too. In both, the untagged image is left to rule 1, which confirms that an image selected by a higher-priority rule is not expired by a lower one. `expiry-check-00017` was deleted. Spec 00016's `expiry-check` and untagged images stay for its pending checks
  - The destroy plan with the four targets lists the function, the role, its inline policy, the log group, and the repository policy: 5 to destroy
  - Ruff, Pyright, and the 17 tests pass. No changed file contains the account ID. The README's invoke, logs, and configuration commands work as written

## Files

- `infrastructure/terraform/lambda.tf`: new. `infrastructure/terraform/ecr.tf`: the lifecycle rules
- `infrastructure/lambda/events/get-health.json`, `post-retrieve.json`: new
- `AGENTS.md`: folders, a "PROD function" section with the deploy, invoke, logs, and remove commands, the registry rule (deployed image kept, 9 others), a rule for the function, and this spec in the tree
- `README.md`: how to deploy a published commit, invoke the function, read its logs, and remove the deployment
- Workspace: `PROGRESS.md`, 01.13 stays `IN PROGRESS` until `AI-00018`'s spec is done

## Approach

1. Spec 00016 is `AUDITED`. Its pending expiry previews may run after this apply if they pass its original rules with `--lifecycle-policy-text`.
2. Run the simulator and record it. You approve the Cost section.
3. Write the Terraform and the events, run the offline checks, plan, and apply. Stop if AWS denies anything.
4. Invoke, read the logs, measure the cold start, and run the checks on the role and the function. Record the results here.
5. Run the expiry and destroy plan checks. Update `AGENTS.md` and `README.md`. Leave the changes unstaged on `main` for your audit. After the commit, check that its push run passes all four jobs.
