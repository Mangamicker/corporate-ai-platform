locals {
  platform_api_function_name = "corporate-ai-platform-api"
  platform_api_function_arn  = "arn:aws:lambda:${var.aws_region}:${data.aws_caller_identity.current.account_id}:function:${local.platform_api_function_name}"
}

data "aws_caller_identity" "current" {}

data "aws_ecr_image" "platform" {
  repository_name = aws_ecr_repository.platform.name
  most_recent     = true
}

resource "aws_cloudwatch_log_group" "platform_api" {
  name              = "/aws/lambda/${local.platform_api_function_name}"
  retention_in_days = 30
}

data "aws_iam_policy_document" "platform_api_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "platform_api" {
  name               = "corporate-ai-platform-api-lambda"
  description        = "Execution role of the corporate-ai-platform-api Lambda function."
  assume_role_policy = data.aws_iam_policy_document.platform_api_trust.json
}

data "aws_iam_policy_document" "platform_api_logs" {
  statement {
    sid       = "WriteOwnLogs"
    effect    = "Allow"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.platform_api.arn}:log-stream:*"]
  }
}

resource "aws_iam_role_policy" "platform_api_logs" {
  name   = "write-own-logs"
  role   = aws_iam_role.platform_api.id
  policy = data.aws_iam_policy_document.platform_api_logs.json
}

# The Lambda service pulls the image, so the function's role needs no registry access.
data "aws_iam_policy_document" "platform_repository" {
  statement {
    sid     = "LambdaPullsPlatformApiImage"
    effect  = "Allow"
    actions = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = [local.platform_api_function_arn, "${local.platform_api_function_arn}:*"]
    }
  }
}

resource "aws_ecr_repository_policy" "platform" {
  repository = aws_ecr_repository.platform.name
  policy     = data.aws_iam_policy_document.platform_repository.json
}

resource "aws_lambda_function" "platform_api" {
  function_name = local.platform_api_function_name
  description   = "Corporate AI platform API: FastAPI behind Lambda Web Adapter."
  role          = aws_iam_role.platform_api.arn
  package_type  = "Image"
  # Used only when Terraform creates the function; afterwards the deploy job in CI sets the image.
  image_uri     = "${aws_ecr_repository.platform.repository_url}@${data.aws_ecr_image.platform.image_digest}"
  architectures = ["x86_64"]
  memory_size   = 512
  # The 30-second run deadline plus 5 seconds to close the response.
  timeout = 35
  publish = false

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.platform_api.name
  }

  lifecycle {
    ignore_changes = [image_uri]
  }

  depends_on = [
    aws_iam_role_policy.platform_api_logs,
    aws_ecr_repository_policy.platform,
  ]
}
