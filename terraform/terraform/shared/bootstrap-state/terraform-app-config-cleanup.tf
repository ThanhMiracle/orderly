# Removing AWSPREVIOUS also requires the workload state to be writable.
resource "aws_iam_role_policy" "terraform_app_config_cleanup" {
  for_each = local.ci_cleanup_targets
  name     = "terraform-app-config-cleanup"
  role     = module.terraform_ci[each.key].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "secretsmanager:UpdateSecretVersionStage"
      Resource = local.ci_app_config_arns[each.key]
      Condition = {
        StringEquals = { "secretsmanager:VersionStage" = "AWSPREVIOUS" }
      }
    }]
  })
}
