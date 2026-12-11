# Compute and networking cost comparison

## Outcome

`docs/adr/0001-platform-compute-and-networking.md` records how the platform API will run in AWS, with its costs, limits, and the product owner's dated decision. `docs/adr/comparison.md` compares each compute, entry point, response mode, network design, streaming approach, and caller authentication approach for cost, request duration, IAM authentication, and what this account allows. No AWS or Azure resource is created, and no code, Terraform, or pipeline changes.

## Out of scope

- Creating any resource: the image registry and artifact (01.12), the deployment (01.13), and budget alerts (FIN-01)
- Building request signing in the SDK, the consumer registry, deadlines, timeouts, retries, streaming, or run identifiers (02.08, 14.03, 08.12, 12.01, 12.02)
- Model choice and token prices (04.03, 04.09, FIN-08), the cloud database, a custom domain, and banking-api's deployment (01B.07)

## Reference

- User story: `AI-00013` (`user-stories/AI-00013-approve-platform-compute-and-networking-costs.md`)
- Roadmap increment 01.11. `BANKING_AI_PLATFORM_SPEC_v2.md` sections 1, 15, 20, 21, and 24
- Account checks to mirror: the IAM policy simulator use in `.cursor/specs/00012-github-oidc-role/spec.md`
- Checked while writing this spec, on 2026-12-11:
  - API Gateway HTTP API ends every request at 30 seconds and cannot stream. REST API defaults to 29 seconds. With streaming it lasts up to 15 minutes, with a 5-minute idle limit on Regional endpoints. Without streaming, a Regional REST API can request a longer timeout through Service Quotas, which may lower its throttle quota.
  - Lambda streams natively only on Node.js. Python streams through Lambda Web Adapter with a function URL or API Gateway in streaming mode. Function URLs do not stream for functions inside a VPC.
  - Lambda Managed Instances needs a VPC and keeps 3 instances by default. It can scale to zero, and it bills EC2 price plus a 15% fee plus $0.20 per million requests.
  - Lambda Web Functions runs Python only in public preview, on `python3.15`, which AWS says is not for production. The platform is pinned to Python 3.12.
  - The VPC link of an HTTP API needs no load balancer, and Cloud Map needs SRV records for ECS tasks. Cloud Map costs $0.10 per registered resource per month plus $1 per million lookups.

## Contract

After the decision, the product owner split the record in two. The ADR keeps only the chosen stack: decision summary, context, the account check for its actions, how it works, authentication, costs, long requests, concurrency, network, out of scope, decision, consequences, and sources. `comparison.md` keeps the full account check, the combinations, long requests by row, streaming and authentication approaches, network designs, other criteria, and the options not chosen. Together they hold these sections:

| Section | Holds |
| --- | --- |
| Context | Callers: banking-api's role, the pipeline role, and the engineer's `aws login` session, all signing with IAM. HTTPS on the AWS-assigned URL, no custom domain. The Python 3.12 FastAPI image from `infrastructure/docker/Dockerfile`. Region `us-east-2`. Two usage scenarios: today, 2,000 requests a month at 1 s and 512 MB, and the agent phase, 20,000 requests at 10 s |
| Account check | Each needed action, the method, and whether it is allowed or denied (see Business rules) |
| Combinations | One row per compute, entry point, and response mode, with columns for the longest request, the stream idle limit, whether it serves HTTPS on the AWS URL, whether it checks IAM signatures, the Python streaming packaging, whether the limit can be raised and at what trade-off, the idle cost, and the monthly cost in each scenario. Rows that cannot work are marked with the reason, and omitted rows are listed with the reason |
| Long requests | Each case from the story's list. For each: the combinations and the pattern that handle it (stream, run identifier checked later, or queue worker), what happens at the limit, and the chain limit from banking-api to the platform |
| Network | No VPC compared with a VPC using NAT, private endpoints, a public IP, or IPv6, each with its monthly cost. The security criteria from the story, what would force a VPC later, and how each option later reaches Bedrock, S3, SQS, and a database |
| Other criteria | Packaging for 01.12, cold start, rate cap, how to stop all costs, operational effort, and learning value |
| Recommendation | Compute, entry point, response mode, and network. Monthly ceiling. FIN-01 as a precondition for 01.12 |
| Decision | Accepted, rejected, or changed. Date and approved ceiling |
| Sources | Each price and limit, with its URL and the date checked |

The combination table holds at least these rows:

- Lambda: function URL buffered, function URL streaming, HTTP API, REST API buffered, and REST API streaming
- Lambda Managed Instances: the same rows, noting the VPC
- ECS Fargate: HTTP API with VPC link and Cloud Map, REST API streaming over a VPC link, and a task with a public IP
- Lambda Web Functions: one row, not viable today
- Local only, and Azure Container Apps, as reference rows

## Cost

$0. The Price List API, the public price list files, the IAM policy simulator, and `describe` calls are free.

## Security

- Use only read-only calls: `iam simulate-principal-policy`, `ec2 describe-*`, and `pricing get-products`
- No account ID, ARN, or credential in the ADR. Print the caller ARN only to pass it to the simulator

## Rollout and rollback

N/A. This adds documentation only. To roll back, delete the ADR and its links.

## Business rules

- Simulate at least these actions with the signed-in role:
  - `lambda:CreateFunction`, `lambda:CreateFunctionUrlConfig`, `lambda:PutFunctionConcurrency`, and the capacity provider action of Lambda Managed Instances
  - `iam:PassRole`, `apigateway:POST`, `ecr:CreateRepository`
  - `ecs:CreateCluster`, `ecs:CreateService`
  - `servicediscovery:CreatePrivateDnsNamespace`, `servicediscovery:CreateService`
  - `ec2:CreateSecurityGroup`, `ec2:CreateVpcEndpoint`, `ec2:CreateNatGateway`
  - `logs:CreateLogGroup`, `logs:PutRetentionPolicy`
- Look up the exact action names in the AWS service authorization reference. Also check whether a default VPC exists in `us-east-2`. An option that needs a denied action is not viable
- Take prices for `us-east-2` from the Price List API. If the account denies that call, use the public price list files. Exclude credits. Show always-free allowances on their own line, and label every amount as estimated
- Include log storage with a set retention, and the image registry, in every AWS row
- The recommendation favors the lowest idle cost and justifies every fixed cost it keeps
- Streaming carries progress only. A financial answer is sent after it is validated (section 20)
- If a fact here turns out wrong, the ADR follows the source and says what changed

## Acceptance checks

- The ADR has every Contract section and row. Each total can be recomputed from the Context scenarios and the Sources
- Every AWS row shows HTTPS on the AWS URL, IAM signature support, the idle cost, and its account check result
- The recommended row checks IAM signatures, needs no denied action, and handles the interactive long cases within the chain limit
- `grep -E '[0-9]{12}|arn:aws' docs/adr/*.md` finds nothing
- `terraform -chdir=infrastructure/terraform plan` reports `No changes.`, and the existing checks and the Bruno run still pass
- The Decision section holds the product owner's answer and its date

## Files

- `docs/adr/0001-platform-compute-and-networking.md`: new
- `docs/adr/comparison.md`: new, the options compared
- `AGENTS.md`: the `docs/adr/` folder, a link to the ADR, and this spec in the tree
- `README.md`: a short "Architecture decisions" section linking the ADR and the comparison
- Workspace: `PROGRESS.md`

## Approach

1. Spec 00012 is `AUDITED`. Sign in with `aws login`.
2. Run the account checks and gather prices and limits, recording each source.
3. Write the ADR and compute both scenarios. Then ask the product owner for the decision and record it.
4. Update `AGENTS.md`, `README.md`, and `PROGRESS.md`, and run the acceptance checks.
5. Leave the changes unstaged for your audit.
