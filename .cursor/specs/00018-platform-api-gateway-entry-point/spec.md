# Reach the platform API over HTTPS with signed requests

## Outcome

PROD has one Regional API Gateway REST API, `corporate-ai-platform-api`, on the address AWS assigns, with one stage, `prod`. It sends every path and method (`ANY /` and `ANY /{proxy+}`) to the function `corporate-ai-platform-api` through a Lambda proxy integration in `STREAM` mode. Every method requires `AWS_IAM`, so only SigV4-signed requests get through, and the API's resource policy refuses every principal except the platform engineer's `AccountFullAccessRole` session, whatever its own IAM policies allow. The stage sets a rate target of 5 requests per second with a burst of 5. AWS applies it on a best-effort basis, so the ceiling that holds is the account's Lambda concurrency limit of 10. Two Lambda permissions let only this API invoke the function: from its `prod` stage, and from the console's Test tab on its methods. A health request signed with the engineer's session returns `200` and `{"status":"ok"}`; an unsigned request gets `403` from API Gateway and never reaches the function. The Bruno collection has a `Cloud` environment that signs with the engineer's session, and passes against the cloud as it does locally.

## Out of scope

- Deploying on merge (01.14), pipeline smoke tests and the pipeline role's `execute-api:Invoke` (01.15), rollback (01.16)
- banking-api's role and its access (01B.07, 02.08); customer sign-in and the customer token (phase 02)
- An endpoint that actually streams, and the integration and function timeouts it needs (phases 06 to 08)
- Deleting the account's unused `PowerUserAccess` roles, which this project did not create
- A custom domain, AWS WAF, API keys, usage plans, caching, API Gateway access or execution logs, X-Ray
- Any change to `src/`, `tests/`, the Dockerfile, `compose.yaml`, `ci.yml`, the function, its role, the pipeline role, the registry, the state store, or the budget

## Reference

- User story: `AI-00018` (`user-stories/AI-00018-signed-callers-reach-the-platform-api-over-https.md`)
- Roadmap increment 01.13, Early PROD deployment ("Cloud health → 200"). `BANKING_AI_PLATFORM_SPEC_v2.md` section 16 (30 s deadline)
- [ADR 0001](../../../docs/adr/0001-platform-compute-and-networking.md): REST API, Regional, AWS-assigned URL, `AWS_IAM` on every method, transfer mode `STREAM`, stage throttling, no VPC, \$10 ceiling. The function: `.cursor/specs/00017-platform-api-lambda-function/spec.md`
- Checked while writing this spec, on 2026-12-11:
  - [Response transfer mode](https://docs.aws.amazon.com/apigateway/latest/developerguide/response-transfer-mode.html): `STREAM` works for `AWS_PROXY`, streams up to 15 minutes with a 5-minute idle limit on Regional endpoints, and exceeds the 29 s limit without a quota request. No caching, content encoding, or VTL response mapping
  - [Lambda proxy streaming](https://docs.aws.amazon.com/apigateway/latest/developerguide/response-transfer-mode-lambda.html): the URI is `arn:aws:apigateway:<region>:lambda:path/2021-11-15/functions/<function ARN>/response-streaming-invocations`, and the function must send a JSON prelude, 8 null bytes, then the body, which is what LWA sends (spec 00017). A wrong format gives `500`
  - [Resource policy with IAM authentication](https://docs.aws.amazon.com/apigateway/latest/developerguide/apigateway-authorization-flow.html): for a caller in the same account, either its IAM policy or the resource policy must allow, and an explicit deny in either wins. So a deny-only resource policy limits callers without allowing anyone new
  - [InvokeWithResponseStream](https://docs.aws.amazon.com/lambda/latest/api/API_InvokeWithResponseStream.html) needs `lambda:InvokeFunction`. [PutIntegration](https://docs.aws.amazon.com/apigateway/latest/api/API_PutIntegration.html): `timeoutInMillis` defaults to 29,000
  - The pinned AWS provider 6.75.0, from its local schema: `aws_api_gateway_integration.response_transfer_mode`, `aws_lambda_function.response_streaming_invoke_arn`, and the stage-wide `throttling_rate_limit` and `throttling_burst_limit` in `aws_api_gateway_method_settings`
  - Bruno CLI 4.4.0 (`src/runner/awsv4auth-helper.js`, `interpolate-vars.js`, `@usebruno/common` 0.28.0): it signs only when the access key and the secret resolve to non-empty strings, and leaves an unresolved `{{...}}` as literal text. Its `fromIni` supports `aws login` profiles, but only on the Mac, not in the CLI's container
  - [OpenCollection v1.0.0 schema](https://schema.opencollection.com/opencollection/v1.0.0.json): `AuthAwsV4` (`accessKeyId`, `secretAccessKey`, `sessionToken`, `service`, `region`, `profileName`) at the collection's `request.auth`, and `inherit` on a request's `http.auth`
  - curl 8.7.1 on the Mac has `--aws-sigv4` and `--variable` (8.3 and later), so keys come from the environment and never appear on a command line. AWS CLI 2.43.5 has `aws configure export-credentials`

## Contract

| File | Holds |
| --- | --- |
| `infrastructure/terraform/api_gateway.tf` (new) | `locals`: `platform_api_stage_name = "prod"`. `data.aws_iam_role.platform_engineer`: `AccountFullAccessRole`, by name. `data.aws_iam_policy_document.platform_api_callers`: one statement, `DenyAllButAllowedCallers`: `Deny`, any principal, `execute-api:Invoke` on the API's execution ARN + `/*`, when `aws:PrincipalArn` is `ArnNotEquals` the engineer role's ARN. No `Allow` statement. `aws_api_gateway_rest_api.platform`: `corporate-ai-platform-api`, `endpoint_configuration` `REGIONAL`, default endpoint on. `aws_api_gateway_rest_api_policy.platform`: that document. It is a separate resource because AWS stores the full ARN, and the API cannot name its own ARN inline; the `execute-api:/*` shorthand shows a change on every plan. `aws_api_gateway_resource.proxy`: `{proxy+}` under the root. `aws_api_gateway_method.root` and `.proxy`: `ANY`, `authorization = "AWS_IAM"`, no API key. `aws_api_gateway_integration.root` and `.proxy`: `AWS_PROXY`, `integration_http_method = "POST"`, `uri = aws_lambda_function.platform_api.response_streaming_invoke_arn`, `response_transfer_mode = "STREAM"`, default timeout. `aws_api_gateway_deployment.platform`: `triggers` on a hash of the fields this file sets (the resource's ID, each method's ID and authorization, each integration's ID, URI, and transfer mode) and the policy document, `create_before_destroy`, `depends_on` the resource policy. Hashing whole objects redeploys on every plan, because AWS fills in other integration fields after creation, and hashing the policy as AWS returns it fails the apply with "inconsistent final plan". `aws_api_gateway_stage.prod`: no access logs, cache, or X-Ray. `aws_api_gateway_method_settings.prod`: `method_path = "*/*"`, `throttling_rate_limit = 5`, `throttling_burst_limit = 5`, `metrics_enabled = false`, `logging_level = "OFF"`. `aws_lambda_permission.platform_api_gateway`: `AllowPlatformApiGatewayInvoke`, `lambda:InvokeFunction`, principal `apigateway.amazonaws.com`, `source_arn` = the API's execution ARN + `/prod/*/*`. `aws_lambda_permission.platform_api_gateway_console_test`: `AllowPlatformApiGatewayConsoleTest`, the same, with `/test-invoke-stage/*/*`, the stage name API Gateway uses for the console's Test tab |
| `infrastructure/terraform/outputs.tf` | `platform_api_url`: the stage's `invoke_url`, `https://<API ID>.execute-api.us-east-2.amazonaws.com/prod`. It holds no account ID |
| `collections/bruno/opencollection.yml` | `request.auth`: `type: awsv4`, `accessKeyId: "{{awsAccessKeyId}}"`, `secretAccessKey: "{{awsSecretAccessKey}}"`, `sessionToken: "{{awsSessionToken}}"`, `service: execute-api`, `region: us-east-2`, no `profileName` |
| The six request files | `http.auth: inherit` |
| `collections/bruno/environments/local.yml` | `awsAccessKeyId`, `awsSecretAccessKey`, and `awsSessionToken`, empty, so Local requests go unsigned, locally and in CI |
| `collections/bruno/environments/cloud.yml` (new) | `Cloud`: `baseUrl` = `platform_api_url` after the apply, and the three variables = `{{process.env.AWS_ACCESS_KEY_ID}}`, `{{process.env.AWS_SECRET_ACCESS_KEY}}`, `{{process.env.AWS_SESSION_TOKEN}}` |

Signed request from the command line, in a subshell so the exported keys end with it:

```bash
( eval "$(aws configure export-credentials --profile aws-tech-learn --format env)"
  curl -s --aws-sigv4 "aws:amz:us-east-2:execute-api" \
    --variable %AWS_ACCESS_KEY_ID --variable %AWS_SECRET_ACCESS_KEY --variable %AWS_SESSION_TOKEN \
    --expand-user '{{AWS_ACCESS_KEY_ID}}:{{AWS_SECRET_ACCESS_KEY}}' \
    --expand-header 'x-amz-security-token: {{AWS_SESSION_TOKEN}}' \
    "$(terraform -chdir=infrastructure/terraform output -raw platform_api_url)/health" )
```

The Bruno CLI runs the same way, passing the three variables by name to its container (`-e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_SESSION_TOKEN`) with `--env cloud`. The desktop app gets them by starting `/Applications/Bruno.app/Contents/MacOS/Bruno` from such a subshell.

## Cost

About \$0.01 a month at ADR 0001's scenario A (2,000 REST requests at \$3.50 per million is \$0.007) and \$0.07 at scenario B, plus no streamed-bytes charge, since every response is far under 6 MB. \$0.00 while idle. This spec's checks send about 200 requests, under \$0.001, and the function's extra invocations stay inside Lambda's free allowance. With the registry (\$0.05) and the function (\$0.02), the platform stays near \$0.08 a month, far inside the \$10 ceiling, so `limit_amount` stays at 10. The resource policy costs nothing. You approved this cost on 2026-12-11.

## Security

- HTTPS only: the AWS-assigned address serves TLS only. Every method is `AWS_IAM`; none is `NONE`, and there is no API key or authorizer
- The resource policy denies every principal but `AccountFullAccessRole`. Without it, four unused roles with `PowerUserAccess`, assumable only by the Lambda and Amplify services, could call the API. It has no `Allow`: with IAM authentication, an `Allow` for any principal would let in signed callers from every AWS account. Other accounts stay refused, because neither policy allows them
- The pipeline role and the function's role have no `execute-api:Invoke`, and the resource policy denies them too
- Unsigned or badly signed requests get `403` from API Gateway and never invoke the function. The Lambda permissions accept only this API's `prod` stage and its console tests, and the function still has no function URL
- The console's Test tab skips the signature check and the rate cap, like a direct `aws lambda invoke`. Only a principal of this account allowed `apigateway:POST` on the API can use it, which today is only `AccountFullAccessRole`
- No secret is created or stored: callers sign with short-lived session keys, exported only inside one command's subshell, passed to a container by name, and never written to a file, a command line, or output
- The address holds the API ID and the region, not the account ID, so it goes into Git: `cloud.yml`, `AGENTS.md`, and the README. The proxy event carries the account ID and the caller's ARN to the function, and the app does not log them. A `403` for a signed but denied caller names the caller's ARN, which holds the account ID: never copy one into this spec or a summary

## Rollout and rollback

Apply from the Mac: the plan adds the REST API, the proxy resource, two methods, two integrations, the deployment, the stage, the method settings, the resource policy, and the two Lambda permissions (12 resources), plus the output, and changes nothing else. To remove the entry point, `terraform apply -destroy -target=aws_api_gateway_rest_api.platform`, which also destroys everything that depends on it, including both permissions, then delete `api_gateway.tf`, the output, and `cloud.yml` in a commit. Spec 00017's "Remove the deployment" now also destroys the integrations, because they use the function's ARN, so its documented command adds the REST API target. A re-created API gets a new ID and a new address: update `cloud.yml`, `AGENTS.md`, and the README in the same commit. The function, registry, state bucket, and budget stay.

## Business rules

- Every path and method reaches the app: a route added later needs no change here. Unknown paths get FastAPI's `404`, sent only for signed requests
- A new caller is added in the increment that adds it, in two places: its ARN in the resource policy's `ArnNotEquals` list, and `execute-api:Invoke` on this API in its own role. The pipeline comes in 01.15, banking-api in 01B.07. A caller from another account needs its own decision
- Never add an `Allow` for any principal to the resource policy
- Both integrations stream. The integration keeps the default 29 s timeout and the function its 35 s: every route answers in milliseconds. The first streaming endpoint sets the timeouts it needs in its own spec. Never switch to `BUFFERED` without a new decision
- The stage throttle of 5 per second with a burst of 5 stays configured as a target, but AWS applies stage limits on a best-effort basis, and in this spec's tests it refused nothing. The ceiling that holds is the account's Lambda concurrency limit of 10: a request beyond it gets `500` from API Gateway and never reaches the app. Today only the engineer can get past the resource policy, so that ceiling bounds both load and cost. A later increment that needs a real cap, such as banking-api on Lambda (01B.07) or load tests (16.01), revisits it
- The region `us-east-2` is now also written in the collection's auth and the command-line steps; the region rule in `AGENTS.md` lists them
- Stop and report if the simulator or the apply is denied, if a signed request gets `500` from the stream format, or if a principal other than `AccountFullAccessRole` can invoke the API. Never widen an IAM policy or the resource policy without approval

## Acceptance checks

- Before applying, `aws iam simulate-principal-policy` for `AccountFullAccessRole` with `aws:RequestedRegion=us-east-2` allows `apigateway:GET`, `POST`, `PUT`, `PATCH`, and `DELETE` on `arn:aws:apigateway:us-east-2::/restapis` and `/restapis/*`, `lambda:AddPermission`, `RemovePermission`, and `GetPolicy` on the function, and `execute-api:Invoke` on `arn:aws:execute-api:us-east-2:<account>:*/prod/*/*`. The results go in this spec
- The offline Terraform checks pass. The plans add exactly the 12 resources and the output. After apply, the plan reports `No changes`
- Signed with the engineer's session: `GET /health` returns `200` and `{"status":"ok"}`, the same body as the local check. `POST /v1/rag/retrieve` returns `501` and `{"detail":"Retrieval is not implemented yet."}`, and with `top_k` 0, `422` naming `top_k`. `GET /no-such-path` returns FastAPI's `404`
- Unsigned `GET /health`, `GET /`, `POST /v1/rag/retrieve`, and `GET /no-such-path`, and a health request signed with made-up keys, all get `403` from API Gateway. The function's logs show no `START` in that window
- The simulator for every role in the account outside `/aws-service-role/`, on `execute-api:Invoke` for this API, with the API's resource policy: only `AccountFullAccessRole` is allowed; every other role, including the four `PowerUserAccess` roles, the pipeline role, and the function's role, is denied. `get-rest-api` shows only `DenyAllButAllowedCallers`. A signed health request still returns `200` after the policy is added
- `get-resources --embed methods` lists only `/` and `/{proxy+}`, each with only `ANY`, `AWS_IAM`, and no API key. Both `get-integration` calls show `AWS_PROXY`, `STREAM`, and a URI ending in `/response-streaming-invocations`. `get-stage` shows 5 and 5 under `*/*`. `aws lambda get-policy` holds only `AllowPlatformApiGatewayInvoke` and `AllowPlatformApiGatewayConsoleTest`, with their source ARNs; `get-function-url-config` still returns `ResourceNotFoundException`
- In the API Gateway console, the Test tab on `ANY /{proxy+}` with method `GET` and path `health` returns `200` and `{"status":"ok"}`. If the console cannot test a `STREAM` integration, record what it returned and report it
- Rate cap, amended after the first run with your approval: 30 parallel signed health requests (`curl --parallel` with `?n=[1-30]`), then 60 at about 10 a second with at most 4 in flight. Record the statuses, the function's `START` lines, and the Lambda and API Gateway metrics. Every request refused, by the stage or by Lambda, must not reach the app
- Bruno CLI with `--env cloud` and the session ends with `6 (6 Passed)` and `12/12`. With the core profile, `--env local` still ends with `12/12`. Every collection file validates against the OpenCollection schema, and none holds a key, token, or account ID
- Searching the function's logs for the account ID finds nothing. No changed file contains it. The README and `AGENTS.md` steps for curl, the Bruno CLI, the desktop app, and the removal work as written
- A destroy plan with `-target=aws_api_gateway_rest_api.platform` lists only the 12 resources. After the commit, the push run passes all four jobs
- Results on 2026-12-11, before the commit:
  - Simulator for `AccountFullAccessRole`, `us-east-2`: allowed, also by the organization: `apigateway:GET`, `POST`, `PUT`, `PATCH`, `DELETE` on `/restapis` and `/restapis/*`; `lambda:AddPermission`, `RemovePermission`, `GetPolicy` on the function; `execute-api:Invoke` on `*/prod/*/*`
  - Format and validate pass. The first plan added 11 resources and the output; the resource policy, added after your decision, added the 12th. Two fixes during the apply: the deployment's hash now covers only configured fields, and the policy is a separate resource with the full ARN. Two plans in a row then reported `No changes`
  - Address: `https://yiibzq3c9i.execute-api.us-east-2.amazonaws.com/prod`. Signed: `GET /health` `200` `{"status":"ok"}` (2.3 s on the first, cold request); `POST /v1/rag/retrieve` `501` `{"detail":"Retrieval is not implemented yet."}`; with `top_k` 0, `422` with `loc` `["body","top_k"]`; `GET /no-such-path` and `GET /` FastAPI's `404`
  - Unsigned `GET /health`, `GET /`, `POST /v1/rag/retrieve`, `GET /no-such-path`: `403` `{"message":"Missing Authentication Token"}`. Made-up keys: `403` `The security token included in the request is invalid.` `START` lines in that window: 0
  - Callers before the resource policy: `AccountFullAccessRole`, `PowerUserRole`, `PowerUser-lambda-1`, `AmplifyGen3Execution-frontend-preview-8732`, and `AmplifyGen3Execution-frontend-production-1b90` allowed. The last four, with `PowerUserAccess`, were created on 2026-12-11 between 01:33 and 01:55 UTC, outside this project, and only the Lambda and Amplify services can assume them; the account has no other function and no Amplify app. You chose the resource policy. With it, and `aws:PrincipalArn` passed to the simulator, only `AccountFullAccessRole` is `allowed`; the other 11 roles, including the pipeline's and the function's, get `explicitDeny`. Signed requests still return `200` and `501`, so `aws:PrincipalArn` matches the role's ARN with its `/managed/` path
  - `get-resources`: `/` and `/{proxy+}`, each only `ANY`, `AWS_IAM`, no API key. Both integrations: `AWS_PROXY`, `STREAM`, 29,000 ms, URI ending in `/response-streaming-invocations`. Stage `*/*`: rate 5, burst 5, metrics and logging off, no access logs, tracing, or cache. Function policy: only `AllowPlatformApiGatewayConsoleTest` (`yiibzq3c9i/test-invoke-stage/*/*`) and `AllowPlatformApiGatewayInvoke` (`yiibzq3c9i/prod/*/*`). `get-function-url-config`: `ResourceNotFoundException`
  - Console test, through `aws apigateway test-invoke-method` on `/{proxy+}`, `GET /health`, the call the console's Test tab makes: `200`, `{"status":"ok"}`, 1,652 ms, through `STREAM`
  - Rate cap: 30 at once got 12 `200` and 18 `500`, no `429`; then 10 more at once all got `200`. Metrics: API Gateway counted 40 requests, 0 `4XX`, 18 `5XX`; Lambda 22 invocations, 18 `Throttles`, peak concurrency 10. `START` lines: 22, equal to the `200`s. 60 one at a time took 12 s (5 a second, the target itself), all `200`. 60 with 4 in flight took 5 s (about 12 a second), all `200`, 60 `START` lines. So the stage throttle refused nothing; Lambda's limit of 10 refused the excess before the app ran. You chose to keep the target, record it, and amend this check
  - Bruno CLI 4.4.0, `--env cloud` with the session: `6 (6 Passed)`, `12/12`, first request 2,345 ms. `--env local` with the core profile: `6 (6 Passed)`, `12/12`, each request preceded by `Required Auth Fields are not present`, so unsigned. All nine collection files validate against the OpenCollection v1.0.0 schema. The exported keys expire with the session's current credentials, about 15 minutes after they are issued
  - The function's logs for the last 2 hours and every file in the repository: no account ID. Ruff, Pyright, and the 17 tests pass. The README's signed and unsigned curl commands work as written. The desktop app steps are for you to check: they need the app's window
  - Destroy plans: with `-target=aws_api_gateway_rest_api.platform`, 12 resources; with the updated "Remove the deployment" targets, 17

## Files

- `infrastructure/terraform/api_gateway.tf`: new. `infrastructure/terraform/outputs.tf`: `platform_api_url`
- `collections/bruno/opencollection.yml`, the six request files, `environments/local.yml`; `environments/cloud.yml`: new
- `AGENTS.md`: folders, a "PROD entry point" section (address, signed curl, Bruno cloud run, allowed callers, how to add one, removal), the Cloud run in the Bruno section, rules for the entry point and the region list, the updated removal command, and this spec in the tree
- `README.md`: the same steps, for a reader new to SigV4
- Workspace: `PROGRESS.md`, 01.13 to `COMPLETED` when this spec is

## Approach

1. Spec 00017 is `AUDITED`. You approve the Cost section.
2. Run the simulator and record it. Stop if anything is denied.
3. Write the Terraform, run the offline checks, plan, and apply.
4. Run the signed, unsigned, rate cap, caller, and configuration checks. Record the results here.
5. Change the collection with the output address, validate it, and run it against Cloud and Local.
6. Run the destroy plan, update `AGENTS.md` and `README.md`, and leave the changes unstaged on `main` for your audit. After the commit, check that the push run passes.
