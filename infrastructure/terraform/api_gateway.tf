locals {
  platform_api_stage_name = "prod"
}

data "aws_iam_role" "platform_engineer" {
  name = "AccountFullAccessRole"
}

# Deny only: with AWS_IAM, an Allow for any principal would admit signed callers from every AWS account.
data "aws_iam_policy_document" "platform_api_callers" {
  statement {
    sid       = "DenyAllButAllowedCallers"
    effect    = "Deny"
    actions   = ["execute-api:Invoke"]
    resources = ["${aws_api_gateway_rest_api.platform.execution_arn}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "ArnNotEquals"
      variable = "aws:PrincipalArn"
      values   = [data.aws_iam_role.platform_engineer.arn, aws_iam_role.github_actions.arn]
    }
  }
}

resource "aws_api_gateway_rest_api" "platform" {
  name        = "corporate-ai-platform-api"
  description = "HTTPS entry point of the corporate AI platform API. Every method requires a SigV4 signature."

  endpoint_configuration {
    types = ["REGIONAL"]
  }
}

resource "aws_api_gateway_rest_api_policy" "platform" {
  rest_api_id = aws_api_gateway_rest_api.platform.id
  policy      = data.aws_iam_policy_document.platform_api_callers.json
}

resource "aws_api_gateway_resource" "proxy" {
  rest_api_id = aws_api_gateway_rest_api.platform.id
  parent_id   = aws_api_gateway_rest_api.platform.root_resource_id
  path_part   = "{proxy+}"
}

resource "aws_api_gateway_method" "root" {
  rest_api_id   = aws_api_gateway_rest_api.platform.id
  resource_id   = aws_api_gateway_rest_api.platform.root_resource_id
  http_method   = "ANY"
  authorization = "AWS_IAM"
}

resource "aws_api_gateway_method" "proxy" {
  rest_api_id   = aws_api_gateway_rest_api.platform.id
  resource_id   = aws_api_gateway_resource.proxy.id
  http_method   = "ANY"
  authorization = "AWS_IAM"
}

# STREAM needs the response-streaming invoke URI, and lets a streamed answer pass the 29-second buffered limit.
resource "aws_api_gateway_integration" "root" {
  rest_api_id             = aws_api_gateway_rest_api.platform.id
  resource_id             = aws_api_gateway_rest_api.platform.root_resource_id
  http_method             = aws_api_gateway_method.root.http_method
  type                    = "AWS_PROXY"
  integration_http_method = "POST"
  uri                     = aws_lambda_function.platform_api.response_streaming_invoke_arn
  response_transfer_mode  = "STREAM"
}

resource "aws_api_gateway_integration" "proxy" {
  rest_api_id             = aws_api_gateway_rest_api.platform.id
  resource_id             = aws_api_gateway_resource.proxy.id
  http_method             = aws_api_gateway_method.proxy.http_method
  type                    = "AWS_PROXY"
  integration_http_method = "POST"
  uri                     = aws_lambda_function.platform_api.response_streaming_invoke_arn
  response_transfer_mode  = "STREAM"
}

resource "aws_api_gateway_deployment" "platform" {
  rest_api_id = aws_api_gateway_rest_api.platform.id

  # Only configured fields: AWS fills in other integration fields after creation, which would redeploy on every plan.
  triggers = {
    redeployment = sha1(jsonencode({
      policy       = data.aws_iam_policy_document.platform_api_callers.json
      resource     = aws_api_gateway_resource.proxy.id
      methods      = [for m in [aws_api_gateway_method.root, aws_api_gateway_method.proxy] : [m.id, m.authorization]]
      integrations = [for i in [aws_api_gateway_integration.root, aws_api_gateway_integration.proxy] : [i.id, i.uri, i.response_transfer_mode]]
    }))
  }

  lifecycle {
    create_before_destroy = true
  }

  # A resource policy takes effect only in a deployment made after it.
  depends_on = [aws_api_gateway_rest_api_policy.platform]
}

resource "aws_api_gateway_stage" "prod" {
  rest_api_id   = aws_api_gateway_rest_api.platform.id
  deployment_id = aws_api_gateway_deployment.platform.id
  stage_name    = local.platform_api_stage_name
}

# Half of the account's Lambda concurrency limit of 10, so a burst is refused before it reaches Lambda.
resource "aws_api_gateway_method_settings" "prod" {
  rest_api_id = aws_api_gateway_rest_api.platform.id
  stage_name  = aws_api_gateway_stage.prod.stage_name
  method_path = "*/*"

  settings {
    throttling_rate_limit  = 5
    throttling_burst_limit = 5
    metrics_enabled        = false
    logging_level          = "OFF"
  }
}

resource "aws_lambda_permission" "platform_api_gateway" {
  statement_id  = "AllowPlatformApiGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.platform_api.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.platform.execution_arn}/${local.platform_api_stage_name}/*/*"
}

# The API Gateway console's Test tab invokes through this stage name.
resource "aws_lambda_permission" "platform_api_gateway_console_test" {
  statement_id  = "AllowPlatformApiGatewayConsoleTest"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.platform_api.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.platform.execution_arn}/test-invoke-stage/*/*"
}
