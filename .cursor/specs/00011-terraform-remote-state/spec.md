# Terraform remote state

## Outcome

One private S3 bucket in `us-east-2` holds the platform's Terraform state: encrypted, versioned, with all public access blocked, HTTPS only, and locked with S3's native lock file. A new root module `infrastructure/terraform/state-store/` defines the bucket and keeps its own state in it. The platform root module `infrastructure/terraform/` uses the bucket as its backend and still has no resources. The platform engineer runs plan and apply from the Mac with short-lived credentials. CI keeps checking both root modules offline.

## Out of scope

- The GitHub OIDC role and any other platform resource: spec 00012, `AI-00012`
- Plan or apply in CI: roadmap 01.14. A dedicated least-privilege role for Terraform runs: when the pipeline applies
- Customer-managed KMS keys, replication, access logging, lifecycle rules, Object Lock, and MFA delete
- Budgets (FIN-01) and cost allocation tags (FIN-04)
- Any change to `src/`, `tests/`, the Dockerfile, `compose.yaml`, the collection, or the `checks` and `container` jobs

## Reference

- User story: `AI-00011` (`user-stories/AI-00011-platform-terraform-state-is-stored-remotely.md`)
- Roadmap increment 01.10, GitHub OIDC. This spec covers the state that the role needs
- `BANKING_AI_PLATFORM_SPEC_v2.md` section 1, Cost Approval First; section 21: protected and locked state, separate lifecycle for persistent resources
- Module and job to extend: `.cursor/specs/00010-terraform-validation/spec.md`
- Checked while writing this spec: S3 prices from the AWS price list for `us-east-1` published 2026-12-10, and the same rates in `us-east-2`. The AWS account is a project from AWS's new sign-up experience. Its home region is `us-east-2`, set from the contact address in Peru, and it denies regional resources in other regions. Moving to another region needs the Paid Plan and an irreversible activation of advanced features, so the region changed from `us-east-1` to `us-east-2` during implementation. `use_lockfile` has been generally available since Terraform 1.11, and `dynamodb_table` has been deprecated, with a warning since 1.15. `aws login` credentials work with AWS provider 6.23+ and the S3 backend from Terraform 1.15. `aws login` needs AWS CLI 2.32+. This Mac has AWS CLI 1.46.0 in `~/.local/bin`, and Homebrew offers 2.43.5

## Contract

- Root module `infrastructure/terraform/state-store/`, new:

| File | Holds |
| --- | --- |
| `versions.tf` | The same pins as the platform module: Terraform `~> 1.17`, `hashicorp/aws` `~> 6.75` |
| `providers.tf` | `provider "aws"` with `region = var.aws_region` |
| `variables.tf` | `aws_region`: `string`, default `"us-east-2"` |
| `main.tf` | `data "aws_caller_identity"`. `aws_s3_bucket` named `corporate-ai-platform-tfstate-<account ID>`, `force_destroy = false`, `lifecycle { prevent_destroy = true }`. `aws_s3_bucket_versioning` `Enabled`. `aws_s3_bucket_server_side_encryption_configuration` `AES256`. `aws_s3_bucket_public_access_block` with all four settings `true`. `aws_s3_bucket_policy` that denies every request where `aws:SecureTransport` is `false` |
| `outputs.tf` | `bucket`: the bucket name |
| `backend.tf` | `backend "s3"`: `key = "state-store/terraform.tfstate"`, `region = "us-east-2"`, `use_lockfile = true`, `encrypt = true`, no `bucket`. Added after the first apply (Approach) |
| `.terraform.lock.hcl` | AWS provider 6.75.0 for `darwin_arm64` and `linux_amd64`, committed |

- Platform root module `infrastructure/terraform/`: new `backend.tf` with the same backend block, except `key = "platform/terraform.tfstate"`. `variables.tf`: `aws_region` gets `default = "us-east-2"`.
- The bucket name is passed only at init, as `-backend-config="bucket=..."`. It is built from the account ID that AWS returns, so neither the name nor the account ID is in Git.
- The AWS CLI profile is `aws-tech-learn`, shared by every repository in the workspace because they use the same account. It exists only on the Mac, with region `us-east-2`.
- Commands, from the repository root, added to `AGENTS.md`:

| Purpose | Command |
| --- | --- |
| Sign in | `aws login --profile aws-tech-learn`, then `export AWS_PROFILE=aws-tech-learn` |
| Init against the store | `terraform -chdir=infrastructure/terraform init -input=false -lockfile=readonly -backend-config="bucket=corporate-ai-platform-tfstate-$(aws sts get-caller-identity --query Account --output text)"` |
| Plan | `terraform -chdir=infrastructure/terraform plan` |
| Same for the store | the init and plan above with `-chdir=infrastructure/terraform/state-store` |

- Job `terraform` in `ci.yml` gets two steps after Validate: "Init state store" and "Validate state store", which run the offline init (`-backend=false`) and validate in `state-store/`. Format already covers it through `-recursive`.

## Cost

Assumptions: under 1 MB stored, counting every state version for a year. About 50 plans or applies a month, each with about 5 writes and 10 reads. Prices are list prices for `us-east-2`, the same as `us-east-1`.

| Option | Monthly cost | Lock | Survives a lost Mac | CI can reach it later | Limits |
| --- | --- | --- | --- | --- | --- |
| S3, native lock, `us-east-2` (recommended) | about $0.002: storage $0.00002, 250 writes $0.00125, 500 reads $0.0002 | Yes | Yes, versioned | Yes, through the OIDC role | AWS bills it as $0.00 or $0.01 |
| Local state on the Mac | $0 | One machine only | No | No | Fails the story |
| S3 with a DynamoDB lock | the same plus a near-zero on-demand table | Yes | Yes | Yes | Deprecated, and one more resource |
| HCP Terraform free tier | $0 within its limits | Yes | Yes | Yes | Third-party account, terms to check, not AWS first |
| Azure Blob Storage | about the same as S3 | Yes, blob lease | Yes | Needs Azure sign-in in CI | Secondary cloud only for adapters |

Avoided on purpose: a KMS customer-managed key ($1 per month), DynamoDB, replication, and CloudTrail data events. The account allows only `us-east-2`. Bedrock inference in other regions stays available to project accounts. Approved by the user on 2026-12-10, first with `us-east-1`, then `us-east-2` once the account's home region was known, at the same cost.

## Security

- Short-lived credentials only, through `aws login`. In this project account, it signs in with the user's AWS Builder ID and returns a session for `AccountFullAccessRole`, so no IAM user is needed. This was found during implementation, after the spec had planned an IAM user. No access keys are created. The profile is chosen with `AWS_PROFILE`, never written in a `provider` or `backend` block
- The signed-in identity needs S3 rights in the account. It has full access for now, and a least-privilege role is out of scope
- The bucket is private and HTTPS-only, encrypted at rest, versioned, and blocks public access. `prevent_destroy` stops Terraform from deleting it
- `.gitignore` already covers `.terraform/` (which holds the init's bucket name), state, and plans. The `.dockerignore` allowlist is unchanged

## Rollout and rollback

Created once from the Mac after cost approval. CI never touches AWS. To roll back, delete both `backend.tf` files, run `terraform init -migrate-state` in each root module to bring the state back locally, remove `prevent_destroy`, empty every object version, and destroy the bucket. If the bucket is ever lost, re-run the Approach bootstrap and import nothing, because the platform has no resources yet.

## Business rules

- Before plan or apply, `aws --version` must print `aws-cli/2.32` or later. Install with `brew install awscli`. AWS CLI 1.x in `~/.local/bin` comes first in `PATH` and must be removed or moved behind it
- Plan and apply run only from the Mac, never in CI. The state store is persistent: no cleanup of temporary resources may delete it
- A second run while the state is locked fails with `Error acquiring the state lock` and shows who holds the lock. A lock left by a crashed run is released with `terraform force-unlock <ID>` only after checking that no run is active. Found during the lock check: a killed Terraform process leaves its `.tflock` behind, and the agent's shell kills background processes when a command ends
- Restore: with no run active, find the version with `aws s3api list-object-versions --bucket <bucket> --prefix platform/terraform.tfstate`, then copy it over the current one with `aws s3api copy-object --bucket <bucket> --key platform/terraform.tfstate --copy-source "<bucket>/platform/terraform.tfstate?versionId=<id>"`
- The region is written in four places: both `backend.tf` files and both `aws_region` defaults. Change them together
- Validate does not check the backend block's values. A wrong key or region shows up only at init
- Found after the bootstrap: in a working copy already initialized against the store, `init -backend=false` still contacts S3 and fails without a session, while `validate` keeps working offline. CI always starts from a fresh checkout and is not affected

## Acceptance checks

- Locally: the three offline commands pass for both root modules without credentials. With credentials, init against the store and a plan in each root module pass. The platform plan reports `No changes`
- `git status` shows only the files below. No `terraform.tfstate`, `.tfstate.backup`, or `.terraform/` folder is listed, and no file contains the account ID
- Lock: a throwaway `lock_test.tf` adds an output, so `terraform apply` waits at its confirmation prompt while holding the lock. Meanwhile `platform/terraform.tfstate.tflock` is in the bucket, and a second `terraform plan` fails with `Error acquiring the state lock`, showing who holds it. A first attempt with `terraform console` took no lock on an empty state
- Store: `get-bucket-versioning` shows `Enabled`, `get-bucket-encryption` shows `AES256`, `get-public-access-block` shows all four settings `true`, and the bucket policy denies insecure transport. Anonymous HTTPS and HTTP requests to the bucket and to the state object return `403`
- Versions: an apply with `lock_test.tf` and another without it leave two versions of `platform/terraform.tfstate`. Copying the older version back makes plan show the removed output again. A final apply returns plan to `No changes`, and `lock_test.tf` is deleted
- On a throwaway branch `ci-check-00011` with one draft pull request, opened and closed with `gh`: `CI / checks`, `CI / container`, and `CI / terraform` pass, including the two new steps. After the real commit, the push run passes

## Files

- `infrastructure/terraform/state-store/versions.tf`, `providers.tf`, `variables.tf`, `main.tf`, `outputs.tf`, `backend.tf`, `.terraform.lock.hcl`: new
- `infrastructure/terraform/backend.tf`: new. `infrastructure/terraform/variables.tf`: the default region
- `.github/workflows/ci.yml`: the two new steps
- `AGENTS.md`: folders, commands, the sign-in prerequisite, rules (replace "no plan or apply yet"), and this spec in the tree
- `README.md`: AWS CLI v2 install, sign-in, init against the store, lock, restore, and the new CI steps
- Workspace: the NOTES line in `AI-00011` about the pipeline jobs, because the Terraform job gains two offline steps

## Approach

1. Spec 00010 must be `AUDITED`, and the Cost table approved (done on 2026-12-10).
2. Without AWS, while the user prepares access to the account: install AWS CLI v2 and remove 1.x. Write `state-store/` without its `backend.tf`, generate its lock file, and add the platform `backend.tf` and the default region. Run the offline checks, add the CI steps, and update the docs.
3. Once the user has signed in with `aws login --profile aws-tech-learn`, confirm the account with `aws sts get-caller-identity`. Then run `init` and `apply` in `state-store/` with local state.
4. Add `state-store/backend.tf` and run `init -migrate-state` with the bucket name. Check that the state is in S3, then delete the local state files.
5. Init the platform root against the store, then run the plan, lock, store, and restore checks.
6. Run the throwaway pull request, and leave the real changes unstaged on `main`.
