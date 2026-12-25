variable "bootstrap_target" {
  type    = string
  default = null

  validation {
    condition = var.bootstrap_target == null ? true : (
      contains(["dev", "staging", "production"], var.bootstrap_target) &&
      local.ci_targets == toset([var.bootstrap_target]) &&
      local.ci_apply_targets == toset([var.bootstrap_target])
    )
    error_message = "The selected bootstrap must manage exactly its own Terraform CI role and apply policies."
  }
}

# The bootstrap script supplies the inventory from the selected AWS account.
# Import only exact matches, keeping recovery and creation in the same reviewed plan.
variable "bootstrap_inventory" {
  type = object({
    buckets   = set(string)
    providers = set(string)
    roles     = set(string)
    policies  = set(string)
  })
  default = null

  validation {
    condition     = var.bootstrap_inventory == null || var.bootstrap_account_id != null
    error_message = "The bootstrap script must supply the AWS account ID when importing existing resources."
  }
}

locals {
  github_provider_id = "${local.ci_arn_prefix}:iam::${local.ci_account}:oidc-provider/token.actions.githubusercontent.com"
  ci_role_names      = { for target in local.ci_targets : target => "${var.common.prefix}-${var.common.project}-${target}-github-terraform" }

  apply_policy_arns = {
    for category in keys(local.ci_dev_apply_policies) :
    category => "${local.ci_dev_iam}:policy/${local.ci_dev_prefix}-terraform-apply-${category}"
  }
}

import {
  for_each = var.bootstrap_inventory == null ? toset([]) : setintersection(var.bootstrap_inventory.buckets, toset([local.bucket_name]))
  to       = aws_s3_bucket.state
  id       = each.value
}

import {
  for_each = var.bootstrap_inventory == null ? toset([]) : setintersection(var.bootstrap_inventory.providers, toset([local.github_provider_id]))
  to       = aws_iam_openid_connect_provider.github
  id       = each.value
}

import {
  for_each = var.bootstrap_inventory == null ? {} : {
    for target, name in local.ci_role_names : target => name if contains(var.bootstrap_inventory.roles, name)
  }
  to = module.terraform_ci[each.key].aws_iam_role.this
  id = each.value
}

import {
  for_each = var.bootstrap_inventory == null ? {} : {
    for target, name in local.ci_role_names : target => "${name}-plan" if contains(var.bootstrap_inventory.roles, "${name}-plan")
  }
  to = module.terraform_ci_plan[each.key].aws_iam_role.this
  id = each.value
}

import {
  for_each = var.bootstrap_inventory == null ? {} : {
    for category, arn in local.apply_policy_arns : category => arn if contains(var.bootstrap_inventory.policies, arn)
  }
  to = aws_iam_policy.terraform_dev_apply[each.key]
  id = each.value
}

import {
  for_each = var.bootstrap_inventory == null ? {} : {
    for target in local.ci_apply_targets : target => local.ci_dev_boundary if contains(var.bootstrap_inventory.policies, local.ci_dev_boundary)
  }
  to = aws_iam_policy.terraform_dev_workload_boundary[each.key]
  id = each.value
}
