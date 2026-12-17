# Create the CI identities outside the states they are allowed to change.
variable "terraform_ci" {
  description = "Existing GitHub OIDC provider, repository and customer-managed infrastructure policy per enabled target."
  type = object({
    provider_arn  = string
    repository    = string
    owner_id      = string
    repository_id = string
    policy_arns   = map(string)
  })
  default = null

  validation {
    condition = var.terraform_ci == null ? true : (
      can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$", var.terraform_ci.repository)) &&
      can(regex("^[0-9]+$", var.terraform_ci.owner_id)) &&
      can(regex("^[0-9]+$", var.terraform_ci.repository_id)) &&
      alltrue([for target in keys(var.terraform_ci.policy_arns) : contains(["dev", "staging", "production", "shared"], target)])
    )
    error_message = "Provide a GitHub owner/repo, numeric IDs and a policy per enabled Terraform environment."
  }
}

locals {
  ci_policies = var.terraform_ci == null ? {} : var.terraform_ci.policy_arns
  ci_repositories = var.terraform_ci == null ? [] : [
    var.terraform_ci.repository,
    format("%s@%s/%s@%s", split("/", var.terraform_ci.repository)[0], var.terraform_ci.owner_id,
    split("/", var.terraform_ci.repository)[1], var.terraform_ci.repository_id)
  ]
  ci_state_keys = {
    dev        = "dev/terraform.tfstate"
    staging    = "environments/staging/dev/terraform.tfstate"
    production = "environments/production/dev/terraform.tfstate"
    shared     = "shared/terraform.tfstate"
  }
}

module "terraform_ci" {
  source   = "../../modules/github-oidc-role"
  for_each = local.ci_policies

  name         = "${var.prefix}-${var.project}-${each.key}-github-terraform"
  provider_arn = var.terraform_ci.provider_arn
  subjects     = [for repo in local.ci_repositories : "repo:${repo}:environment:terraform-${each.key}"]
  repository_ids = {
    owner      = var.terraform_ci.owner_id
    repository = var.terraform_ci.repository_id
  }
  git_ref              = "refs/heads/dev"
  max_session_duration = 7200
  tags = {
    Name        = "${var.prefix}-${var.project}-${each.key}-iam-${var.region_code}-github-terraform"
    Environment = each.key
    Category    = "security"
  }
}

resource "aws_iam_role_policy_attachment" "terraform_ci" {
  for_each = local.ci_policies

  role       = module.terraform_ci[each.key].name
  policy_arn = each.value
}

resource "aws_iam_role_policy" "terraform_state" {
  for_each = local.ci_policies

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
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "${aws_s3_bucket.state.arn}/${local.ci_state_keys[each.key]}"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${aws_s3_bucket.state.arn}/${local.ci_state_keys[each.key]}.tflock"
      }
    ]
  })
}

output "terraform_ci_role_arns" {
  description = "AWS_TERRAFORM_ROLE_ARN for each enabled GitHub Environment."
  value       = { for target, role in module.terraform_ci : "terraform-${target}" => role.arn }
}
