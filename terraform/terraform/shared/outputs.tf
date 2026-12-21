output "budget_name" {
  description = "Name of the account-wide monthly budget."
  value       = aws_budgets_budget.monthly.name
}

output "budget_amount_usd" {
  description = "Configured monthly budget in USD."
  value       = var.budget_amount_usd
}
