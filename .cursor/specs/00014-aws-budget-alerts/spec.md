# AWS budget alerts

## Outcome

The AWS account has one monthly cost budget, `account-monthly-cost`, of $10, the sum of the monthly ceilings approved so far (ADR 0001). It counts spend before credits and refunds, so the free plan credits do not hide it. It emails the platform engineer when actual spend passes 50% and 100% of the budget, and when the forecast for the month passes 100%. The budget lives in the platform root module, is applied from the Mac, and is protected from destroy like the state bucket. The email addresses stay out of Git and out of plan output. It is the account's only budget. This happens before 01.12 creates the first paid resource for the API.

## Out of scope

- Budget actions, budgets per service or tag (FIN-04), Cost Explorer (FIN-05), Azure budgets (FIN-02)
- The image registry and any other platform API resource: roadmap 01.12
- Any change to `src/`, `tests/`, the Dockerfile, `compose.yaml`, the collection, the state store, the GitHub OIDC role, or `ci.yml`

## Reference

- User story: `AI-00014` (`user-stories/AI-00014-alert-before-aws-spend-passes-the-approved-ceiling.md`)
- FinOps increment FIN-01, AWS Budgets. `BANKING_AI_PLATFORM_SPEC_v2.md` section 1, Cost Approval First; section 24: alerts are not hard caps
- Ceiling: [ADR 0001](../../../docs/adr/0001-platform-compute-and-networking.md), $10 a month. Sign-in, init, and plan: `.cursor/specs/00011-terraform-remote-state/spec.md`
- Checked while writing this spec, on 2026-12-11, read-only:
  - `aws iam simulate-principal-policy` for `AccountFullAccessRole`: `budgets:ModifyBudget`, `ViewBudget`, `TagResource`, and `ListTagsForResource` are allowed, also by the organization, with `aws:RequestedRegion` set to `us-east-1`, `us-east-2`, or unset
  - `describe-budgets` returns no budgets. The account's spend for December, before credits, is $0.00
  - AWS provider 6.75.0's `aws_budgets_budget` supports `filter_expression` with `not` and `dimensions`, and `metrics`, the filter the AWS console writes to exclude credits and refunds

## Contract

- Platform root module `infrastructure/terraform/`:

| File | Holds |
| --- | --- |
| `budgets.tf` | `aws_budgets_budget.account_monthly`: `name = "account-monthly-cost"`, `budget_type = "COST"`, `time_unit = "MONTHLY"`, `limit_amount = "10"`, `limit_unit = "USD"`, `metrics = ["UnblendedCost"]`, `filter_expression { not { dimensions { key = "RECORD_TYPE", values = ["Credit", "Refund"] } } }`, `lifecycle { prevent_destroy = true }`. Three `notification` blocks, all `comparison_operator = "GREATER_THAN"`, `threshold_type = "PERCENTAGE"`, `subscriber_email_addresses = var.budget_alert_emails`: `ACTUAL` 50, `ACTUAL` 100, `FORECASTED` 100. A comment on `limit_amount` says it is the sum of approved monthly ceilings and names ADR 0001 |
| `variables.tf` | `budget_alert_emails`: `set(string)`, `sensitive = true`, no default. Validation: 1 to 10 addresses, each matching `^[^@\s]+@[^@\s]+$` |

- Local file `infrastructure/terraform/alerts.auto.tfvars`, never committed (`.gitignore` already covers `*.tfvars`): `budget_alert_emails = ["..."]`. Terraform loads it automatically, so the existing init and plan commands do not change. Without it, plan asks for the value.
- No output. The budget is read with `aws budgets describe-budget --account-id <id> --budget-name account-monthly-cost`.

## Cost

$0. AWS Budgets pricing page, checked 2026-12-11: monitoring budgets and their notifications is free. Charges apply only to budgets with actions after the first two ($0.10 a day each) and to budget reports ($0.01 each). This spec uses neither. Email delivery is part of Budgets, with no SNS topic. The story asks for explicit approval anyway.

## Security

- The addresses are personal data and the repository is public. They live only in the local `alerts.auto.tfvars` and in the state, which is private, encrypted, and HTTPS-only. `sensitive = true` keeps them out of plan and apply output
- No account ID in Git: the `describe-budget` command reads it from `aws sts get-caller-identity` at run time
- The pipeline role gets no permission. Plan and apply run only from the Mac with `aws login`

## Rollout and rollback

Apply from the Mac after cost approval. CI only validates offline, and validate needs no value for the variable. To roll back, remove `prevent_destroy`, apply, then delete `budgets.tf` and the variable and apply again. The account is then left with no budget, so roll back only when another budget replaces it.

## Business rules

- An alert is a warning, not a cap. AWS keeps running and billing every resource. When one arrives: find the service in the billing console, and if a forecast or bill passes an approved ceiling, reopen that decision before more is spent (ADR 0001)
- Every approval that adds a monthly ceiling raises `limit_amount` to the new sum in the same change. The budget covers the whole account, including banking-api later
- The budget is persistent: no cleanup of temporary resources may delete it, and `prevent_destroy` stays
- The forecast alert stays silent until AWS has several weeks of usage history. The actual spend alerts work from the first day
- AWS updates budget spend up to three times a day, so an alert can arrive hours after the spend
- If apply is denied despite the simulator, stop and report it
- Found during the delivery check: an alert sent before its address is verified with AWS is lost, and AWS sends each alert only once a month. After adding or changing an address, confirm AWS's verification email at once

## Acceptance checks

- Locally: the offline Terraform checks pass without credentials and without `alerts.auto.tfvars`. After apply, the plan reports `No changes`, and its output shows no address
- `describe-budget` shows $10 `MONTHLY` `COST`, `UnblendedCost`, and the credit and refund filter. `describe-notifications-for-budget` shows the three alerts. `describe-subscribers-for-notification` shows `EMAIL` subscribers for each
- The budget's actual spend matches the billing console's December charges before credits
- Delivery: a temporary notification added with `aws budgets create-notification`, `ACTUAL`, `ABSOLUTE_VALUE`, below the current spend, or `EQUAL_TO` 0 while the spend is $0.00, emails the engineer within 24 hours. It is then deleted, and the plan reports `No changes` again. If no email arrives because the spend is $0.00, the spec records it, and delivery is proven at the first non-zero spend, at the latest with 01.12
- `describe-budgets` lists only `account-monthly-cost`
- No file in Git contains an email address or the account ID. After the commit, the push run on `main` passes all four jobs
- Results on 2026-12-11: the offline checks pass in a clean copy with no credentials and no `alerts.auto.tfvars`. The plan added only the budget and hid the three notifications as sensitive. After apply, the plan reports `No changes`. AWS shows the budget as specified, `HEALTHY`, with December's actual spend at $0.00, and one `EMAIL` subscriber on each alert. `describe-notifications-for-budget` prints `None` as the threshold type of the three alerts, because AWS omits the default `PERCENTAGE`. The temporary `ACTUAL` `EQUAL_TO` 0 `ABSOLUTE_VALUE` notification was accepted and went straight to `ALARM`, but no email arrived. You then verified the address with AWS. The notification was deleted and created again, went back to `ALARM`, and its email arrived within the hour. It was deleted, and the plan reports `No changes` again. You confirmed that the billing console's December charges before credits match the budget's $0.00

## Files

- `infrastructure/terraform/budgets.tf`: new. `infrastructure/terraform/variables.tf`: the variable
- `AGENTS.md`: the budget in folders and the Terraform section, the local `alerts.auto.tfvars`, rules (raise the amount with each approval, keep `prevent_destroy`, never commit the file), and this spec in the tree
- `README.md`: a Budget alerts section: who receives them, how to create `alerts.auto.tfvars`, change an address or the amount, check the budget, and what to do when an alert arrives
- Workspace: `PROGRESS.md`

## Approach

1. Spec 00013 must be `AUDITED` (done), and you must approve the Cost section.
2. Write `budgets.tf` and the variable, and run the offline checks.
3. Create `alerts.auto.tfvars`. You chose to give the address in the chat on 2026-12-11, so the agent wrote the file, and the address is in that chat's transcript. Then plan and apply from the Mac, and check the budget with the `aws budgets` commands, without printing addresses.
4. Run the delivery check, then delete the temporary notification and confirm `No changes`.
5. Update the docs, leave the changes unstaged on `main`, and after your audit, commit, push, and check the push run.
