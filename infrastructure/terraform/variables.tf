variable "aws_region" {
  description = "AWS region for the platform's resources."
  type        = string
  default     = "us-east-2"
}

variable "budget_alert_emails" {
  description = "Addresses that receive the account budget alerts. Set in the local, untracked alerts.auto.tfvars."
  type        = set(string)
  sensitive   = true

  validation {
    condition     = length(var.budget_alert_emails) >= 1 && length(var.budget_alert_emails) <= 10
    error_message = "Give between 1 and 10 addresses."
  }

  validation {
    condition     = alltrue([for address in var.budget_alert_emails : can(regex("^[^@\\s]+@[^@\\s]+$", address))])
    error_message = "Every entry must be an email address."
  }
}
