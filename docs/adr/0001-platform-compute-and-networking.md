# ADR 0001: Platform API compute, streaming, and authentication

Status: Accepted

Date: 2026-12-11

Story: `AI-00013`, roadmap increment 01.11. Spec: `.cursor/specs/00013-compute-cost-comparison/spec.md`

The options analyzed, with their costs, are in [comparison.md](comparison.md). All amounts are estimated USD per month, not quotes and not billed amounts. They exclude credits.

## Decision summary

| Area | Choice |
| --- | --- |
| Compute | A standard on-demand Lambda function from the container image, x86_64, 512 MB |
| Web app | The existing Python 3.12 FastAPI app, unchanged, run by Uvicorn on port 8001 inside the function |
| Adapter | Lambda Web Adapter (LWA) 1.1.0, copied into the image as an extension, with `AWS_LWA_INVOKE_MODE=response_stream` |
| Entry point | API Gateway REST API, Regional, on the AWS-assigned URL, with stage throttling |
| Streaming | Transfer mode `STREAM` on the Lambda proxy integration. Responses as server-sent events (`text/event-stream`) |
| Caller authentication | `AWS_IAM` on every method: callers sign with SigV4 using short-lived STS credentials |
| Network | No VPC |
| Monthly ceiling | \$10 |

## Context

- **What runs:** the platform API, a Python 3.12 FastAPI app, from the image built by `infrastructure/docker/Dockerfile`.
- **Callers:** banking-api's IAM role, the pipeline role through GitHub OIDC, and the platform engineer's `aws login` session. All of them already hold AWS credentials.
- **Requests:** most endpoints answer in about a second. Chat answers and agent runs (phases 06 to 08) can pass API Gateway's 29 s buffered limit, so they must stream.
- **Entry point:** HTTPS on the address AWS assigns. There is no custom domain.
- **Region and account:** `us-east-2`, the only region this account can create resources in. The account is on AWS's free plan until 2027-06-11, and its Lambda concurrency limit is 10.
- **Scenario A, today:** 2,000 requests a month, 1 s each, 512 MB.
- **Scenario B, agent phase:** 20,000 requests a month, 10 s each, 512 MB.
- **Both scenarios:** 5 KB of logs per request, and 0.5 GB of images in ECR.

## Account check

These checks ran on 2026-12-11 with `aws iam simulate-principal-policy`, as the signed-in role, with `aws:RequestedRegion=us-east-2`. They were read-only, and nothing was created.

| Actions | Result |
| --- | --- |
| `lambda:CreateFunction`, `PutFunctionConcurrency` | Allowed |
| `iam:PassRole`, `apigateway:POST`, `ecr:CreateRepository` | Allowed |
| `logs:CreateLogGroup`, `PutRetentionPolicy`, `bedrock:InvokeModel`, `sqs:CreateQueue`, `s3:CreateBucket` | Allowed |
| Each action above without the region context | Explicit deny from the organization's policies, which block every other region |

- **Lambda concurrency:** the limit is 10, all unreserved, shared by every function in the account, including banking-api's later. Lambda keeps a minimum of unreserved concurrency, so reserved concurrency cannot be set until the limit is raised.
- **API Gateway quotas:** the REST integration timeout is 29,000 ms. The throttle rate is 10,000 requests per second.

## How it works

```mermaid
flowchart LR
 C[banking-api, pipeline, engineer] -->|HTTPS, SigV4| G[API Gateway REST, AWS_IAM, STREAM]
 G -->|response streaming invoke| W
 subgraph E[Lambda execution environment]
  W[LWA extension] -->|HTTP to 127.0.0.1:8001| U[Uvicorn + FastAPI]
 end
 U -->|IAM role| B[Bedrock, S3, SQS]
```

- **Request path:** API Gateway checks the SigV4 signature against IAM, then invokes the function with response streaming. LWA turns the invocation into an ordinary HTTP request to Uvicorn, and streams the response back as FastAPI writes it.
- **Streaming endpoints:** return a `StreamingResponse` of server-sent events. Progress events go first. A financial figure is sent only after it is validated (section 20).
- **Other endpoints:** return a normal response through the same path. Response streaming mode also carries non-streamed responses.
- **LWA settings:**
  - `AWS_LWA_INVOKE_MODE=response_stream`.
  - `AWS_LWA_PORT=8001`.
  - `AWS_LWA_READINESS_CHECK_PATH=/health`.
- **Outside Lambda:** the extension is inert, so the same image keeps running in Compose and CI.
- **Function timeout:** 01.13 sets it from the deadline (section 16). One function serves every route, so the timeout covers the longest route, and each route enforces its own deadline in code.
- **Health check in the cloud:** `GET /health` keeps no authentication inside the app, as its contract says. API Gateway still requires SigV4 on it, like every other method, so the cloud check in 01.13 signs its request.

## Authentication

Two different identities reach the platform. **The caller** is the service that sends the request, such as banking-api. **The customer** is the person banking-api acts for. This ADR decides only the caller. Customer identity arrives in phase 02.

Why IAM:

- IAM is token-based: callers hold STS session credentials that expire within hours. Nothing is created, rotated, or stored, which meets "no secrets in Git, prompts, or logs".
- Every current caller is already an AWS principal, so access is a grant on the caller's role (`execute-api:Invoke` on this API's ARN).
- It costs nothing and adds no service.

What IAM means for callers:

- SigV4 uses the `Authorization` header. A bearer token for the customer (phase 02) must go in a separate header.
- The SDK signs requests with botocore's SigV4 signer.
- Bruno's AWS Signature v4 auth mode uses the engineer's session.
- Signing covers the request only. The streamed response needs nothing extra.

Customer identity, in phase 02:

- banking-api sends a short-lived signed token for the customer in its own header, next to the SigV4 signature.
- The platform validates the signature, audience, expiry, and consumer in the app before any retrieval or tool call.
- Customer identity always comes from that token, never from model output.

## Costs

| Line | Price | A | B |
| --- | --- | ---: | ---: |
| Lambda requests | \$0.20 per million | 0.00 | 0.00 |
| Lambda duration, x86_64, 512 MB | \$0.0000166667 per GB-second | 0.02 (1,000 GB-s) | 1.67 (100,000 GB-s) |
| REST API requests | \$3.50 per million | 0.01 | 0.07 |
| Streamed bytes beyond 6 MB per response | \$0.008 per GiB | 0.00 | 0.00 |
| CloudWatch Logs ingestion | \$0.50 per GB | 0.01 (0.01 GB) | 0.05 (0.1 GB) |
| ECR storage | \$0.10 per GB-month | 0.05 | 0.05 |
| **Total** | | **0.08** | **1.84** |
| **Total with Lambda's always-free allowance** (1 million requests and 400,000 GB-seconds a month) | | **0.06** | **0.17** |

- **Idle:** \$0.05 a month, the image in ECR. Lambda and API Gateway cost nothing without traffic. Log storage after the 30-day retention is cents.
- **Ceiling:** \$10 a month. Scenario B uses 18% of it, before the free allowance.
- **Streams:** the function is billed for the whole stream, including the time a client has already disconnected. A 60 s streamed answer at 512 MB costs \$0.0005. A 15-minute run costs \$0.0075. Chat answers are a few KB, so streamed bytes cost \$0.00.
- **What would move the cost:** duration dominates. Scenario B at 30 s per request would be \$5.17. Arm64 would cut duration by 20%. Bedrock tokens are separate and tracked per request (section 24).
- **Rounding:** each line is rounded to the cent, and the totals add the unrounded values. For example, Lambda requests cost \$0.0004 in A and \$0.004 in B, and A's REST requests and logs cost \$0.007 and \$0.005.

## Long requests

| Limit | Value | What happens at it |
| --- | --- | --- |
| REST buffered response | 29 s | The caller gets `504`. The function keeps running and is billed. Retries need an idempotency key (09.11) |
| REST streamed response | 15 min, and 5 min without data | The stream closes. The function keeps running until its timeout |
| Lambda function timeout | 15 min at most | The invocation ends with an error. The code must check its remaining time |
| Run deadline (section 16) | 30 s | The run stops and abstains or streams what is validated |

| Case | Kind | Pattern |
| --- | --- | --- |
| An agent run that chains model and tool calls (phase 08) | Interactive | A deadline under the chain limit. When the run will take longer, stream progress events |
| A slow tool or downstream API that needs retries | Interactive | A timeout on each call, retries only while the deadline allows, a circuit breaker, and an abstention when time runs out (12.01 to 12.03, 06.07) |
| A chat answer streamed to the customer whose total time passes 30 s | Interactive | Stream progress, with a comment line well inside every 5 minutes. A financial figure is sent only after it is validated |
| Work that may pass 15 minutes, such as ingestion (phase 05), evaluations (phase 13), or an index migration (07.09) | Background | Return a job or run identifier at once, then poll. Workers take the work from a queue in batches under 15 minutes |

**The limit of the whole chain:** a customer's request passes banking-api's entry point first, then the platform's, and the shorter limit wins. For streaming from end to end, banking-api's entry point must also stream (01B.07). The platform's buffered deadline must stay below banking-api's limit.

## Concurrency

- **One request per execution environment.** A standard Lambda environment serves one request at a time. Concurrent requests start more environments, each with its own cold start of about 1 to 3 s (01.13 measures it).
- **A stream holds its environment** for its whole duration. With the account limit of 10, at most 10 requests or streams run at once across the whole account.
- **Shared with banking-api:** when banking-api also runs on Lambda (01B.07), each chat request uses one environment in each function, so about 5 concurrent chats fit.
- **Rate cap:** REST stage throttling caps the request rate before Lambda. Requests above the account limit get `429` from Lambda, which API Gateway returns as an error.

## Network

No VPC. The function reaches Bedrock, S3, SQS, and STS through their public endpoints, over TLS with SigV4, through its execution role.

Security criteria that make the design without a VPC acceptable:

1. HTTPS only.
2. Only IAM-signed requests reach the API.
3. The compute has no open inbound port.
4. AWS is reached only through roles with least privilege. There are no access keys.
5. The entry point caps the request rate.
6. No secrets and no real data.
7. Nothing sensitive is exposed until authentication arrives in phase 02.
8. Logs have a set retention.

Conditions that would force a VPC later:

- A database that cannot be reached safely over a public endpoint. Without a VPC, only an engine reachable over HTTPS with IAM fits, such as the Aurora Data API or Aurora DSQL, or a public instance with TLS. That increment decides.
- A service that is reachable only privately.
- A compliance rule that forbids any internet path.
- Real data, which is out of scope today.

## Out of scope

| Item | Reconsider when |
| --- | --- |
| Many requests per execution environment. A standard Lambda environment serves one request at a time | Steady traffic keeps an instance busy, or concurrency limits block growth even after a raise |
| Provisioned concurrency and SnapStart, to remove cold starts | 01.13 measures a cold start that breaks the targets in section 22 |
| WebSocket API | A feature needs messages from the client during a run |
| Custom domain and mutual TLS | A consumer outside AWS needs a stable name or certificates |
| Token authentication for callers outside AWS | A consumer without AWS credentials appears |
| Validation of the customer's token | Phase 02 |
| AWS WAF | The API is exposed to unsigned traffic |
| VPC | One of the conditions in the network section appears |
| Arm64 | An increment measures that the image runs the same on Arm |

## Decision

Accepted by the product owner on 2026-12-11, with a ceiling of \$10 a month. A forecast or a bill above the ceiling reopens this decision before more is spent.

## Consequences

- 01.12 adds LWA 1.1.0 to the Dockerfile, pinned by digest, and builds the image for a private ECR repository. The image keeps running locally and in Compose.
- 01.13 creates the function, the REST API with `AWS_IAM` and `STREAM`, the throttling, and a log retention of 30 days, and proves streaming with a signed request.
- The SDK signs with SigV4, and its streaming client reads server-sent events.
- Concurrency is the first limit to hit. Raising it is free, and is a precondition for load tests (16.01) and for banking-api on Lambda (01B.07).
- A customer token, from phase 02, travels in its own header next to the signature.
- Budget alerts (FIN-01) come before 01.12 creates the first paid resource.
- What happens when the free plan ends, on 2027-06-11, is a separate decision.

## Sources

Checked on 2026-12-11.

- AWS Price List API, `us-east-2`: `AWSLambda` (requests, duration, `Lambda-Streaming-Response-Processed-Bytes`), `AmazonApiGateway`, `AmazonCloudWatch`, `AmazonECR`
- Lambda pricing and the always-free allowance: https://aws.amazon.com/lambda/pricing/
- API Gateway pricing: https://aws.amazon.com/api-gateway/pricing/
- Lambda Web Adapter 1.1.0, released 2026-09-18, settings and FastAPI streaming: https://github.com/awslabs/aws-lambda-web-adapter and https://aws.github.io/aws-lambda-web-adapter/examples/fastapi.html
- REST streaming, 15 min with a 5 min idle limit: https://docs.aws.amazon.com/apigateway/latest/developerguide/response-transfer-mode.html
- Lambda response streaming: https://docs.aws.amazon.com/lambda/latest/dg/configuration-response-streaming.html
- REST API IAM authorization: https://docs.aws.amazon.com/apigateway/latest/developerguide/permissions.html
