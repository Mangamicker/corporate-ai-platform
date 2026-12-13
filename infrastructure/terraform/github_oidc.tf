resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "github_actions_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    # Immutable subject format: owner and repository IDs follow each name.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:Mangamicker@102830288/corporate-ai-platform@1488714497:ref:refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "github_actions" {
  name                 = "corporate-ai-platform-github-actions"
  description          = "Assumed by the corporate-ai-platform CI workflow on pushes to main."
  assume_role_policy   = data.aws_iam_policy_document.github_actions_trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "github_actions_publish" {
  # GetAuthorizationToken accepts no resource other than "*".
  statement {
    sid       = "SignInToRegistry"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid    = "PushToPlatformRepository"
    effect = "Allow"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
      "ecr:BatchGetImage",
      "ecr:DescribeImages",
    ]
    resources = [aws_ecr_repository.platform.arn]
  }
}

resource "aws_iam_role_policy" "github_actions_publish" {
  name   = "publish-platform-image"
  role   = aws_iam_role.github_actions.id
  policy = data.aws_iam_policy_document.github_actions_publish.json
}

data "aws_iam_policy_document" "github_actions_deploy" {
  statement {
    sid       = "UpdatePlatformApiImage"
    effect    = "Allow"
    actions   = ["lambda:UpdateFunctionCode", "lambda:GetFunctionConfiguration"]
    resources = [local.platform_api_function_arn]
  }

  # The identity that sets a function's image must be able to read it, even when the repository policy lets Lambda pull.
  statement {
    sid       = "ReadPlatformImageForLambda"
    effect    = "Allow"
    actions   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
    resources = [aws_ecr_repository.platform.arn]
  }
}

resource "aws_iam_role_policy" "github_actions_deploy" {
  name   = "deploy-platform-api"
  role   = aws_iam_role.github_actions.id
  policy = data.aws_iam_policy_document.github_actions_deploy.json
}

data "aws_iam_policy_document" "github_actions_smoke" {
  statement {
    sid       = "CallPlatformApi"
    effect    = "Allow"
    actions   = ["execute-api:Invoke"]
    resources = ["${aws_api_gateway_rest_api.platform.execution_arn}/${local.platform_api_stage_name}/*/*"]
  }
}

resource "aws_iam_role_policy" "github_actions_smoke" {
  name   = "call-platform-api"
  role   = aws_iam_role.github_actions.id
  policy = data.aws_iam_policy_document.github_actions_smoke.json
}
