variable "github_deploy_repository" {
  description = "GitHub owner/repo from the OIDC subject, including @IDs when enabled. Null disables deployment."
  type        = string
  default     = null

  validation {
    condition     = var.github_deploy_repository == null || can(regex("^[A-Za-z0-9-]+(@[0-9]+)?/[A-Za-z0-9_.-]+(@[0-9]+)?$", var.github_deploy_repository))
    error_message = "Set the exact owner/repo or owner@ID/repo@ID from the GitHub OIDC subject."
  }
}

variable "github_deploy_repository_ids" {
  description = "GitHub owner and repository IDs. With an owner/repo name, allow both subject formats and require the matching IDs."
  type = object({
    owner      = string
    repository = string
  })
  default = null

  validation {
    condition = var.github_deploy_repository_ids == null ? true : (
      can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$", var.github_deploy_repository)) &&
      can(regex("^[0-9]+$", var.github_deploy_repository_ids.owner)) &&
      can(regex("^[0-9]+$", var.github_deploy_repository_ids.repository))
    )
    error_message = "Provide numeric GitHub IDs with an owner/repo value that contains no IDs."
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

  github_repository_parts = local.github_deploy_enabled ? split("/", var.github_deploy_repository) : []
  github_oidc_repositories = concat(var.github_deploy_repository[*], var.github_deploy_repository_ids == null ? [] : [
    "${local.github_repository_parts[0]}@${var.github_deploy_repository_ids.owner}/${local.github_repository_parts[1]}@${var.github_deploy_repository_ids.repository}"
  ])
}

resource "aws_iam_openid_connect_provider" "github" {
  count = local.github_deploy_enabled && !local.rolling && var.create_github_oidc_provider ? 1 : 0

  url            = "https://${local.github_oidc_host}"
  client_id_list = ["sts.amazonaws.com"]

  tags = {
    Name     = "${local.tag_prefix}-oidc-${var.region_code}-github"
    Category = "security"
  }
}

module "github_deploy" {
  source = "../modules/github-oidc-role"
  count  = local.github_deploy_enabled ? 1 : 0

  name                 = "${local.tag_prefix}-github-deploy"
  provider_arn         = local.github_provider_arn
  subjects             = [for repo in local.github_oidc_repositories : "repo:${repo}:environment:${var.environment}"]
  repository_ids       = var.github_deploy_repository_ids
  git_ref              = "refs/heads/dev"
  max_session_duration = 7200

  tags = {
    Name     = "${local.tag_prefix}-iam-${var.region_code}-github-deploy"
    Category = "security"
  }

}

moved {
  from = aws_iam_role.github_deploy[0]
  to   = module.github_deploy[0].aws_iam_role.this
}

resource "aws_iam_role_policy" "github_deploy" {
  count = local.github_deploy_enabled ? 1 : 0
  role  = module.github_deploy[0].name
  name  = "deploy-orderly-release"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Effect   = "Allow"
        Action   = "ssm:SendCommand"
        Resource = "${local.arn_prefix}:ssm:${var.aws_region}::document/AWS-RunShellScript"
      },
      {
        Effect   = "Allow"
        Action   = "ssm:GetCommandInvocation"
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = "s3:ListBucket"
        Resource = local.release_arn
      },
      {
        Effect = "Allow"
        Action = "s3:GetObject"
        Resource = concat([
          "${local.release_arn}/builds/*",
          "${local.release_arn}/${var.environment}/*"
        ], var.environment == "production" ? ["${local.release_arn}/staging/stable.json"] : [])
      },
      {
        Effect = "Allow"
        Action = "s3:PutObject"
        Resource = [
          "${local.release_arn}/${var.environment}/runs/*",
          "${local.release_arn}/${var.environment}/stable.json",
          "${local.release_arn}/${var.environment}/inflight.json"
        ]
      },
      {
        Effect   = "Allow"
        Action   = "s3:DeleteObject"
        Resource = "${local.release_arn}/${var.environment}/inflight.json"
      },
      {
        Effect   = "Allow"
        Action   = "secretsmanager:DescribeSecret"
        Resource = module.app_config_secret.secret_arn
      },
      {
        Effect   = "Allow"
        Action   = "sns:Publish"
        Resource = module.delivery_alerts[0].arn
      }
      ], [for statement in [
        {
          Effect   = "Allow"
          Action   = "ssm:SendCommand"
          Resource = "${local.arn_prefix}:ec2:${var.aws_region}:${local.aws_account}:instance/*"
          Condition = {
            StringEquals = { "ssm:resourceTag/${local.fleet_tag}" = local.fleet_name }
          }
        },
        {
          Effect = "Allow"
          Action = [
            "autoscaling:DescribeAutoScalingGroups",
            "cloudwatch:DescribeAlarms",
            "elasticloadbalancing:DescribeTargetHealth"
          ]
          Resource = "*"
        },
        {
          Effect   = "Allow"
          Action   = "rds:DescribeDBInstances"
          Resource = "${local.arn_prefix}:rds:${var.aws_region}:${local.aws_account}:db:${local.db_identifier}"
        },
        {
          Effect   = "Allow"
          Action   = ["elasticloadbalancing:DeregisterTargets", "elasticloadbalancing:RegisterTargets"]
          Resource = module.alb.target_group_arn
        }
        ] : statement if local.rolling], [for instance in module.ec2 : {
        Effect   = "Allow"
        Action   = "ssm:SendCommand"
        Resource = "${local.arn_prefix}:ec2:${var.aws_region}:${local.aws_account}:instance/${instance.instance_id}"
    }])
  })
}

output "github_deploy_role_arn" {
  description = "AWS_DEPLOY_ROLE_ARN for this GitHub Environment."
  value       = one(module.github_deploy[*].arn)
}

locals {
  github_provider_arn = local.github_deploy_enabled && !local.rolling && var.create_github_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : "${local.arn_prefix}:iam::${local.aws_account}:oidc-provider/${local.github_oidc_host}"
}

module "github_publish" {
  source = "../modules/github-oidc-role"
  count  = local.publish_enabled ? 1 : 0

  name           = "${local.tag_prefix}-github-publish"
  provider_arn   = local.github_provider_arn
  subjects       = [for repo in local.github_oidc_repositories : "repo:${repo}:environment:publish"]
  repository_ids = var.github_deploy_repository_ids
  git_ref        = "refs/heads/dev"

  tags = {
    Name     = "${local.tag_prefix}-iam-${var.region_code}-github-publish"
    Category = "security"
  }
}

moved {
  from = aws_iam_role.github_publish[0]
  to   = module.github_publish[0].aws_iam_role.this
}

resource "aws_iam_role_policy" "github_publish_release" {
  count = local.publish_enabled ? 1 : 0
  name  = "write-release-manifest"
  role  = module.github_publish[0].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "s3:PutObject"
      Resource = "${local.release_arn}/builds/*"
    }]
  })
}
