# Create the CI identities outside the states they are allowed to change.
variable "terraform_ci" {
  description = "GitHub repository, plan environments, and optional permissions for apply."
  type = object({
    repository                     = string
    owner_id                       = string
    repository_id                  = string
    plan_workloads                 = optional(map(string), {})
    policy_arns                    = optional(map(string), {})
    app_config_cleanup_targets     = optional(set(string), [])
    workload_role_creation_targets = optional(set(string), [])
    dev_apply_enabled              = optional(bool, false)
    apply_environment              = optional(string)
  })
  default = null

  validation {
    condition = var.terraform_ci == null ? true : var.terraform_ci.apply_environment == null ? true : (
      !var.terraform_ci.dev_apply_enabled &&
      length(var.terraform_ci.plan_workloads) == 1 &&
      contains(keys(var.terraform_ci.plan_workloads), var.terraform_ci.apply_environment)
    )
    error_message = "Use one matching plan workload for apply_environment and omit the legacy dev_apply_enabled flag."
  }

  validation {
    condition = var.terraform_ci == null ? true : (
      can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$", var.terraform_ci.repository)) &&
      can(regex("^[0-9]+$", var.terraform_ci.owner_id)) &&
      can(regex("^[0-9]+$", var.terraform_ci.repository_id)) &&
      alltrue([for target in keys(var.terraform_ci.policy_arns) : contains(["dev", "staging", "production", "shared"], target)]) &&
      alltrue([for target, prefix in var.terraform_ci.plan_workloads :
        contains(["dev", "staging", "production"], target) && can(regex("^[a-z0-9]+(-[a-z0-9]+)*-${target}$", prefix))
      ]) &&
      (!var.terraform_ci.dev_apply_enabled || contains(keys(var.terraform_ci.plan_workloads), "dev")) &&
      length(setsubtract(
        setunion(var.terraform_ci.app_config_cleanup_targets, var.terraform_ci.workload_role_creation_targets),
        toset(keys(var.terraform_ci.plan_workloads))
      )) == 0
    )
    error_message = "Provide a GitHub owner/repo, numeric IDs and valid workload prefixes. Apply, app-config cleanup, and role creation targets must exist in plan_workloads."
  }
}

locals {
  ci_policies       = var.terraform_ci == null ? tomap({}) : var.terraform_ci.policy_arns
  ci_plan_workloads = var.terraform_ci == null ? tomap({}) : var.terraform_ci.plan_workloads
  ci_targets        = setunion(toset(keys(local.ci_policies)), toset(keys(local.ci_plan_workloads)))
  ci_arn_prefix     = "arn:${data.aws_partition.current.partition}"
  ci_account        = data.aws_caller_identity.current.account_id

  ci_cleanup_targets       = var.terraform_ci == null ? toset([]) : var.terraform_ci.app_config_cleanup_targets
  ci_apply_environment     = var.terraform_ci == null ? "dev" : coalesce(var.terraform_ci.apply_environment, "dev")
  ci_apply_enabled         = var.terraform_ci == null ? false : var.terraform_ci.dev_apply_enabled || var.terraform_ci.apply_environment != null
  ci_apply_targets         = local.ci_apply_enabled ? toset([local.ci_apply_environment]) : toset([])
  ci_role_creation_targets = var.terraform_ci == null ? toset([]) : setsubtract(var.terraform_ci.workload_role_creation_targets, local.ci_apply_targets)
  ci_state_writers         = setunion(toset(keys(local.ci_policies)), local.ci_cleanup_targets, local.ci_role_creation_targets, local.ci_apply_targets)

  ci_repositories = var.terraform_ci == null ? [] : [
    var.terraform_ci.repository,
    format("%s@%s/%s@%s", split("/", var.terraform_ci.repository)[0], var.terraform_ci.owner_id,
    split("/", var.terraform_ci.repository)[1], var.terraform_ci.repository_id)
  ]
}

data "aws_partition" "current" {}

module "terraform_ci" {
  source   = "../../modules/github-oidc-role"
  for_each = local.ci_targets

  github_oidc_role = {
    name         = local.ci_role_names[each.key]
    provider_arn = aws_iam_openid_connect_provider.github.arn
    subjects     = [for repo in local.ci_repositories : "repo:${repo}:environment:terraform-${each.key}"]
    repository_ids = {
      owner      = var.terraform_ci.owner_id
      repository = var.terraform_ci.repository_id
    }
    git_ref              = contains(["production", "shared"], each.key) ? "refs/heads/main" : "refs/heads/${each.key}"
    max_session_duration = 7200
    tags = {
      Name        = "${var.common.prefix}-${var.common.project}-${each.key}-iam-${var.common.region_code}-github-terraform"
      Environment = each.key
      Category    = "security"
    }
  }
}

resource "aws_iam_role_policy_attachment" "terraform_ci" {
  for_each = local.ci_policies

  role       = module.terraform_ci[each.key].name
  policy_arn = each.value
}

resource "aws_iam_role_policy" "terraform_state" {
  for_each = local.ci_targets

  name = "terraform-state"
  role = module.terraform_ci[each.key].name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "s3:ListBucket"
        Resource = aws_s3_bucket.state.arn
      },
      {
        Effect   = "Allow"
        Action   = contains(local.ci_state_writers, each.key) ? ["s3:GetObject", "s3:PutObject"] : ["s3:GetObject"]
        Resource = "${aws_s3_bucket.state.arn}/${each.key}/terraform.tfstate"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${aws_s3_bucket.state.arn}/${each.key}/terraform.tfstate.tflock"
      }
    ]
  })
}

output "terraform_ci_role_arns" {
  description = "AWS_TERRAFORM_ROLE_ARN for each terraform-<target> apply environment."
  value       = { for target, role in module.terraform_ci : "terraform-${target}" => role.arn }
}

output "terraform_ci_github_variables" {
  description = "GitHub Environment variables for the Terraform apply job."
  value = { for target, role in module.terraform_ci : "terraform-${target}" => {
    AWS_REGION             = var.common.aws_region
    TF_STATE_BUCKET        = aws_s3_bucket.state.bucket
    AWS_TERRAFORM_ROLE_ARN = role.arn
  } }
}

output "terraform_plan_github_variables" {
  description = "GitHub Environment variables for the Terraform plan job."
  value = { for target, role in module.terraform_ci_plan : "terraform-plan-${target}" => {
    AWS_REGION             = var.common.aws_region
    TF_STATE_BUCKET        = aws_s3_bucket.state.bucket
    AWS_TERRAFORM_ROLE_ARN = role.arn
  } }
}
