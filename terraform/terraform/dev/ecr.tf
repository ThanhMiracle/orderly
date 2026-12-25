variable "ecr" {
  description = "Private container repository settings."
  type = object({
    force_delete = optional(bool, false)
  })
  default  = {}
  nullable = false
}

module "ecr" {
  source = "../modules/ecr"

  ecr = {
    force_delete = var.ecr.force_delete
    repository_names = local.release_enabled ? {
      backend = "${local.tag_prefix}-backend"
      web     = "${local.tag_prefix}-web"
    } : {}

    role_access = local.github_deploy_enabled ? {
      github = {
        role_name   = module.github_publish[0].name
        policy_name = "orderly-ecr-github"
        allow_push  = true
      }
    } : {}

    tags = {
      Name     = "${local.tag_prefix}-ecr-${var.common.region_code}"
      Category = "container"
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

moved {
  from = module.ecr.aws_iam_role_policy.this["ec2"]
  to   = aws_iam_role_policy.ec2_shared_images[0]
}
