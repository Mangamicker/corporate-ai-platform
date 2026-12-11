# Platform API: options compared

This file holds every option analyzed for the platform API's compute, entry point, network, streaming, and caller authentication, with their costs and limits. The chosen stack is recorded in [ADR 0001](0001-platform-compute-and-networking.md).

All amounts are estimated USD per month, not quotes and not billed amounts. They exclude credits. Checked on 2026-12-11.

## Scenarios

- **What runs:** the platform API, a Python 3.12 FastAPI app, from the image built by `infrastructure/docker/Dockerfile`. Uvicorn listens on port 8001.
- **Callers:** banking-api's IAM role, the pipeline role, and the platform engineer's `aws login` session.
- **Region and account:** `us-east-2`, on AWS's free plan until 2027-06-11. The Lambda concurrency limit is 10.
- **Scenario A, today:** 2,000 requests a month, 1 s each, 512 MB.
- **Scenario B, agent phase:** 20,000 requests a month, 10 s each, 512 MB.
- **Both scenarios:** 5 KB of logs per request, and 0.5 GB of images kept in the registry.

## Account check

These checks ran on 2026-12-11 with `aws iam simulate-principal-policy`, as the signed-in role, with `aws:RequestedRegion=us-east-2`. They were read-only, and nothing was created.

| Actions | Result |
| --- | --- |
| `lambda:CreateFunction`, `CreateFunctionUrlConfig`, `PutFunctionConcurrency`, `CreateCapacityProvider`, `InvokeFunctionUrl` | Allowed |
| `iam:PassRole`, `apigateway:POST`, `ecr:CreateRepository` | Allowed |
| `ecs:CreateCluster`, `CreateService`, `RegisterTaskDefinition` | Allowed |
| `servicediscovery:CreatePrivateDnsNamespace`, `CreateHttpNamespace`, `CreateService` | Allowed |
| `ec2:CreateVpc`, `CreateSubnet`, `CreateSecurityGroup`, `CreateVpcEndpoint`, `CreateNatGateway`, `CreateEgressOnlyInternetGateway` | Allowed |
| `ec2:RunInstances`, for `t3.micro`, `m7g.large`, `c7g.large`, and `m7i.large` | Allowed |
| `logs:CreateLogGroup`, `PutRetentionPolicy`, `bedrock:InvokeModel`, `sqs:CreateQueue`, `s3:CreateBucket` | Allowed |
| `sts:GetWebIdentityToken`, `iam:EnableOutboundWebIdentityFederation` | Allowed. Outbound identity federation itself is disabled in the account today |
| Each action above without the region context | Explicit deny from the organization's policies, which block every other region |

Other facts found in the account:

- **Default VPC:** `us-east-2` has one, with 3 public subnets and no IPv6.
- **Lambda concurrency:** the limit is 10, all unreserved. Lambda keeps a minimum of unreserved concurrency, so reserved concurrency cannot be set on a function until the limit is raised.
- **API Gateway quotas:** the REST integration timeout is 29,000 ms and can be raised. The throttle rate is 10,000 requests per second.

## Compute and entry point

| Abbreviation | Meaning |
| --- | --- |
| LWA | Lambda Web Adapter, which lets an ordinary web app such as FastAPI run on Lambda |
| FURL | Lambda function URL |
| HTTP | API Gateway HTTP API |
| REST | API Gateway REST API, Regional |
| LMI | Lambda Managed Instances |

In the table, "IAM" means the entry point checks SigV4 signatures. "Idle" is the fixed monthly cost with no traffic. A and B are the monthly totals for each scenario, including logs and the registry.

| # | Compute and entry point | Response mode | Longest request | Stream idle limit | HTTPS on AWS URL | IAM | Python streaming | Longer limit? | Idle | A | B |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | ---: | ---: | ---: |
| 1 | Lambda + FURL | Buffered | 15 min, the function timeout | N/A | Yes | Yes | N/A | No, 15 min is the maximum | 0.05 | 0.07 | 1.77 |
| 2 | Lambda + FURL | Streaming | 15 min | None documented | Yes | Yes | LWA in the image, invoke mode `RESPONSE_STREAM` | No | 0.05 | 0.07 | 1.77 |
| 3 | Lambda + HTTP | Buffered | 30 s, fixed | N/A | Yes | Yes | Not supported | No | 0.05 | 0.07 | 1.79 |
| 4 | Lambda + REST | Buffered | 29 s | N/A | Yes | Yes | N/A | Yes, through a quota request, which may lower the throttle quota | 0.05 | 0.08 | 1.84 |
| 5 | Lambda + REST (chosen) | Streaming | 15 min | 5 min | Yes | Yes | LWA, and transfer mode `STREAM` on the integration | No | 0.05 | 0.08 | 1.84 |
| 6 | LMI + FURL or REST, minimum 1 instance | Buffered or streaming | Same as rows 1, 2, 4, and 5 | Same | Yes | Yes | LWA | Same | 79.29 | 79.30 | 79.34 |
| 7 | LMI, AWS default of 3 instances | Same | Same | Same | Yes | Yes | LWA | Same | 237.77 | 237.78 | 237.82 |
| 8 | LMI, scale to zero | Same | Same | Same | Yes | Yes | LWA | Same | 14.65 | Not viable | Not viable |
| 9 | Fargate + HTTP + VPC link + Cloud Map | Buffered | 30 s, fixed | N/A | Yes | Yes | Not supported | No | 13.31 | 13.32 | 13.40 |
| 10 | Fargate + REST + VPC link | Streaming | 15 min | 5 min | Yes | Yes | Native to Uvicorn | No | Not viable | | |
| 11 | Fargate task with a public IP | Either | None | N/A | No | No | Native | N/A | Not viable | | |
| 12 | Lambda Web Functions | Either | 15 min | N/A | Yes | Yes | Native | N/A | Not viable | | |
| 13 | Local only | Either | None | N/A | N/A | N/A | Native | N/A | 0 | 0 | 0 |
| 14 | Azure Container Apps, reference | Either | See note | N/A | Yes | No | Native | N/A | 5.07 | 5.08 | 6.58 |
| 15 | Databricks Apps, 1 Medium instance, with AI Search Standard | Either, through the Apps proxy | About 120 s assumed, 300 s measured, not configurable | Heartbeat every 10 s | Yes | No, Databricks OAuth | Native | No | 478.17 | 479.53 | 486.15 |

How the costs are built:

- **Lambda, rows 1 to 5:** \$0.20 per million requests, plus \$0.0000166667 per GB-second on x86, plus \$0.50 per GB of logs ingested, plus \$0.10 per GB-month in the registry. On top of that, HTTP costs \$1.00 per million requests and REST \$3.50 per million. Lambda's always-free allowance of 1 million requests and 400,000 GB-seconds a month covers the Lambda part of both scenarios. With it, rows 1 to 5 drop to between \$0.06 and \$0.17. Arm64 would cost 20% less per GB-second.
- **Lambda Managed Instances, rows 6 to 8:**
  - The cheapest supported instance is `m6g.large`: \$0.077 an hour on EC2, plus a 15% management fee of \$0.01155, which comes to \$64.64 a month per instance.
  - Its instances run inside a VPC. Logs and calls to Bedrock need two interface endpoints, at \$7.30 each per Availability Zone. That is one zone in rows 6 and 8, and three in row 7.
  - A NAT gateway instead would cost \$32.85 a month plus \$0.045 per GB.
  - Requests cost \$0.20 per million, with no duration charge.
  - Every LMI row includes the registry.
  - In row 8, the instance cost is \$0 while idle, but the endpoints keep billing. Its scenario totals depend on how long the instance runs after each start, so they are not estimated.
- **Fargate, row 9:**
  - The smallest task, 0.25 vCPU and 0.5 GB on x86, costs \$9.01 a month (\$7.21 on Arm).
  - Its public IPv4 address, used to pull the image and reach AWS services, costs \$3.65.
  - Cloud Map costs \$0.10 per registered task, plus \$1 per million lookups.
  - The private DNS namespace needs a Route 53 zone at \$0.50.
  - The pricing page lists no charge for the VPC link of an HTTP API.
- **Azure, row 14:** \$0.000024 per vCPU-second and \$0.000003 per GiB-second while active, \$0.40 per million requests, plus the Basic registry at \$0.1666 a day. The monthly free grant of 180,000 vCPU-seconds, 360,000 GiB-seconds, and 2 million requests covers both scenarios, which leaves \$5.07.
- **Databricks, row 15:**
  - A Medium app (2 vCPU, 6 GB) costs 0.5 DBU an hour at \$0.75, \$273.75 a month, whether or not it receives traffic. Apps neither scale to zero nor autoscale, and run a fixed count of 1 to 5 instances.
  - One AI Search Standard unit costs 4 DBU an hour at \$0.07, \$204.40 a month. It never scales to zero.
  - The scenario totals add serverless jobs, index syncs, document parsing, embeddings, and storage for the RAG workload.
  - Two instances, for availability and zero-downtime deployments, would cost \$751.92 idle.
  - Starting and stopping the app and deleting the search endpoint between work sessions would cost \$41.61 in A and \$108.12 in B, but the API answers nothing between sessions.

Why some rows are not viable:

- **Row 8:** after scaling to zero, the first request gets a `429` error. Lambda keeps rejecting requests until an instance starts, which takes a few minutes. That is unacceptable for interactive requests. Row 6 avoids it by paying for one instance all month.
- **Row 10:** a REST API reaches a VPC only through an Application or Network Load Balancer. Cloud Map is not supported for REST, and load balancers are excluded.
- **Row 11:** an IP address cannot get a public TLS certificate, and nothing in front of the task checks IAM signatures.
- **Row 12:** Python runs only on the `python3.15` preview runtime, which AWS says is not for production. The platform is pinned to Python 3.12.
- **Row 14:** banking-api's AWS role cannot sign requests for Azure. Azure would need Microsoft Entra workload identity instead. The ingress request limit is not checked, since this row is a reference only.
- **Row 15:** viable, but its fixed cost is 48 times the \$10 ceiling. It also cuts the longest interactive response to about 120 s, has no rate cap at the entry point, and needs AWS outbound identity federation, which is disabled today. Free Edition is not an option: it is for non-commercial use, has no workload identity federation, and stops apps after 24 hours.

Rows left out:

- **HTTP API with streaming:** HTTP APIs do not support streaming.
- **Fargate with a load balancer:** excluded by the story.
- **Edge-optimized REST APIs:** their stream idle limit is 30 s, and their timeout cannot be raised.
- **Databricks Model Serving as the API host:** it serves a single MLflow `predict` interface, not a FastAPI app with routes and an OpenAPI document.

## Long requests: which rows handle each case

| Case | Kind | Pattern | Combinations that handle it |
| --- | --- | --- | --- |
| An agent run that chains model and tool calls (phase 08) | Interactive | A deadline under the chain limit. When the run will take longer, stream progress events | Rows 2 and 5. Rows 1, 3, and 4 only within their limit. Row 15 up to about 120 s |
| A slow tool or downstream API that needs retries | Interactive | A timeout on each call, retries only while the deadline allows, a circuit breaker, and an abstention when time runs out (12.01 to 12.03, 06.07) | Every row, because the deadline keeps the run inside the limit |
| A chat answer streamed to the customer whose total time passes 30 s | Interactive | Stream the response. A financial figure is sent only after it is validated (section 20) | Rows 2 and 5. Row 15 up to about 120 s |
| Ingestion of a large document (phase 05) | Background | Return a job identifier at once, then poll. A worker takes each job from a queue | Every entry point. A worker Lambda allows 15 min per message, and Lambda Managed Instances up to 90 min |
| Evaluation runs that use a model as judge (phase 13) | Background | A run identifier, with one queue message per case | Same as ingestion |
| An index migration (07.09) | Background | Batches through a queue, each under 15 min | Same as ingestion |

## Streaming approaches

| Approach | Longest response | Python support | Extra cost, A / B | Result |
| --- | --- | --- | --- | --- |
| REST API, transfer mode `STREAM`, with LWA | 15 min, closed after 5 min without data | LWA | 0 / 0 | Chosen |
| Function URL, invoke mode `RESPONSE_STREAM`, with LWA | 15 min | LWA | -0.01 / -0.07, since there is no REST request fee | Fallback. Its only rate cap is the account's concurrency limit |
| REST API, buffered | 29 s, raisable by a quota request that may lower the throttle quota | Native | 0 / 0 | Not enough for long answers |
| HTTP API | 30 s, fixed | No streaming | -0.01 / -0.05 | Rejected |
| WebSocket API | Connections of up to 2 hours, closed after 10 idle minutes | Native, but the server pushes each message through the `@connections` API | About 0.20 / 2.00 for messages, plus a table to track connections | Rejected: more parts, and server-sent events are enough for one-way progress |
| A background run with polling | No limit | Native | A few cents in extra `GET` requests | Used for background work that can pass 15 minutes |
| Native Lambda streaming without an adapter | 15 min | Native on Node.js only | N/A | Not available for Python |

How the extra costs are built:

- **Function URL:** it removes the REST fee of \$3.50 per million requests, \$0.007 in A and \$0.07 in B.
- **HTTP API:** \$1.00 per million requests instead of \$3.50.
- **WebSocket API:** \$1.00 per million messages and \$0.25 per million connection minutes. About 100 messages per answer comes to 0.2 million messages in A and 2 million in B. Connection minutes stay under \$0.01.

## Caller authentication approaches

| Approach | What the caller sends | Secret the caller stores | Cost, A / B | Result |
| --- | --- | --- | --- | --- |
| IAM, `AWS_IAM` with SigV4 | A request signed with short-lived STS credentials | None | 0 / 0 | Chosen |
| Cognito user pool, client credentials (machine to machine), with a REST Cognito authorizer | A bearer access token, valid for 1 hour by default | The app client secret, in Secrets Manager | 0.54 / 1.08 with tokens cached. 4.90 / 45.40 with one token per request | Rejected for now |
| Lambda authorizer that validates a JWT from an external identity provider, such as Microsoft Entra ID | A bearer JWT | Depends on the provider | Under 0.01 / 0.01, with authorizer caching | For callers outside AWS. Not needed today |
| API keys with usage plans | A static key in `x-api-key` | The key | 0 / 0 | Rejected as authentication: AWS advises against it. Possible later for per-consumer quotas, on top of IAM |
| Mutual TLS | A client certificate | The private key | A custom domain and a certificate | Needs a custom domain |
| Databricks OAuth, with the platform on Databricks Apps | A bearer Databricks token through workload identity federation | None | See row 15 | Rejected with row 15 |

How the costs are built:

- **Cognito:** \$0.00225 per token request, the first price tier. App clients are free. A Secrets Manager secret costs \$0.40 a month. Cached means about 2 token requests per active hour, over 30 active hours in A and 150 in B: 60 tokens (\$0.14) and 300 tokens (\$0.68). Uncached means 2,000 and 20,000 tokens, \$4.50 and \$45.00. Both add the secret.
- **Lambda authorizer:** 128 MB for 100 ms per uncached request, at most \$0.01 in B before caching.

## Network designs

| Design | Fixed monthly cost | Notes |
| --- | ---: | --- |
| No VPC: Lambda reaches Bedrock, S3, SQS, and STS through their public endpoints, over TLS with SigV4 | 0 | Chosen |
| VPC with one NAT gateway | 32.85, plus 0.045 per GB | Needs a private subnet as well |
| VPC with interface endpoints | 7.30 per endpoint per zone, plus 0.01 per GB | One endpoint per service: Bedrock Runtime, Logs, ECR API, ECR Docker, SQS, STS. The S3 gateway endpoint is free |
| Public IPv4 on a task or instance | 3.65 per address | The cheapest outgoing route for Fargate |
| IPv6 with an egress-only gateway | 0 | The default VPC has no IPv6, and IPv6 support in ECR, Logs, and Bedrock was not checked |

How each option later reaches other services:

| Service | Lambda outside a VPC | Lambda Managed Instances or Fargate |
| --- | --- | --- |
| Bedrock, S3, SQS | Public endpoint with IAM. No fixed cost, only usage | Through the instance's egress: an endpoint per service, or NAT, or a public IP |
| Database | Only an engine reachable over HTTPS with IAM, such as the Aurora Data API or Aurora DSQL, or a public instance with TLS | A private database inside the VPC, at no extra network cost |

## Other criteria

| Criterion | Lambda (rows 1 to 5) | Lambda Managed Instances | Fargate (row 9) | Databricks Apps (row 15) |
| --- | --- | --- | --- | --- |
| Packaging | One image in ECR, today's Dockerfile plus the LWA extension | Same image | Today's image as it is | The app from source with a bundle |
| Cold start | About 1 to 3 s for a FastAPI image (estimated) | None at a minimum of 1 or more. Minutes from zero | None | None while running. Minutes after a stop |
| Requests per execution environment | 1 at a time | Many at a time | Many at a time | Many at a time |
| Request rate cap | FURL: none of its own. REST and HTTP: stage and route throttling | Maximum number of execution environments | HTTP throttling | None at the entry point |
| Stop all costs | Nothing to stop. Only the registry and log storage remain, at cents | Delete the capacity provider and the endpoints | Desired count to 0. The Route 53 zone stays at 0.50 | Stop the app and delete the search endpoint. The API is then down |
| Operational effort | Lowest | Instance sizing, the VPC, endpoints, and code safe for concurrent requests | Task sizing, the VPC, Cloud Map, and SRV records | A workspace, Unity Catalog grants, and federation policies |
| Learning value | Serverless, IAM, API Gateway, streaming | EC2 pricing applied to Lambda | Containers, VPC link, service discovery | Databricks end to end |

## Options not chosen, and when to reconsider them

Price alone rules none of these out. Each stays open and is reconsidered when its condition holds.

| Option | Why not now | Reconsider when |
| --- | --- | --- |
| Function URL with streaming | No rate cap of its own | Streaming through REST with LWA fails |
| HTTP API | 30 s fixed and no streaming | An endpoint always answers within 30 s |
| Lambda Managed Instances | A VPC, minutes from zero, from \$79.29 a month | Steady traffic keeps an instance busy, or a workload needs more memory or CPU than Lambda allows |
| Fargate | No request longer than 30 s without a load balancer, from \$13.31 a month | A long-running process, a background worker, or a load balancer is approved |
| Lambda Web Functions | Python in preview only | Python reaches general availability |
| Azure Container Apps | No IAM signing from AWS roles, and \$5.07 for the registry | The IAM decision changes |
| Databricks Apps | \$478.17 a month fixed, about 120 s per response, no entry rate cap | Apps and AI Search scale to zero, or a commitment covers the fixed cost |
| Cognito or an external identity provider for callers | Every caller is an AWS principal | A consumer without AWS credentials appears |
| WebSocket API | Server-sent events cover one-way progress | A feature needs messages from the client during a run |
| Local only | The roadmap needs a cloud health check | N/A |

## Sources

Checked on 2026-12-11.

- AWS Price List API, `us-east-2`. Lambda list published 2026-12-10 at 23:59:12 UTC. Services: `AWSLambda`, `AmazonApiGateway`, `AmazonECS`, `AmazonEC2`, `AmazonVPC`, `AmazonCloudWatch`, `AmazonECR`, `AWSCloudMap`, `AmazonRoute53`, `AmazonCognito`
- Lambda pricing and the always-free allowance: https://aws.amazon.com/lambda/pricing/
- API Gateway pricing: https://aws.amazon.com/api-gateway/pricing/
- REST streaming, 15 min with a 5 min idle limit, REST only: https://docs.aws.amazon.com/apigateway/latest/developerguide/response-transfer-mode.html
- REST private integrations through a load balancer only, with no Cloud Map: https://docs.aws.amazon.com/apigateway/latest/developerguide/private-integration.html
- HTTP API private integrations with Cloud Map, and SRV records: https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-develop-integrations-private.html
- Lambda streaming, native on Node.js only, with no function URL streaming inside a VPC: https://docs.aws.amazon.com/lambda/latest/dg/configuration-response-streaming.html
- LWA streaming with FastAPI: https://aws.github.io/aws-lambda-web-adapter/examples/fastapi.html
- Lambda Managed Instances overview and scaling: https://docs.aws.amazon.com/lambda/latest/dg/lambda-managed-instances.html and https://docs.aws.amazon.com/lambda/latest/dg/lambda-managed-instances-scaling.html
- Lambda Managed Instances egress through NAT or endpoints: https://aws.amazon.com/blogs/compute/build-high-performance-apps-with-aws-lambda-managed-instances/
- Lambda Web Functions runtimes, with `python3.15` in preview: https://docs.aws.amazon.com/lambda/latest/dg/web-functions-runtimes.html
- Cloud Map pricing: https://aws.amazon.com/cloud-map/pricing/
- WebSocket API quotas: https://docs.aws.amazon.com/apigateway/latest/developerguide/apigateway-execution-service-websocket-limits-table.html
- API keys are not for authentication: https://docs.aws.amazon.com/apigateway/latest/developerguide/api-gateway-api-usage-plans.html
- Cognito pricing, machine-to-machine: https://aws.amazon.com/cognito/pricing/
- Azure retail prices API, `eastus2`, Container Apps and Container Registry: https://prices.azure.com/api/retail/prices
- Azure Container Apps billing and free grant: https://learn.microsoft.com/en-us/azure/container-apps/billing
- Databricks rate card for `US East (Ohio)`, Premium: https://www.databricks.com/en-pricing-assets/data/pricing/AWS.json
- Databricks Apps pricing, compute size, and horizontal scaling: https://www.databricks.com/product/pricing/databricks-apps, https://docs.databricks.com/aws/en/dev-tools/databricks-apps/compute-size, and https://docs.databricks.com/aws/en/dev-tools/databricks-apps/horizontal-scaling
- Databricks AI Search pricing: https://www.databricks.com/product/pricing/vector-search
- Databricks Free Edition limits: https://docs.databricks.com/aws/en/getting-started/free-edition-limitations
