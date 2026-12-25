locals {
  deployment_history_name = "/orderly/${local.tag_prefix}/deployments"
}

resource "aws_ssm_parameter" "deployment_history" {
  count = contains(["dev", "staging"], var.common.environment) ? 1 : 0

  name  = local.deployment_history_name
  type  = "String"
  tier  = "Standard"
  value = jsonencode({ stable = null, previous = null })

  lifecycle {
    # Deploy Orderly owns the value after the parameter is created.
    ignore_changes = [value]
  }
}
