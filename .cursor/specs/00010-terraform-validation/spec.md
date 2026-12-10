# Terraform validation

## Outcome

`infrastructure/terraform/` holds the platform's first Terraform root module: Terraform `~> 1.17`, the AWS provider `~> 6.75` with its exact build in a committed lock file, and an `aws_region` input, with no resources. The format check, init, and validation run locally and in a new `terraform` job of the `CI` workflow without AWS credentials, a backend, or a state file.

## Out of scope

- Any resource, `plan`, `apply`, remote state, or locking: from the GitHub OIDC role, roadmap 01.10
- Terraform tests, TFLint, security scanners, and cost estimation (FIN-22). Default cost tags: FIN-04
- Azure, modules, and per-environment folders: when a resource needs them
- Any change to `src/`, `tests/`, the Dockerfile, `compose.yaml`, the collection, or the `checks` and `container` jobs

## Reference

- User story: `AI-00010` (`user-stories/AI-00010-platform-terraform-is-validated.md`)
- Roadmap increment 01.09, Terraform validation
- `BANKING_AI_PLATFORM_SPEC_v2.md` section 5, test matrix: Terraform is checked offline with format and validate; section 23: `infrastructure/{terraform,docker}/`
- Workflow to extend: `.cursor/specs/00008-ci-checks/spec.md`
- Checked while writing this spec: Terraform 1.17.3 and AWS provider 6.75.0 are the latest releases; `hashicorp/setup-terraform` v4.0.1 is commit `dfe3c3f87815947d99a8997f908cb6525fc44e9e`; Homebrew's core catalogue has no `terraform` formula since the licence change, so it installs from HashiCorp's tap

## Contract

- Root module `infrastructure/terraform/`:

| File | Holds |
| --- | --- |
| `versions.tf` | `required_version = "~> 1.17"`; `required_providers` `aws` = `hashicorp/aws`, `~> 6.75` |
| `providers.tf` | `provider "aws"` with `region = var.aws_region` and nothing else |
| `variables.tf` | `aws_region`: `string`, a description, no default; the region is chosen with the first resource |
| `.terraform.lock.hcl` | AWS provider 6.75.0 with hashes for `darwin_arm64` and `linux_amd64`, committed |

- Commands, from the repository root, added to the Commands table in `AGENTS.md`:

| Purpose | Command |
| --- | --- |
| Terraform format | `terraform fmt -check -recursive -diff infrastructure/terraform` |
| Terraform init | `terraform -chdir=infrastructure/terraform init -backend=false -input=false -lockfile=readonly` |
| Terraform validate | `terraform -chdir=infrastructure/terraform validate` |

- Job `terraform` in `.github/workflows/ci.yml`, on `ubuntu-24.04`, `timeout-minutes: 5`, in parallel with the other jobs, under the same `contents: read`. Steps: Checkout (pinned, `persist-credentials: false`), Set up Terraform (`hashicorp/setup-terraform` pinned by SHA, `terraform_version: "1.17.3"`, `terraform_wrapper: false`), Format, Init, Validate, running the three commands above.

## Rollout and rollback

Ships with the next push to `main` and creates nothing in any cloud. To roll back, remove the `terraform` job and the folder.

## Security

- No credentials, account IDs, backend, or secrets. `validate` does not configure the provider, so it never contacts AWS
- `.gitignore` adds `.terraform/`, `*.tfstate`, `*.tfstate.*`, `*.tfvars`, `*.tfvars.json`, `*.tfplan`, and `crash*.log`, so state, plans, and variable files with real values never reach Git
- The `.dockerignore` allowlist is unchanged, so no Terraform file reaches the image

## Business rules

- Install locally, only if `terraform version` fails: `brew tap hashicorp/tap && brew install hashicorp/tap/terraform`. It is free for this use under its BSL licence
- `-lockfile=readonly` fails init if the lock file does not match `versions.tf`, as `uv sync --locked` does. After a provider change, refresh it with `terraform -chdir=infrastructure/terraform providers lock -platform=darwin_arm64 -platform=linux_amd64` and commit it
- CI installs exactly 1.17.3; the local Homebrew version may be newer within `~> 1.17`. Raise `required_version` and the CI version together
- `fmt -check` exits non-zero and prints each unformatted file's path with its diff. `validate` exits non-zero and prints the error with its file and line
- `validate` does not check the root module's `provider` blocks: an undeclared variable or an unknown argument there still passes. Found during the pull request checks; such mistakes surface at the first `plan`, from roadmap 01.10

## Acceptance checks

- Locally, the three commands pass, and `git status` shows only the files below: no `.terraform/` folder and no state file
- On a throwaway branch `ci-check-00010` with one draft pull request, opened, read, and closed by the agent with `gh` as `Mangamicker`, as in spec 00008:
  - Commit 1, the real change: `CI / checks`, `CI / container`, and `CI / terraform` pass
  - Commit 2, `variables.tf` misindented: `terraform` fails at Format, and the log names `variables.tf`
  - Commit 3, commit 2 reverted and a throwaway `outputs.tf` whose output uses the undeclared `var.region`: `terraform` fails at Validate, naming `outputs.tf` and its line. A first attempt with `var.region` in `providers.tf` passed, which led to the rule on `provider` blocks above
- The pull request is closed without merging and the branch deleted; after the real commit, the push run passes all three jobs

## Files

- `infrastructure/terraform/versions.tf`, `providers.tf`, `variables.tf`, `.terraform.lock.hcl`: new
- `.gitignore`: the Terraform patterns above
- `.github/workflows/ci.yml`: the `terraform` job
- `AGENTS.md`: the folder, the commands, the job, the rules (no `plan` or `apply` yet, lock file, version pins), this spec in the tree
- `README.md`: Terraform install steps, the three commands, and the `terraform` job in "Continuous integration"

## Approach

1. Spec 00009 must be `AUDITED`, with `ci.yml` on `main`.
2. Install Terraform if needed, write the module, generate the lock file, and run the three commands.
3. Add the job and the `.gitignore` patterns, update `AGENTS.md` and `README.md`.
4. Run the throwaway pull request checks, then delete the branch and leave the real changes unstaged on `main`.
