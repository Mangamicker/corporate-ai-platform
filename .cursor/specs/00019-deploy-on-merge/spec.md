# Deploy the platform API on every merge to main

## Outcome

Every push to `main` whose checks pass publishes the image, then a new `deploy` job points the existing function `corporate-ai-platform-api` at that image by its digest, waits until Lambda reports the update as `Successful`, and writes the deployed commit and digest to the run's summary. The job runs one at a time across runs and deploys only while its commit is still the head of `main`, so the function always ends on the newest merged commit that passed, and re-running an older run deploys nothing. The pipeline role can change this one function's image and read its configuration, and nothing else on Lambda. Terraform keeps the function and its settings but ignores its image, so a plan from the Mac after an automatic deploy reports `No changes`. The registry keeps the 10 most recent images, which always include the deployed one, because every deploy runs the newest image.

## Out of scope

- Calling the deployed API from the pipeline and the role's `execute-api:Invoke`: smoke tests (01.15)
- Rolling back to an earlier image, manually or by re-running an earlier run, and versions or aliases of the function: rollback (01.16)
- A manual approval gate, a GitHub environment, canary releases (16.03); deploying banking-api (01B.07)
- Any change to `src/`, `tests/`, the Dockerfile, `compose.yaml`, the collection, the entry point, the function's settings or role, the state store, or the budget

## Reference

- User story: `AI-00019` (`user-stories/AI-00019-merge-to-main-deploys-the-platform-api.md`)
- Roadmap increment 01.14, Automatic deployment ("Merge main deploys approved resources"). `BANKING_AI_PLATFORM_SPEC_v2.md` section 5: image by digest, build once, no new resources created automatically, no recreating removed infrastructure without authorization
- Mirrors the `publish` job (`.github/workflows/ci.yml`), the role policy in `github_oidc.tf`, and specs 00016 and 00017
- Checked while writing this spec, on 2026-12-12:
  - [Lambda container images](https://docs.aws.amazon.com/lambda/latest/dg/images-create.html): the identity that sets a function's image needs `ecr:BatchGetImage` and `ecr:GetDownloadUrlForLayer`, plus `GetRepositoryPolicy` and `SetRepositoryPolicy` only when the repository policy does not already grant Lambda, which ours does. After an update Lambda optimizes the image; a function whose image disappears enters `Failed`
  - [UpdateFunctionCode](https://docs.aws.amazon.com/lambda/latest/api/API_UpdateFunctionCode.html): `ImageUri` for image functions, `DryRun`, `RevisionId`; `ResourceNotFoundException` for a missing function, `ResourceConflictException` while another update runs
  - AWS CLI 2.43.5: `aws lambda wait function-updated` polls `GetFunctionConfiguration` every 5 seconds until `LastUpdateStatus` is `Successful`, and fails on `Failed`
  - Provider 6.75.0, from its local schema: `data.aws_ecr_image` accepts `most_recent` instead of `image_tag`
  - [GitHub concurrency](https://docs.github.com/actions/writing-workflows/choosing-what-your-workflow-does/control-the-concurrency-of-workflows-and-jobs): one running and one pending job per group; a newer pending job cancels the older pending one

## Contract

| File | Holds |
| --- | --- |
| `.github/workflows/ci.yml` | `publish`: the Record published image step gets `id: published` and writes `digest` to `$GITHUB_OUTPUT`; the job exposes it as output `digest`. It holds no account ID. New job `deploy`: `needs: [publish]`, the same `if` as `publish`, `ubuntu-24.04`, 10-minute timeout, `concurrency: { group: deploy-prod, cancel-in-progress: false }`, `permissions: { contents: read, id-token: write }`, env `FUNCTION_NAME: corporate-ai-platform-api`, `ECR_REPOSITORY: corporate-ai-platform`, `IMAGE_DIGEST` from `publish`. No checkout. Steps: **Check commit is head of main** (`gh api repos/$GITHUB_REPOSITORY/commits/main --jq .sha` with `GH_TOKEN` on this step only; output `current`; if not equal to `GITHUB_SHA`, the summary says "Not deployed: main moved to `<sha>`, whose run deploys it", and every later step is skipped). **Sign in to AWS** (same action, inputs, and masking as `publish`). **Check function exists** (`get-function-configuration`; on `ResourceNotFoundException`, fail with "The function corporate-ai-platform-api does not exist. The pipeline never creates it: create it with Terraform from the Mac." Any other error is printed and fails). **Deploy image** (image URI built from the session, `<registry>/<repository>@<digest>`, never printed; `update-function-code --image-uri` with its output discarded, then `wait function-updated`). **Record deployed image** (fails unless `CodeSha256` equals the digest without `sha256:` and `LastUpdateStatus` is `Successful`, printing `LastUpdateStatusReason`; then writes commit, digest, function, and status to the summary) |
| `infrastructure/terraform/github_oidc.tf` | New `data.aws_iam_policy_document.github_actions_deploy` and `aws_iam_role_policy.github_actions_deploy`, named `deploy-platform-api`. Statement `UpdatePlatformApiImage`: `lambda:UpdateFunctionCode` and `lambda:GetFunctionConfiguration` on `local.platform_api_function_arn` only. Statement `ReadPlatformImageForLambda`: `ecr:BatchGetImage` and `ecr:GetDownloadUrlForLayer` on the repository only. `publish-platform-image` does not change |
| `infrastructure/terraform/lambda.tf` | `locals` lose `platform_image_commit` and `platform_image_digest`. `data.aws_ecr_image.platform` uses `most_recent = true`, with no tag and no postcondition. The function keeps `image_uri` from that digest, used only when Terraform creates the function, and adds `lifecycle { ignore_changes = [image_uri] }` |
| `infrastructure/terraform/ecr.tf` | Lifecycle rules: 1, untagged after 1 day, unchanged. Rule 2, the deployed commit, removed. The old rule 3 becomes rule 2: `any`, keep the 10 most recent |

No new variable or output.

## Cost

\$0.00. Updating a function's image is free, the registry keeps at most 10 images as today (about 0.5 GB), and the job adds about a minute of runner time per push to `main`. No new resource, so `limit_amount` stays at 10 and no cost approval is needed.

## Security

- `deploy` runs only on pushes to `main` after `publish`. Pull requests get no OIDC token, no secret, and no deploy. The role's trust does not change
- The role changes only this function's image: it cannot create, delete, configure, invoke, publish versions of, or add permissions to any function, pass a role, call the API, or touch another function. `GetDownloadUrlForLayer` lets it read only the platform image's layers, which it pushed itself
- The only deployable images are digests that `publish` pushed and verified in the same run. The pipeline still never runs Terraform, so it cannot recreate a removed function or change any other resource
- `GH_TOKEN` is the run's read-only token, on one step, used only to read `main`'s head
- The image URI and the function's ARN hold the account ID: never printed, and masked if AWS echoes them. The summary shows only the commit, the digest, the function's name, and the status

## Rollout and rollback

Apply from the Mac before pushing: the plan adds `deploy-platform-api` and replaces the lifecycle policy, and leaves the function unchanged. The deployed image (`620cef9`) must be among the 10 most recent before the apply, so that the new rule cannot expire it before the first automatic deploy. Then the commit's own push run is the first automatic deploy. To undo: revert the commit, set the two `locals` to the commit PROD runs, and apply; Terraform then owns the image again and the policy is gone.

## Business rules

- Only the pipeline deploys an image, and only the image its own run published. The Mac never runs `update-function-code`; deploying an earlier image is rollback (01.16)
- A run deploys only while its commit is the head of `main`, checked inside the `deploy-prod` concurrency group. If a newer commit fails its checks, its older sibling has already skipped, and PROD stays on the last deployed commit until the next merge passes. A cancelled pending `deploy` means a newer one is queued
- A missing function fails the job and is never created. Bring it back with Terraform from the Mac, or delete the `deploy` job in the commit that removes the function for good
- Terraform owns every setting but the image. A Mac apply during a deploy can fail with `ResourceConflictException`: wait for the deploy to finish and apply again
- Every deploy runs the newest image, so keeping the 10 most recent keeps the deployed one. It could expire only after 10 published commits in a row fail to deploy; 01.16 revisits retention for rollback
- Stop and report if the simulator or the apply is denied, or if the first deploy is denied. Never widen the role without approval

## Acceptance checks

- Before applying, `aws iam simulate-principal-policy` for `AccountFullAccessRole` (`aws:RequestedRegion=us-east-2`) allows `iam:PutRolePolicy`, `GetRolePolicy`, `DeleteRolePolicy` on the pipeline role and `ecr:PutLifecyclePolicy`, `GetLifecyclePolicy`, `DescribeImages` on the repository. For `corporate-ai-platform-github-actions` with the planned policy as input: `lambda:UpdateFunctionCode`, `GetFunctionConfiguration` on the function and `ecr:BatchGetImage`, `GetDownloadUrlForLayer` on the repository allowed, also by the organization. Denied: `lambda:CreateFunction`, `DeleteFunction`, `UpdateFunctionConfiguration`, `InvokeFunction`, `PublishVersion`, `AddPermission`, `GetFunction`, `ListFunctions`, `UpdateFunctionCode` on another function, `iam:PassRole`, and `execute-api:Invoke` on the API. The results go in this spec; after the apply, the real role gives the same results
- `describe-images` lists the images by push date, and `620cef9` is among the 10 most recent
- The offline Terraform checks pass. The plan adds one policy, replaces the lifecycle policy, and changes nothing else. After apply, `No changes`
- After the commit: its push run passes all five jobs, the summary shows the deployed commit and digest, `CodeSha256` equals that digest, and the commit lookup in the README returns that commit. A plan from the Mac reports `No changes`. The signed health request and Bruno `--env cloud` pass. The logs show no account ID
- Two commits pushed to `main` about a minute apart end with the function on the later one. Re-running the earlier run's `deploy` job afterwards shows "Not deployed" and leaves `CodeSha256` unchanged
- From the Mac, the Check function exists commands with `FUNCTION_NAME=corporate-ai-platform-api-missing` print the missing function message and exit non-zero
- A lifecycle preview after a deploy expires nothing among the 10 most recent, including the deployed image, and still selects untagged images older than a day
- `uv run pytest` passes, and the `AGENTS.md` and README steps work as written
- Results on 2026-12-12, before the commit:
  - Simulator for `AccountFullAccessRole`, `us-east-2`: `iam:PutRolePolicy`, `GetRolePolicy`, `DeleteRolePolicy`, `ListRolePolicies` on the pipeline role and `ecr:PutLifecyclePolicy`, `GetLifecyclePolicy`, `DescribeImages`, `StartLifecyclePolicyPreview`, `GetLifecyclePolicyPreview` on the repository: allowed, also by the organization
  - Simulator for `corporate-ai-platform-github-actions` with the planned policy as input: `lambda:UpdateFunctionCode`, `GetFunctionConfiguration` on the function and `ecr:BatchGetImage`, `GetDownloadUrlForLayer` on the repository allowed, also by the organization. `implicitDeny`: `lambda:CreateFunction`, `DeleteFunction`, `UpdateFunctionConfiguration`, `InvokeFunction`, `PublishVersion`, `AddPermission`, `GetFunction` on the function; `ListFunctions` on `*`; `UpdateFunctionCode` and `GetFunctionConfiguration` on another function; `iam:PassRole` on the function's role; `execute-api:Invoke` on `yiibzq3c9i/prod/GET/health`
  - Images before the apply, oldest first: `c4baa83`, `expiry-check`, one untagged, `620cef9` (deployed, `CodeSha256` `91213e28...`, `Successful`), `9c3dd97`, `bc61229`: 6 images of about 51.6 MB, so `620cef9` is among the 10 most recent
  - Format and both validates pass. The plan added `deploy-platform-api` and replaced the lifecycle policy (2 to add, 1 to destroy) and left the function unchanged, although the newest image is now `bc61229`. The apply was not denied, and the next plan reports `No changes`. AWS shows the two rules and the role's two inline policies, nothing attached. The simulator against the real role, with no input policy, gives the same results; `ecr:PutImage` stays allowed, and `ecr:BatchDeleteImage` and `s3:ListAllMyBuckets` stay denied
  - From the Mac, the Check function exists commands print the missing function message and exit 1 for `corporate-ai-platform-api-missing`, and pass for the real function. `update-function-code --dry-run` with `bc61229`'s image URI by digest was accepted, and the function stayed on `91213e28...`
  - `actionlint` 1.7.7, with shellcheck, passes on `ci.yml`. Ruff, Pyright, and the 17 tests pass. No changed file contains the account ID. The README's commit lookup prints `620cef9ee05589185c6159508d09dc8efbf2e00f`
- Results on 2026-12-12, after the commit:
  - First automatic deploy: `de23270`'s push run (49054081970) passed all five jobs in about 2 minutes. `deploy` logged `de2327031f9c92dfabcfcaae85c631dddf2ab1a1 is the head of main.`, `The function corporate-ai-platform-api exists.`, `Lambda finished updating corporate-ai-platform-api to sha256:80a7b580...`, and `corporate-ai-platform-api runs sha256:80a7b580... from de23270...`. The pipeline role's `deploy-platform-api` was enough: nothing was denied. The deploy log holds no account ID
  - `describe-images` for `de23270` gives `sha256:80a7b5802db48c350c71e24b0a1eba2d740a7c06cb815e41eaf84ec796df1799`, and the function shows that `CodeSha256`, `Successful`, `Active`, 512 MB, and 35 s. The README's commit lookup prints `de2327031f9c92dfabcfcaae85c631dddf2ab1a1`. A plan from the Mac reports `No changes`
  - A signed `GET /health` returns `200` and `{"status":"ok"}` in 3.2 s, a cold start on the new image
  - Bruno CLI 4.4.0 with `--env cloud` and the session: `6 (6 Passed)`, `12/12`, 3.4 s, against `de23270`
  - Expiry previews with 7 images, `de23270` the newest and deployed: the applied rules expire nothing, because 7 is under 10 and the untagged image, pushed at 22:04:59 on 2026-12-11, is not yet a day old; spec 00016's pending check watches it expire. With rule 2 lowered to 3 in `--lifecycle-policy-text`, rule 2 expires only `c4baa83`, `expiry-check`, and `620cef9`, and keeps `9c3dd97`, `bc61229`, and the deployed `de23270`; the untagged image is left to rule 1
  - Two quick pushes: `8680d74` at 21:14:28 and `d9b8964` at 21:15:31. Both runs (49055297676 and 49055395666) passed all five jobs. `8680d74`'s `deploy` started at 21:15:46, after `d9b8964` landed, logged `Not deployed: main moved to d9b89646...`, and skipped sign-in and every AWS step. `d9b8964`'s `deploy` switched the function to `sha256:15d519de...` at 21:17:13, and the commit lookup prints `d9b89646134b095d44877d656248a7e02bb0f6f3`
  - Re-running `8680d74`'s `deploy` (attempt 2) logged `Not deployed` again; `CodeSha256` and `LastModified` stayed `15d519de...` and 02:17:13 UTC. A plan from the Mac still reports `No changes`

## Files

- `.github/workflows/ci.yml`; `infrastructure/terraform/github_oidc.tf`, `lambda.tf`, `ecr.tf`
- `AGENTS.md`: the CI section with `deploy`, the role's new policy, the PROD function section (how a merge deploys, which commit PROD runs, a missing function), the registry and function rules, the CI token rule (`publish` and `deploy`), and this spec in the tree
- `README.md`: the same, for a reader new to the pipeline
- Workspace: `PROGRESS.md`, 01.14 with `AI-00019` and its status

## Approach

1. Spec 00018 is `AUDITED`. Spec 00016's pending previews use their own `--lifecycle-policy-text`, so they can run after this apply.
2. Sign in, run the simulator and the image listing, and record them. Stop if anything is denied.
3. Change the Terraform, run the offline checks, plan, and apply. Check the real role with the simulator.
4. Change `ci.yml`, run the local checks and the missing function check, update `AGENTS.md` and `README.md`, and leave the changes unstaged on `main` for your audit.
5. After your commit, check the first automatic deploy, then the two quick pushes and the re-run, and record the results here.
