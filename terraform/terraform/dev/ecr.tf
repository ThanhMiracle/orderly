variable "enable_ecr" {
  description = "Create private repositories and allow the GitHub deploy role to publish images."
  type        = bool
  default     = false
  nullable    = false
}

variable "force_delete" {
  description = "Allow deletion of ECR repositories containing images."
  type        = bool
  default     = false
  nullable    = false
}

locals {
  ecr_prefix = "${var.prefix}-${var.project}-${var.environment}"
  ecr_roles = var.enable_ecr ? merge(
    { ec2 = aws_iam_role.ec2.name },
    local.github_deploy_enabled ? { github = aws_iam_role.github_deploy[0].name } : {}
  ) : {}
}

module "ecr" {
  source = "../modules/ecr"

  force_delete = var.environment == "dev"

  repository_names = var.enable_ecr ? {
    backend = "${local.ecr_prefix}-backend"
    web     = "${local.ecr_prefix}-web"
  } : {}

  tags = {
    Name     = "${local.tag_prefix}-ecr-${var.region_code}"
    Category = "container"
  }

  role_access = {
    for key, role in local.ecr_roles : key => {
      role_name   = role
      policy_name = "orderly-ecr-${key}"
      allow_push  = key == "github"
    }
  }
}

moved {
  from = aws_ecr_repository.app
  to   = module.ecr.aws_ecr_repository.this
}

moved {
  from = aws_iam_role_policy.app_images
  to   = module.ecr.aws_iam_role_policy.this
}

output "ecr_repository_name_prefix" {
  description = "Shared name prefix for the backend and web repositories, available even when ECR is disabled."
  value       = local.ecr_prefix
}

output "ecr_repository_prefix" {
  description = "GitHub Actions repository variable ECR_REPOSITORY_PREFIX."
  value       = var.enable_ecr ? trimsuffix(module.ecr.repository_urls["backend"], "-backend") : null
}
