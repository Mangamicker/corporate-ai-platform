# Publish the platform image to ECR

## Outcome

The account has one private ECR repository, `corporate-ai-platform`, with immutable tags, AES256 encryption, and an expiry rule that keeps the 10 most recent images and removes untagged ones after a day. It is persistent like the state bucket. On every push to `main`, after `checks`, `container`, and `terraform` pass, a new `publish` job pushes the exact image the `container` job tested, tagged with the full commit SHA. The run's summary shows the commit, the tag, the digest, and the image ID. The pipeline role can sign in to the registry, push to this repository, and read only this repository's images. Pull requests publish nothing and get no AWS credentials. `publish` replaces `aws-identity`, so it is the only job that asks for an identity token.

## Out of scope

- The Lambda function and deploying by digest: roadmap 01.13. Deploying on merge: 01.14. Rollback to an earlier digest: 01.16
- Vulnerability scanning (the registry stays on free `BASIC` scanning, with scan on push off), image signing, replication, pull-through cache, and the archive storage class
- SDK packages (phase 14), banking-api images (01B.07)
- Any change to `src/`, `tests/`, the Dockerfile, `compose.yaml`, the collection, the state store, the budget, or the role's trust policy

## Reference

- User story: `AI-00016` (`user-stories/AI-00016-pipeline-publishes-the-platform-image.md`)
- Roadmap increment 01.12, ECR or artifact packaging. `BANKING_AI_PLATFORM_SPEC_v2.md` section 5: immutable image in ECR, image by digest, build once
- [ADR 0001](../../../docs/adr/0001-platform-compute-and-networking.md): x86_64, 0.5 GB of images in ECR at \$0.05 a month. Role and job to change: `.cursor/specs/00012-github-oidc-role/spec.md`. Image: `.cursor/specs/00015-lambda-web-adapter/spec.md`, whose finding was that a local build adds a provenance attestation manifest
- Checked while writing this spec, on 2026-12-11, read-only:
  - `aws iam simulate-principal-policy` for `AccountFullAccessRole`, with `aws:RequestedRegion` set to `us-east-2`: on the repository ARN, every `ecr:` action Terraform and the checks need is allowed, also by the organization. That covers create, describe, and delete the repository, tag mutability, scanning settings, the lifecycle policy and its preview, tags, describe and get images, put image, and batch delete image. `ecr:GetAuthorizationToken` is allowed too, and so are `iam:PutRolePolicy`, `GetRolePolicy`, `DeleteRolePolicy`, and `ListRolePolicies` on the pipeline role
  - The same simulator for `corporate-ai-platform-github-actions` with the planned policy added as input: `GetAuthorizationToken` and the 7 actions in the Contract are allowed on this repository, also by the organization. `BatchDeleteImage`, `DeleteRepository`, the lifecycle and tag mutability actions, `SetRepositoryPolicy`, `GetDownloadUrlForLayer`, and `ListImages` are denied on it. Push and read on `repository/banking-api` are denied, and so are `ecr:DescribeRepositories`, `ecr:CreateRepository`, `s3:ListAllMyBuckets`, `s3:GetObject`, `iam:ListRoles`, `lambda:ListFunctions`, and `budgets:ViewBudget`. Today the role has no policies and no permissions boundary
  - The registry has no repositories and no replication rules, and its scanning type is `BASIC`
  - The `container` job log of the push run for spec 00015 on `main` (run 48920140286, the image with the adapter) shows `exporting layers`, `writing image sha256:...`, and `naming to ...corporate-ai-platform:local`, with no manifest list or attestation. So the runner uses Docker's classic image store, where the image ID is the config digest, and `docker push` writes a single image manifest
  - Price List API, `AmazonECR`, `us-east-2`: storage \$0.10 per GB-month
  - `actions/upload-artifact` v7.0.2 is commit `cf430e030ddbb5b0abf93d22962f4752f3646cd9`, and `actions/download-artifact` v8.0.2 is commit `9000827ccba6bdab643e8b6fd33ac0654aef8333`

## Contract

- Platform root module `infrastructure/terraform/`:

| File | Holds |
| --- | --- |
| `ecr.tf` | `aws_ecr_repository.platform`: `name = "corporate-ai-platform"`, `image_tag_mutability = "IMMUTABLE"`, `force_delete = false`, `encryption_configuration { encryption_type = "AES256" }`, `image_scanning_configuration { scan_on_push = false }`, `lifecycle { prevent_destroy = true }`. `aws_ecr_lifecycle_policy.platform` with two rules. Rule 1 expires `untagged` images 1 day after push (`sinceImagePushed`). Rule 2 (`any`, `imageCountMoreThan` 10) expires everything beyond the 10 most recent |
| `github_oidc.tf` | `aws_iam_role_policy.github_actions_publish`, named `publish-platform-image`, on the existing role. Statement `SignInToRegistry` allows `ecr:GetAuthorizationToken` on `*`, the only resource that action accepts. Statement `PushToPlatformRepository` allows `ecr:BatchCheckLayerAvailability`, `InitiateLayerUpload`, `UploadLayerPart`, `CompleteLayerUpload`, `PutImage`, `BatchGetImage`, and `DescribeImages` on `aws_ecr_repository.platform.arn` only |

- No new output: the repository URL holds the account ID. The workflow names the repository; the registry address is built at run time.
- `ci.yml`, job `container`: after the Bruno step, "Record image ID" writes `docker image inspect corporate-ai-platform:local --format '{{.Id}}'` to the job summary and to the job output `image-id`. On pushes to `main` only, "Save image" runs `docker save` to `image.tar`, and "Upload image" uploads it as artifact `platform-image` with `retention-days: 1`
- `ci.yml`, job `publish`, replacing `aws-identity`. It has `needs: [checks, container, terraform]`, the same `if` as before, `ubuntu-24.04`, `timeout-minutes: 10`, `permissions: id-token: write`, env `ECR_REPOSITORY: corporate-ai-platform`, and no checkout. Steps:
  1. "Download image", then "Load image": `docker load`, and fail unless the ID equals `needs.container.outputs.image-id` and the image is `linux/amd64`
  2. "Sign in to AWS", unchanged from `aws-identity`
  3. "Sign in to registry": the registry address is `<account>.dkr.ecr.us-east-2.amazonaws.com`, with the account read from `aws sts get-caller-identity` and kept in `$GITHUB_ENV`. Then `aws ecr get-login-password | docker login --username AWS --password-stdin`
  4. "Push image": tag `<registry>/corporate-ai-platform:${{ github.sha }}` and `docker push`
  5. "Record published image": `aws ecr describe-images` for the tag gives the digest. `aws ecr batch-get-image` gives the manifest. Fail unless the manifest is a single image (`application/vnd.docker.distribution.manifest.v2+json` or `application/vnd.oci.image.manifest.v1+json`) and its `config.digest` equals the tested image ID. Then write the commit, `corporate-ai-platform:<sha>`, the digest, the image ID, the media type, and the size to the summary, without the registry host
  6. "Check role has no other access": fails if `aws s3api list-buckets` succeeds
  7. "Sign out of registry": `docker logout`, always

## Cost

About \$0.05 a month, inside the \$10 ceiling approved in ADR 0001, so `limit_amount` stays at 10. Today's image is 50.7 MB compressed; 10 of them, with no layers shared, come to 0.47 GiB at \$0.10 per GB-month. Pushes into ECR and same-region pulls are free, and so are ECR API calls and `BASIC` scanning, which is off anyway. GitHub artifacts and minutes are free for public repositories. You approved this cost on 2026-12-11.

## Security

- Tags are immutable and there is no `latest`. A tag always means the same digest, and 01.13 deploys by digest anyway
- The role can push and read images only in this repository. It cannot delete an image, change the repository or its rules, push elsewhere, or read any other resource. The trust policy still admits only pushes to `main`, and sessions last 15 minutes
- The image is public-safe: it is built from this public repository, holds no secret, and is private only so nobody else pulls it
- The account ID never reaches Git, the summary, or the logs. The action masks it, and the registry address lives in `$GITHUB_ENV`. The registry password goes through a pipe, never an argument, and the runner's Docker credentials are removed at the end
- The artifact lives only inside the run for 1 day. The ID check proves the image `publish` loaded is the one `container` tested

## Rollout and rollback

Apply from the Mac, then a throwaway pull request, then the commit, whose push publishes the first image. To roll back the pipeline, remove `publish` and the artifact steps, then delete the role policy and apply. The repository, its images, and the expiry rule stay, because the repository is persistent. Removing it is a separate decision: drop `prevent_destroy` and delete its images first.

## Business rules

- One image per push to `main`, tagged with the full 40-character commit SHA. `publish` never builds. Re-running it for a published commit pushes the same digest under the same tag, which ECR accepts as a no-op, and the first image stays
- Only digests listed in a run's summary, or in `describe-images` for a commit's tag, are deployable. If "Record published image" fails, the image was pushed but is not deployable; it expires like any other. Find out why first, for example a runner image that moved to the containerd image store
- Keep 10 images: enough to roll back 10 pushes, and 10 times the current size stays under 0.5 GB. If 10 times the newest image's size passes 0.5 GB, lower the count or reopen the cost decision. ECR applies expiry within 24 hours after an image qualifies
- Persistent: `prevent_destroy` stays, `force_delete` stays `false`, and no cleanup of temporary resources may delete the repository
- If the apply is denied despite the simulator, stop and report it
- The Mac never pushes to the registry, except the checks below, which use `aws ecr put-image` and upload no layers

## Acceptance checks

- The offline Terraform checks pass. The plan adds exactly the repository, the lifecycle policy, and the role policy. After apply it reports `No changes`
- `describe-repositories` shows `IMMUTABLE`, `AES256`, and `scanOnPush: false`. `get-lifecycle-policy` shows the two rules, and `get-role-policy` shows the two statements
- The simulator against the real role, with no input policy, gives the same allowed and denied results as above
- On a throwaway branch `ci-check-00016` with one pull request:
  1. Commit 1, the real change: `checks`, `container`, and `terraform` pass, `container` records an image ID, and `publish` is skipped
  2. Commit 2 removes the `main` conditions from `publish` and the artifact steps. `publish` loads the image and fails at "Sign in to AWS" with `Not authorized to perform sts:AssumeRoleWithWebIdentity`
  3. Commit 3 also breaks a test: `checks` fails and `publish` is skipped
- The pull request is closed without merging, and the branch is deleted. After the real commit, the push run on `main` passes all four jobs, and its summary shows the commit, tag, digest, and image ID. `describe-images` shows the same tag and digest, and the image ID equals the one in the `container` job's summary
- From the Mac, `docker buildx imagetools inspect` on the digest shows one manifest for `linux/amd64`, with no index
- Immutability: re-running `publish` pushes the same digest again and changes nothing. Then, from the Mac, `put-image` of the same manifest re-serialized with `jq`, under the same tag, fails with `ImageTagAlreadyExistsException`. The digest under the tag does not change
- Expiry: from the Mac, `put-image` the re-serialized manifest under the tag `expiry-check`, and once more without a tag. After 24 hours, `start-lifecycle-policy-preview` with the applied policy expires only the untagged image. With the count lowered to 1 in `--lifecycle-policy-text`, it also expires the commit's image and keeps `expiry-check`. Then delete `expiry-check` with `batch-delete-image`, and see the untagged image disappear within a day
- No log, summary, or file in Git contains the account ID or a credential
- The steps in `README.md` to apply and to find a commit's digest work as written
- Results on 2026-12-11, before the commit:
  - Format and both validates pass. The plan added exactly `aws_ecr_repository.platform`, `aws_ecr_lifecycle_policy.platform`, and `aws_iam_role_policy.github_actions_publish`. The apply was not denied, and the next plan reports `No changes`
  - AWS shows `IMMUTABLE`, `AES256`, `scanOnPush: false`, the two rules, and `publish-platform-image` as the role's only policy, with its two statements. The simulator against the real role, with no input policy, gives the same results as before the apply
  - actionlint 1.7.12, with shellcheck, reports nothing on `ci.yml`
  - [Pull request #6](https://github.com/Mangamicker/corporate-ai-platform/pull/6), branch `ci-check-00016`. Commit 1: `checks`, `container`, and `terraform` passed, "Record image ID" ran, the save and upload steps were skipped, and `publish` was skipped. Commit 2: `publish` downloaded the artifact, and "Load image" printed `Loaded the tested image sha256:078cc25f... for linux/amd64`. It then failed at "Sign in to AWS" with `Not authorized to perform sts:AssumeRoleWithWebIdentity`. Commit 3: `checks` failed at "Test", and `publish` was skipped. The pull request was closed without merging, and the branch was deleted
  - No changed file contains the account ID, and `alerts.auto.tfvars` stays ignored
- Results on 2026-12-11, after commit `c4baa83`:
  - The push run on `main` (run 48922475376) passed all four jobs. `publish` loaded `sha256:4f65e4a3...`, `linux/amd64`, and published `corporate-ai-platform:c4baa83b2b5d702e5a4908dfd0c8714f7ff54f8e` as `sha256:ab266e9a165a8450c6eba538e7aff8dd478ca307677d8ac4663d7721ee87d363`, 51,624,521 bytes. `describe-images` shows that one image with the same tag and digest. Its manifest is `application/vnd.docker.distribution.manifest.v2+json` with `config.digest` `sha256:4f65e4a3...`, the tested image ID. `docker buildx imagetools inspect` from the Mac shows one manifest, `linux/amd64`, with no index
  - The logs never show the account ID: the registry appears only as `***.dkr.ecr.us-east-2.amazonaws.com`. "Check role has no other access" passed, and the job signed out of the registry
  - The README commands work as written. The digest command returns the digest for `HEAD`, and `ImageNotFoundException` for `f48343b`, which was never published
  - Changed from the spec: re-running `publish` (attempt 2) did not fail. Docker produced byte-identical layers and the same manifest digest, and ECR accepted the same digest under the same tag as a no-op; `imagePushedAt` stayed at the first push. The business rule, this check, `AGENTS.md`, and `README.md` now say so. Immutability holds where it matters: `put-image` of the manifest re-serialized with `jq -c` (`sha256:69633a8e...`) under the commit's tag failed with `ImageTagAlreadyExistsException`, and the tag still names `sha256:ab266e9a...`
  - Expiry setup: the same re-serialized manifest was put under `expiry-check`, and the manifest re-serialized with `jq --indent 4` (`sha256:24a60a4b...`) was put without a tag, at 22:05 (UTC-5). Both reuse the same layers. Still to run after 22:05 on 2026-12-12: the two previews, deleting `expiry-check`, and watching the untagged image expire

## Files

- `infrastructure/terraform/ecr.tf`: new. `infrastructure/terraform/github_oidc.tf`: the role policy
- `.github/workflows/ci.yml`: `container` steps and output, and `publish` in place of `aws-identity`
- `AGENTS.md`: folders, the `publish` job, the CI rule moved from `aws-identity` to `publish`, the registry rules (persistent, immutable, deploy by digest), and this spec in the tree
- `README.md`: how publishing works, how to find a commit's digest, what the role can do, and how images expire
- Workspace: `PROGRESS.md`, 01.12 to `AUDITED` when this spec is

## Approach

1. Spec 00015 must be `AUDITED` and pushed (done: run 48920140286 on `main` passed all four jobs on 2026-12-11), and you must approve the Cost section (done on 2026-12-11).
2. Write the Terraform, run the offline checks, plan, and apply from the Mac. Stop if AWS denies it. Check the repository, the policies, and the simulator.
3. Change `ci.yml`, update the docs, and run the throwaway pull request with its three commits.
4. Leave the real changes unstaged on `main`. After your audit, commit, push, check the push run, then run the immutability checks and start the expiry check. Record the preview results the next day.
