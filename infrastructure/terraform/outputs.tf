output "github_actions_role_arn" {
  description = "ARN of the role the CI workflow assumes; stored as the AWS_ROLE_ARN repository secret."
  value       = aws_iam_role.github_actions.arn
}
