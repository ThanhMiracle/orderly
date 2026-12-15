variable "github_deploy_repository" {
  description = "GitHub owner/repo from the OIDC subject, including @IDs when enabled. Null disables deployment."
  type        = string
  default     = null

  validation {
    condition     = var.github_deploy_repository == null || can(regex("^[A-Za-z0-9-]+(@[0-9]+)?/[A-Za-z0-9_.-]+(@[0-9]+)?$", var.github_deploy_repository))
    error_message = "Set the exact owner/repo or owner@ID/repo@ID from the GitHub OIDC subject."
  }
}

variable "create_github_oidc_provider" {
  description = "Set false to reuse the GitHub OIDC provider already registered in this AWS account."
  type        = bool
  default     = true
}

locals {
  github_deploy_enabled = var.github_deploy_repository != null
  github_oidc_host      = "token.actions.githubusercontent.com"
  aws_account           = data.aws_caller_identity.current.account_id
  arn_prefix            = "arn:${data.aws_partition.current.partition}"
}

resource "aws_iam_openid_connect_provider" "github" {
  count = local.github_deploy_enabled && var.create_github_oidc_provider ? 1 : 0

  url            = "https://${local.github_oidc_host}"
  client_id_list = ["sts.amazonaws.com"]

  tags = {
    Name     = "${local.tag_prefix}-oidc-${var.region_code}-github"
    Category = "security"
  }
}

resource "aws_iam_role" "github_deploy" {
  count = local.github_deploy_enabled ? 1 : 0
  name  = "${var.prefix}-${var.project}-${var.environment}-github-deploy"

  tags = {
    Name     = "${local.tag_prefix}-iam-${var.region_code}-github-deploy"
    Category = "security"
  }

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Federated = var.create_github_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : "${local.arn_prefix}:iam::${local.aws_account}:oidc-provider/${local.github_oidc_host}"
      }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${local.github_oidc_host}:aud" = "sts.amazonaws.com"
          "${local.github_oidc_host}:sub" = "repo:${var.github_deploy_repository}:ref:refs/heads/dev"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "github_deploy" {
  count = local.github_deploy_enabled ? 1 : 0
  role  = aws_iam_role.github_deploy[0].name
  name  = "publish-orderly-release"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = "ssm:SendCommand"
        Resource = [
          "${local.arn_prefix}:ssm:${var.aws_region}::document/AWS-RunShellScript",
          "${local.arn_prefix}:ec2:${var.aws_region}:${local.aws_account}:instance/${module.ec2.instance_id}"
        ]
      },
      {
        Effect   = "Allow"
        Action   = "ssm:GetCommandInvocation"
        Resource = "*"
      }
    ]
  })
}

output "github_deploy_role_arn" {
  description = "GitHub Actions repository variable AWS_DEPLOY_ROLE_ARN."
  value       = one(aws_iam_role.github_deploy[*].arn)
}
