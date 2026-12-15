resource "aws_budgets_budget" "account_monthly" {
  name        = "account-monthly-cost"
  budget_type = "COST"
  time_unit   = "MONTHLY"
  # Sum of the approved monthly ceilings: ADR 0001 ($10) and corporate-ai-sdk ADR 0001 ($1). Raise it with each new approval.
  limit_amount = "11"
  limit_unit   = "USD"
  metrics      = ["UnblendedCost"]

  # Free plan credits would otherwise hide the spend.
  filter_expression {
    not {
      dimensions {
        key    = "RECORD_TYPE"
        values = ["Credit", "Refund"]
      }
    }
  }

  notification {
    notification_type          = "ACTUAL"
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = var.budget_alert_emails
  }

  notification {
    notification_type          = "ACTUAL"
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = var.budget_alert_emails
  }

  notification {
    notification_type          = "FORECASTED"
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = var.budget_alert_emails
  }

  lifecycle {
    prevent_destroy = true
  }
}
