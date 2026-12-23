resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  tags = {
    Name     = "${var.common.prefix}-${var.common.project}-${var.common.environment}-oidc-${var.common.region_code}-github"
    Category = "security"
  }

  # This registration is shared by every GitHub trust policy in this account.
  lifecycle {
    prevent_destroy = false
  }
}

output "github_oidc_provider_arn" {
  description = "GitHub OIDC provider ARN for deployment and Terraform roles in this account."
  value       = aws_iam_openid_connect_provider.github.arn
}
