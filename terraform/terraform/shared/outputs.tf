output "budget_name" {
  description = "Name of the account-wide monthly budget."
  value       = aws_budgets_budget.monthly.name
}

output "budget_amount_usd" {
  description = "Configured monthly budget in USD."
  value       = var.budget_amount_usd
}

output "github_oidc_provider_arn" {
  description = "GitHub OIDC provider ARN for deployment and Terraform roles in this account."
  value       = aws_iam_openid_connect_provider.github.arn
}
