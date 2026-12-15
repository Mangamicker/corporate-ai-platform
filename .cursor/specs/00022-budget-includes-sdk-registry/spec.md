# Budget includes the SDK registry

## Outcome

The account budget `account-monthly-cost` is $11 a month, the sum of the approved monthly ceilings: $10 for the platform API ([ADR 0001](../../../docs/adr/0001-platform-compute-and-networking.md)) and $1.00 for the SDK's package registry (`corporate-ai-sdk:docs/adr/0001-sdk-package-registry.md`). Its alerts follow: actual spend above $5.50 and $11, and a forecast above $11. Nothing else in the budget changes.

## Out of scope

- The registry, its roles, and the SDK's Terraform: `corporate-ai-sdk:.cursor/specs/00004-private-package-registry/spec.md`
- Budgets per service or tag (FIN-04), budget actions, alert thresholds or addresses
- Any other file in `infrastructure/terraform/`, `src/`, `tests/`, or `ci.yml`

## Reference

- User story: `AI-00025` (`user-stories/AI-00025-only-the-sdk-installs-from-the-private-registry.md`), roadmap increment 01B.11
- The rule in `AGENTS.md`: every approval that adds a monthly ceiling raises `limit_amount` to the new sum. The SDK registry's $1.00 ceiling was approved on 2026-12-14 in `AI-00024`, and the budget was not raised then
- Budget created by `.cursor/specs/00014-aws-budget-alerts/spec.md`. Sign-in, init, and plan as in `AGENTS.md`

## Contract

- `infrastructure/terraform/budgets.tf`: `limit_amount = "11"`. The comment names both ceilings: platform ADR 0001 ($10) and SDK ADR 0001 ($1)
- No new resource, variable, or output

## Rollout and rollback

Plan and apply from the Mac. The plan shows one in-place update of `aws_budgets_budget.account_monthly`, `limit_amount` from `10` to `11`. To roll back, set it to `10` and apply. That is correct only if the SDK registry is removed.

## Business rules

- Amounts are estimated ceilings, not forecasts. The budget warns and never stops spend
- `prevent_destroy` and the alert addresses do not change. The plan must not print an address

## Acceptance checks

- The offline Terraform checks pass without credentials
- The plan shows exactly one in-place update, `limit_amount` `10` to `11`, and no address. After apply, it reports `No changes`
- `aws budgets describe-budget` shows `BudgetLimit.Amount` `11.0` `USD`, and `describe-notifications-for-budget` still shows the three alerts
- After the commit, the push run on `main` passes all its jobs
- Results on 2026-12-14: the offline checks passed in a clean copy with no credentials. The plan showed one in-place update, `limit_amount` `"10.0"` to `"11"`, and no address, and the apply changed 1 resource. The next plan reports `No changes`. `describe-budget` shows `11.0` `USD`, `COST`, `MONTHLY`. The three alerts are unchanged (`ACTUAL` 50 and 100, `FORECASTED` 100), and `account-monthly-cost` is still the account's only budget

## Files

- `infrastructure/terraform/budgets.tf`: the amount and its comment
- `AGENTS.md`: `$11` in the folder line for `budgets.tf` and in "AWS budget", naming both ceilings, and this spec in the tree
- `README.md`: "Budget alerts" with $11, $5.50, and both ADRs

## Approach

1. Spec 00014 is `AUDITED`, and the SDK's ADR 0001 is accepted.
2. Change the amount and the docs, run the offline checks, then plan and apply from the Mac after your OK.
3. Leave the changes for review. After your audit, commit and push to `main`, and check the run.
4. Then apply `corporate-ai-sdk:.cursor/specs/00004-private-package-registry/spec.md`.
