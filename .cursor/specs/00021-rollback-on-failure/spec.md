# Roll back PROD when a deploy or its smoke test fails

## Outcome

Before `deploy` changes the function, it records the digest the function runs and that image's commit. When Deploy image, Record deployed image, or Smoke test PROD fails, the same job points the function back at that digest, waits until Lambda reports `Successful`, and runs the smoke test again against the restored image. The run stays red. Its summary shows the removed and restored commit and digest, and both smoke test tables. A deploy whose smoke test passes tags its image `prod-<commit>`. The expiry rule always keeps the newest image with that tag, which is the image a rollback returns to, so the restored image stays in the registry while PROD runs it. The registry still holds at most 10 images. The pipeline role's permissions do not change.

## Out of scope

- Rolling back by hand to a chosen image after a passing deploy; fix forward with a merge or a `git revert`, as today
- Function versions, aliases, and traffic shifting (16.03); data and migration rollback (16.04, 16.05); alarms between deploys (phase 13); banking-api rollback (01B.07)
- Any change to `src/`, `tests/`, `compose.yaml`, the collection, the function's settings or role, the entry point, the IAM policies, the state store, or the budget. The Dockerfile changes only in the deliberate failure commit, which a revert undoes

## Reference

- User story: `AI-00021` (`user-stories/AI-00021-pipeline-rolls-back-prod-when-the-smoke-test-fails.md`)
- Roadmap increment 01.16, Rollback ("Restore previous artifact"). `BANKING_AI_PLATFORM_SPEC_v2.md` section 5: deploy, smoke tests, rollback on failure; image by digest; application rollback
- Mirrors the `deploy` job (specs 00019 and 00020), the expiry rule in `ecr.tf`, and the read-only checks from the Mac in spec 00020
- Checked while writing this spec, on 2026-12-12:
  - [ECR lifecycle policies](https://docs.aws.amazon.com/AmazonECR/latest/userguide/LifecyclePolicies.html): an image that matches the tagging requirements of a rule cannot be expired by a lower-priority rule; lower rules still count it. `tagPrefixList` needs `tagStatus: tagged`. `imageCountMoreThan` sorts by `pushed_at_time`, not by when a tag was added
  - [PutImage](https://docs.aws.amazon.com/AmazonECR/latest/APIReference/API_PutImage.html): adds a tag to an existing manifest; `ImageAlreadyExistsException` when that tag is already on that digest; `ImageTagAlreadyExistsException` when an immutable tag names another digest
  - `CodeSha256` of an image function is the deployed manifest digest without `sha256:`, as spec 00019 measured

## Contract

| File | Holds |
| --- | --- |
| `.github/workflows/ci.yml` | `deploy`: `timeout-minutes: 20` (was 10) and Sign in to AWS with `role-duration-seconds: 1800`, so a slow deploy, a rollback, and two smoke tests fit in one session. New **Record previous image** (`id: previous`) after Check function exists: `CodeSha256` from `get-function-configuration`; the commit is the 40-character hex tag from `describe-images --image-ids imageDigest=sha256:<sha>`, or `not in the registry` on `ImageNotFoundException` (any other error fails); outputs `digest` and `commit`; logs `corporate-ai-platform-api runs <digest> from <commit> before this deploy.` **Checkout** moves up, before Deploy image. Ids `deploy`, `deployed`, and `smoke` on Deploy image, Record deployed image, and Smoke test PROD. New **Tag image as passed in PROD** (`if: success()` and the head condition): manifest and media type from `batch-get-image` for `IMAGE_DIGEST`, then `put-image --image-tag prod-$GITHUB_SHA --image-digest "$IMAGE_DIGEST"`; `ImageAlreadyExistsException` counts as tagged. New **Roll back** (`id: rollback`, `timeout-minutes: 6`, `if: failure() && steps.previous.outcome == 'success' && (steps.deploy.outcome == 'failure' \|\| steps.deployed.outcome == 'failure' \|\| steps.smoke.outcome == 'failure')`): fails with `corporate-ai-platform-api already ran <digest> before this run, so there is no earlier image to restore.` when the two digests match, and with `Cannot roll back: <digest>, which corporate-ai-platform-api ran before this run, is no longer in the registry.` when `describe-images` finds nothing. Otherwise `update-function-code` with the image URI built from the session and the previous digest, `wait function-updated`, and fails unless `CodeSha256` equals it and `LastUpdateStatus` is `Successful`. Then writes a "Rollback" table to the summary (removed commit and digest, restored commit and digest, function, status). New **Smoke test after rollback** (`if: failure() && steps.rollback.outcome == 'success'`, `timeout-minutes: 3`): the Smoke test PROD command with report `/reports/smoke-after-rollback.json`; on failure it prints `Rolling back did not fix PROD: the restored image fails its smoke test too, so the cause is outside the image, such as the entry point.` **Record smoke test** becomes **Record smoke tests**: one table per report found, "Smoke test" and "Smoke test after rollback" |
| `infrastructure/terraform/ecr.tf` | Rule 1, untagged after 1 day, unchanged. New rule 2, "Keep the newest image that passed in PROD": `tagStatus: tagged`, `tagPrefixList: ["prod-"]`, `imageCountMoreThan: 1`. Old rule 2 becomes rule 3, "Keep the 9 most recent images": `any`, `imageCountMoreThan: 9`. The comment explains the 10-image bound |

No new variable, output, resource, or permission.

## Cost

\$0.00. Rollback and tagging are free API calls. The registry holds at most 10 images, as today: rule 3 keeps 9, and rule 2 can add 1 only when PROD's image is older than those 9. A rollback adds about a minute of runner time, only when a deploy fails. No new resource, so `limit_amount` stays at 10 and no cost approval is needed.

## Security

- The rollback target is read from Lambda at the start of the same job, never from an input, a tag, or a file, so a run can only return the function to what it already ran
- The role already holds every action this needs: `UpdateFunctionCode` and `GetFunctionConfiguration` on the function, and `BatchGetImage`, `DescribeImages`, `PutImage`, `GetDownloadUrlForLayer` on the repository. Tags are immutable, so `prod-<commit>` can never move to another digest, and the role still cannot delete an image or change the expiry rule
- The image URI holds the account ID: built from the session, never printed, masked by the sign-in step. The summary shows only commits, digests, the function's name, and statuses
- A 30-minute session is still short-lived and within the role's 1-hour maximum. Pull requests still get no token and change nothing in PROD

## Rollout and rollback

Before applying, PROD's image must be among the 9 most recent, so rule 3 cannot expire it before the first tag exists. Apply from the Mac before pushing: the plan replaces only the lifecycle policy. The commit's own push run then tags its image when its smoke test passes. To undo: revert the commit and apply. The `prod-` tags stay and are harmless, rule 3 expires their images by count, and a failed smoke test leaves PROD on the new image again.

## Business rules

- Roll back only one step: to the image the function ran when the job started. A failure in the head check, sign-in, Check function exists, Record previous image, or the tag step never rolls back. If tagging fails, the run is red, but PROD keeps the new image, which passed
- The run stays red after a rollback, and PROD runs an older commit than `main` until the next merge. That merge deploys and checks its own image as usual, and a newer pending `deploy` starts only after the rollback ends
- When the second smoke test fails, PROD keeps the restored image. Compare the two tables: the cause is outside the image, such as the entry point, its policy, or the pipeline role
- When the previous image is missing, or is the same digest, the function keeps the new image and the run says why. The commit lookup tells which commit PROD runs
- Only images that pass in PROD get `prod-<commit>`. Rule 2 keeps the newest of them, which is what PROD runs and what the next rollback returns to. While a new image is between its deploy and its tag, it is the newest pushed image, so rule 3 keeps it
- Never cancel a running `deploy`: a cancel after Deploy image skips the rollback. If it happens, re-run the job or merge again
- The Mac still never runs `update-function-code`. Lookups that read a commit from an image's tags must skip `prod-` tags
- Stop and report if the simulator or the apply is denied, or if a rollback in PROD is denied

## Acceptance checks

- Before applying, `aws iam simulate-principal-policy` for `AccountFullAccessRole` (`us-east-2`) allows `ecr:PutLifecyclePolicy`, `GetLifecyclePolicy`, `StartLifecyclePolicyPreview`, `GetLifecyclePolicyPreview`, and `DescribeImages` on the repository. For `corporate-ai-platform-github-actions`, as deployed: `lambda:UpdateFunctionCode`, `GetFunctionConfiguration` on the function and `ecr:BatchGetImage`, `DescribeImages`, `PutImage`, `GetDownloadUrlForLayer` on the repository allowed; `lambda:CreateFunction`, `DeleteFunction`, `UpdateFunctionConfiguration`, `InvokeFunction`, `PublishVersion`, `UpdateFunctionCode` on another function, `iam:PassRole`, `ecr:BatchDeleteImage`, and `ecr:PutLifecyclePolicy` denied. The results go here
- The image listing shows PROD's image among the 9 most recent. A preview with the planned rules in `--lifecycle-policy-text` keeps it and keeps at most 10 images
- The offline Terraform checks pass. The plan replaces only the lifecycle policy; after apply, `No changes`
- From the Mac, read-only: the Record previous image commands print PROD's digest and commit, and print `not in the registry` for a made-up digest. The Smoke test after rollback command without credentials fails and prints the "did not fix PROD" message. The Record smoke tests commands on both reports write two tables
- `actionlint` passes on `ci.yml`. Ruff, Pyright, and the tests pass. No changed file holds the account ID
- After the commit: its push run passes all five jobs with no rollback, its image gets `prod-<commit>`, and a preview keeps it
- Deliberate failure: a commit that sets `AWS_LWA_PORT=8002` in the Dockerfile passes `container`, because LWA does not run outside Lambda, then fails Smoke test PROD with a `5xx`. Roll back restores the previous digest, the second smoke test passes `12/12`, the run is red, and the summary shows the rollback and both tables. `CodeSha256` and the commit lookup give the restored commit. The bad image has no `prod-` tag, a preview keeps the restored image, and a plan from the Mac reports `No changes`
- A `git revert` of that commit deploys, passes, and gets tagged, and the function runs it
- The deploy failure trigger shares the Roll back step and differs only in its condition. Forcing Lambda to reject an image that passed `publish` has no safe way, so this path is checked by reading the condition and `actionlint`, and is recorded here as not exercised in PROD
- The deploy logs and summaries hold no account ID or credential. The `AGENTS.md` and README steps to tell whether PROD was rolled back, and which commit it runs, work as written
- Results on 2026-12-12, before the commit:
  - Simulator for `AccountFullAccessRole`, `us-east-2`: `ecr:PutLifecyclePolicy`, `GetLifecyclePolicy`, `StartLifecyclePolicyPreview`, `GetLifecyclePolicyPreview`, `DescribeImages` on the repository: allowed, also by the organization
  - Simulator for `corporate-ai-platform-github-actions`, as deployed: `lambda:UpdateFunctionCode`, `GetFunctionConfiguration` on the function and `ecr:BatchGetImage`, `DescribeImages`, `PutImage`, `GetDownloadUrlForLayer` on the repository allowed, also by the organization. `implicitDeny`: `lambda:CreateFunction`, `DeleteFunction`, `UpdateFunctionConfiguration`, `InvokeFunction`, `PublishVersion` on the function; `UpdateFunctionCode` on another function; `iam:PassRole` on the function's role; `ecr:BatchDeleteImage` and `PutLifecyclePolicy` on the repository. No permission was added
  - Images before the apply, oldest first: `c4baa83`, `expiry-check`, one untagged, `620cef9`, `9c3dd97`, `bc61229`, `de23270`, `8680d74`, `d9b8964`, `7a511e3`, `b8598c8`, `458ee9d`: 12 images of about 51.6 MB, two over the old count, waiting for ECR's daily pass. PROD runs `458ee9d` (`sha256:1a945506...`, `Successful`), the newest
  - Preview with the planned rules in `--lifecycle-policy-text`: rule 3 expires `c4baa83` and `expiry-check`, rule 1 the untagged image, and the other 9, including `458ee9d`, are kept. No `prod-` tag exists yet, so rule 2 selects nothing
  - Format and validate pass. The plan replaced only `aws_ecr_lifecycle_policy.platform` (1 to add, 1 to destroy). The apply was not denied, AWS shows the three rules, and the next plan reports `No changes`
  - From the Mac, each new step's own script extracted from `ci.yml`: Record previous image printed `corporate-ai-platform-api runs sha256:1a945506... from 458ee9d448bae418b44b3a84bbfe9f5ee1f5089a before this deploy.` and wrote both outputs; with a made-up digest it wrote `commit=not in the registry` and exited 0. Roll back, cut before its `image=` line so it could change nothing, printed the "no earlier image to restore" message for equal digests and the "Cannot roll back ... no longer in the registry" message for the made-up digest, both exiting 1, and passed its checks for `458ee9d`'s digest. Smoke test after rollback without credentials got `403` on `Get health`, skipped the rest, printed `Rolling back did not fix PROD: ...`, and exited 1. Record smoke tests with no report printed `No report for ...` and exited 0; with both reports it wrote a "Smoke test" and a "Smoke test after rollback" table, `Get health`, `403`, `0/2`. The report holds no header or key. Colima shares only the home folder, so a report under `/tmp` stays in the virtual machine; CI's `$RUNNER_TEMP` is unaffected
  - The README and `AGENTS.md` lookups print `458ee9d448bae418b44b3a84bbfe9f5ee1f5089a` for PROD, skipping `prod-` tags, and list every image's tags
  - `actionlint` 1.7.7 with ShellCheck 0.10.0, in its container, passes on `ci.yml`. Ruff, Pyright, and the 17 tests pass. No changed file contains the account ID
- Results on 2026-12-12, after the commit:
  - `e084666`'s push run (49063329239) passed all five jobs. `deploy` logged `runs sha256:1a945506... from 458ee9d... before this deploy.`, switched the function to `sha256:c0a48068...`, passed the smoke test `6 (6 Passed)`, logged `Tagged sha256:c0a48068... as prod-e084666...`, skipped Roll back and Smoke test after rollback, and Record smoke tests printed `No report for Smoke test after rollback.` The image carries both tags
  - Deliberate failure: `2100bd9` set `AWS_LWA_PORT=8002`. Its run (49063707001) passed `checks`, `container`, `terraform`, and `publish`, so the runner's checks did not catch it. `deploy` recorded `e084666` as the previous image and switched the function to `sha256:0cf7506f...`; Record deployed image passed. Smoke test PROD got `get-health (504 Gateway Timeout) - 29225 ms`, bailed, and failed. Tag image was skipped. Roll back logged `Rolled back corporate-ai-platform-api from sha256:0cf7506f... to sha256:c0a48068... from e084666...` about 20 s later. Smoke test after rollback passed `6 (6 Passed)`, `12/12`, `get-health (200 OK)` in 3.9 s on a cold start. The job and the run failed, as intended
  - After the rollback: `CodeSha256` `c0a48068...`, `Successful`, `Active`; the commit lookup printed `e084666f3f6335ba5c813462d8cba7243b1d39d0`; `2100bd9`'s image has only its commit tag, no `prod-` tag. A plan from the Mac reported `No changes`. An expiry preview kept `prod-e084666` and expired only `c4baa83`, `expiry-check`, `620cef9`, `9c3dd97` (rule 3) and the untagged image (rule 1), which ECR's daily pass had not yet removed after the apply
  - The revert `a2c9f23` (run 49064101148) passed all five jobs: `deploy` recorded `e084666` as the previous image, deployed `sha256:549897e7...`, passed `6 (6 Passed)`, `12/12`, and tagged it `prod-a2c9f23...`. The function runs it, and a plan from the Mac reports `No changes`
  - The logs of the three runs hold no account ID and nothing shaped like an access key
  - Not exercised in PROD, as planned: a failure in Deploy image or Record deployed image, the two refusals, and a failing second smoke test. Each was checked from the Mac before the commit

## Files

- `.github/workflows/ci.yml`; `infrastructure/terraform/ecr.tf`
- `AGENTS.md`: the CI section (`deploy` steps and rollback), the registry section (three rules, `prod-` tags, lookups that skip them), the PROD function section, the registry and function rules (replacing "keep every deploy on the newest image" and "deploying an earlier image is rollback (01.16)"), and this spec in the tree
- `README.md`: the same, replacing "fix forward" in "Smoke test" with how to read a rollback and what to do next
- `infrastructure/docker/Dockerfile`: only in the deliberate failure commit and its revert
- Workspace: `PROGRESS.md`, 01.16 with `AI-00021` and its status

## Approach

1. Spec 00020 is `AUDITED`.
2. Sign in, run the simulator, the image listing, and the preview with the planned rules, and record them. Stop if anything is denied.
3. Change `ecr.tf`, run the offline checks, plan, and apply.
4. Change `ci.yml`, run `actionlint`, the read-only commands from the Mac, and the local checks. Update `AGENTS.md` and `README.md`, and leave the changes unstaged on `main` for your audit.
5. After your commit, check its push run and the tag. Then prepare the deliberate failure commit for you to push, check the rollback, prepare its revert, and record every result here.
