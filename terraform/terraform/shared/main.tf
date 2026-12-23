# The budget is account-wide, not limited to the dev VPC or one region.
resource "aws_budgets_budget" "monthly" {
  name         = "${var.common.prefix}-${var.common.project}-${var.common.environment}-budget-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.budget.amount_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = var.budget.actual_thresholds

    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = var.budget.alert_emails
    }
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = var.budget.alert_emails
  }

  tags = merge(local.common_tags, {
    Name     = "${var.common.prefix}-${var.common.project}-${var.common.environment}-budget-${var.common.region_code}-monthly"
    Category = "cost-management"
  })
}
