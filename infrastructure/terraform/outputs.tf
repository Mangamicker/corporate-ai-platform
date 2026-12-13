output "github_actions_role_arn" {
  description = "ARN of the role the CI workflow assumes; stored as the AWS_ROLE_ARN repository secret."
  value       = aws_iam_role.github_actions.arn
}

output "platform_api_url" {
  description = "HTTPS address of the platform API's prod stage; requests must be SigV4-signed."
  value       = aws_api_gateway_stage.prod.invoke_url
}
