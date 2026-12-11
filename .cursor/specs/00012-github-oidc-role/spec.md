# GitHub OIDC role

## Outcome

The platform's AWS account trusts GitHub's OIDC token issuer. It has one IAM role, `corporate-ai-platform-github-actions`, that only this repository's workflow can assume, and only when it runs on a push to `main`. The role has no permissions, and each session lasts at most one hour. A new `aws-identity` job in the `CI` workflow assumes the role on every push to `main` and logs the role's name. It does not log the account ID. The job also checks that the role can read nothing else. Pull request runs skip the job. No access key exists anywhere.

## Out of scope

- Permissions to publish the image (01.12) or deploy (01.13), and plan or apply in CI (01.14)
- A protected GitHub environment with required reviewers, and branch protection on `main`: with the first deployment
- Budgets (FIN-01) and cost allocation tags (FIN-04)
- Any change to `src/`, `tests/`, the Dockerfile, `compose.yaml`, the collection, the state store, or the `checks`, `container`, and `terraform` jobs

## Reference

- User story: `AI-00012` (`user-stories/AI-00012-pipeline-signs-in-to-aws-with-github-oidc.md`)
- Roadmap increment 01.10, GitHub OIDC. `BANKING_AI_PLATFORM_SPEC_v2.md` section 5: GitHub Actions OIDC, no permanent access keys
- State backend and sign-in to mirror: `.cursor/specs/00011-terraform-remote-state/spec.md`, which must be `AUDITED`
- Checked while writing this spec:
  - The repository was created on 2026-12-08, so GitHub uses immutable subject claims. Its prefix is `repo:Mangamicker@102830288/corporate-ai-platform@1488714497`, from `GET /repos/{repo}/actions/oidc/customization/sub`.
  - The account has no OIDC provider yet. AWS documents that the managed policies of project accounts deny `iam:*Provider*`. In this account, though, listing and reading providers works, and the IAM policy simulator reports `iam:CreateOpenIDConnectProvider` and `iam:CreateRole` as allowed by the organization. The apply on 2026-12-11 confirmed it: both were created.
  - `aws-actions/configure-aws-credentials` v6.3.2 is commit `dc15517bef6b1d2dbba9c6871a971c61ecfbc08e`. It does not mask the account ID unless `mask-aws-account-id` is set.
  - The `ubuntu-24.04` runner ships AWS CLI 2.42.5.

## Contract

- Platform root module `infrastructure/terraform/`:

| File | Holds |
| --- | --- |
| `github_oidc.tf` | `aws_iam_openid_connect_provider.github`: URL `https://token.actions.githubusercontent.com`, client ID `sts.amazonaws.com`, no thumbprint, because AWS validates GitHub's certificate itself. `aws_iam_role.github_actions`: name `corporate-ai-platform-github-actions`, `max_session_duration = 3600`, no attached or inline policies. Its trust policy allows only `sts:AssumeRoleWithWebIdentity` from that provider, with `StringEquals` on `token.actions.githubusercontent.com:aud` = `sts.amazonaws.com` and `token.actions.githubusercontent.com:sub` = `repo:Mangamicker@102830288/corporate-ai-platform@1488714497:ref:refs/heads/main` |
| `outputs.tf` | `github_actions_role_arn` |

- Repository secret `AWS_ROLE_ARN`, set from the output with `terraform -chdir=infrastructure/terraform output -raw github_actions_role_arn | gh secret set AWS_ROLE_ARN`. It is a secret only so that GitHub masks the account ID in public logs. It is not a credential.
- Job `aws-identity` in `ci.yml`: `if: github.event_name == 'push' && github.ref == 'refs/heads/main'`, `ubuntu-24.04`, `timeout-minutes: 5`, and job-level `permissions: id-token: write` only. It has no checkout. Steps:
  1. "Sign in to AWS": `aws-actions/configure-aws-credentials` pinned by SHA, with `role-to-assume: ${{ secrets.AWS_ROLE_ARN }}`, `aws-region: us-east-2`, `role-duration-seconds: 900`, `role-session-name: github-${{ github.run_id }}`, `mask-aws-account-id: true`
  2. "Show role": `aws sts get-caller-identity --query Arn --output text | cut -d/ -f2`, which prints `corporate-ai-platform-github-actions`
  3. "Check role has no other access": fails if `aws s3api list-buckets` succeeds, otherwise prints that listing is denied. 01.12 replaces it when the role gains permissions

## Cost

$0. IAM OIDC providers, IAM roles, and STS calls are free. CloudTrail's default 90-day event history is free. GitHub Actions minutes are free for public repositories. No paid resource is created. The story asks for explicit approval anyway.

## Security

- Trust is pinned to exact values with `StringEquals`, with no wildcard. The immutable IDs stop a recycled user or repository name from matching. The trust holds for push runs on `main` only. Pull requests (`repo:...:pull_request`), other branches, tags, and environments produce other `sub` values and are refused
- Forks get neither an identity token nor secrets on `pull_request`, and the job's `if` skips pull requests anyway. The workflow keeps `permissions: contents: read` and the `pull_request` trigger. Only `aws-identity` gets `id-token: write` and reads `AWS_ROLE_ARN`
- The role has no policies, so every action other than `sts:GetCallerIdentity` is denied. Sessions last 15 minutes and are never written to disk or logs. CloudTrail records each `AssumeRoleWithWebIdentity` with the run ID as the session name
- The role's path is `/`, never `/managed/`, which the account's managed policies reserve for AWS
- Only the repository owner can push to `main` today. Anyone who gains push access to `main` can use the role. That is acceptable while it can do nothing, and it is revisited with branch protection

## Rollout and rollback

Apply from the Mac, set the secret, then commit. The first push to `main` runs the job. To roll back, delete the job, run `gh secret delete AWS_ROLE_ARN`, remove `github_oidc.tf` and the output, and apply, which destroys the role and the provider. The state bucket is untouched.

## Business rules

- If the apply is denied with `explicit deny in a service control policy`, stop and report it. The alternative is activating the account's advanced features, which is irreversible and needs the Paid Plan, so it needs a separate decision
- Plan and apply run from the Mac with `AWS_PROFILE=aws-tech-learn`, as in spec 00011. The region is `us-east-2` in the job too
- If GitHub's subject format ever changes, AWS refuses the job with `Not authorized to perform sts:AssumeRoleWithWebIdentity`. Read the current prefix from the endpoint above and update `github_oidc.tf`
- Validate does not check the trust policy against GitHub. Only a real run proves it

## Acceptance checks

- Locally: the offline Terraform checks pass. After apply, the plan reports `No changes`. `aws iam get-role` shows the trust above, and `list-attached-role-policies` and `list-role-policies` are both empty. `gh secret list` shows `AWS_ROLE_ARN`
- No file in Git contains the account ID or the role ARN
- On a throwaway branch `ci-check-00012` with one pull request ([#5](https://github.com/Mangamicker/corporate-ai-platform/pull/5), checked on 2026-12-11):
  - Commit 1, the real change: `checks`, `container`, and `terraform` pass, and `aws-identity` is skipped
  - Commit 2 removes the job's `if`: `aws-identity` fails at "Sign in to AWS" with `Not authorized to perform sts:AssumeRoleWithWebIdentity`, because a pull request is not `main`
- The pull request is closed without merging, and the branch is deleted. After the real commit, the push run on `main` passes all four jobs. Its "Show role" log prints the role name, and no log shows the account ID or a credential. "Check role has no other access" passes

## Files

- `infrastructure/terraform/github_oidc.tf`, `infrastructure/terraform/outputs.tf`: new
- `.github/workflows/ci.yml`: the `aws-identity` job
- `AGENTS.md`: folders, the job, the secret, and the CI rule amended for `aws-identity`, plus this spec in the tree
- `README.md`: how the pipeline signs in, how to apply and set the secret, how to check a run, and the fourth job
- Workspace: `PROGRESS.md`

## Approach

1. Spec 00011 must be `AUDITED` and committed, and you must approve the Cost section.
2. Write the Terraform, run the offline checks, then plan and apply from the Mac. Stop if AWS denies it.
3. Check the role with `aws iam`, then set the secret from the output without printing it.
4. Add the job and the docs, then run the throwaway pull request with its two commits.
5. Leave the real changes unstaged on `main`. After your audit, commit, push, and check the push run.
