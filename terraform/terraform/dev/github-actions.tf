variable "github_oidc_role" {
  description = "GitHub repository and immutable IDs used for OIDC trust."
  type = object({
    repository = optional(string)
    repository_ids = optional(object({
      owner      = string
      repository = string
    }))
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.github_oidc_role.repository == null || can(regex("^[A-Za-z0-9-]+(@[0-9]+)?/[A-Za-z0-9_.-]+(@[0-9]+)?$", var.github_oidc_role.repository))
    error_message = "Set the exact owner/repo or owner@ID/repo@ID from the GitHub OIDC subject."
  }

  validation {
    condition = var.github_oidc_role.repository_ids == null ? true : (
      can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$", var.github_oidc_role.repository)) &&
      can(regex("^[0-9]+$", var.github_oidc_role.repository_ids.owner)) &&
      can(regex("^[0-9]+$", var.github_oidc_role.repository_ids.repository))
    )
    error_message = "Provide numeric GitHub IDs with an owner/repo value that contains no IDs."
  }
}

locals {
  github_deploy_enabled = local.release_enabled && var.github_oidc_role.repository != null
  github_oidc_host      = "token.actions.githubusercontent.com"
  github_provider_arn   = "${local.arn_prefix}:iam::${local.aws_account}:oidc-provider/${local.github_oidc_host}"
  github_release_ref    = var.common.environment == "production" ? "refs/heads/main" : "refs/heads/${var.common.environment}"
  aws_account           = data.aws_caller_identity.current.account_id
  arn_prefix            = "arn:${data.aws_partition.current.partition}"

  github_repository_parts = var.github_oidc_role.repository != null ? split("/", var.github_oidc_role.repository) : []
  github_oidc_repositories = concat(var.github_oidc_role.repository[*], var.github_oidc_role.repository_ids == null ? [] : [
    "${local.github_repository_parts[0]}@${var.github_oidc_role.repository_ids.owner}/${local.github_repository_parts[1]}@${var.github_oidc_role.repository_ids.repository}"
  ])
}

module "github_publish" {
  source = "../modules/github-oidc-role"
  count  = local.github_deploy_enabled ? 1 : 0

  github_oidc_role = {
    name                 = "${local.tag_prefix}-github-publish"
    provider_arn         = local.github_provider_arn
    subjects             = [for repo in local.github_oidc_repositories : "repo:${repo}:environment:publish-${var.common.environment}"]
    repository_ids       = var.github_oidc_role.repository_ids
    git_ref              = local.github_release_ref
    permissions_boundary = local.workload_boundary_arn

    tags = {
      Name     = "${local.tag_prefix}-iam-${var.common.region_code}-github-publish"
      Category = "security"
    }
  }
}

moved {
  from = aws_iam_role.github_publish[0]
  to   = module.github_publish[0].aws_iam_role.this
}

module "github_deploy" {
  source = "../modules/github-oidc-role"
  count  = local.github_deploy_enabled ? 1 : 0

  github_oidc_role = {
    name                 = "${local.tag_prefix}-github-deploy"
    provider_arn         = local.github_provider_arn
    subjects             = [for repo in local.github_oidc_repositories : "repo:${repo}:environment:${var.common.environment}"]
    repository_ids       = var.github_oidc_role.repository_ids
    git_ref              = local.github_release_ref
    max_session_duration = 7200
    permissions_boundary = local.workload_boundary_arn

    tags = {
      Name     = "${local.tag_prefix}-iam-${var.common.region_code}-github-deploy"
      Category = "security"
    }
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
        Resource = "${local.arn_prefix}:ssm:${var.common.aws_region}::document/AWS-RunShellScript"
      },
      {
        Effect   = "Allow"
        Action   = "ssm:GetCommandInvocation"
        Resource = "*"
      },
      {
        # The runner owns the value. Dev and staging manage the parameter lifecycle in Terraform.
        Effect   = "Allow"
        Action   = ["ssm:GetParameter", "ssm:PutParameter"]
        Resource = "${local.arn_prefix}:ssm:${var.common.aws_region}:${local.aws_account}:parameter${local.deployment_history_name}"
      },
      {
        Effect   = "Allow"
        Action   = ["ecr:DescribeRepositories", "ecr:DescribeImages"]
        Resource = values(module.ecr.repository_arns)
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
          Resource = "${local.arn_prefix}:ec2:${var.common.aws_region}:${local.aws_account}:instance/*"
          Condition = {
            StringEquals = {
              "ssm:resourceTag/Environment"        = var.common.environment
              "ssm:resourceTag/Name"               = local.ec2_name
              "ssm:resourceTag/${local.fleet_tag}" = local.fleet_name
            }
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
          Resource = "${local.arn_prefix}:rds:${var.common.aws_region}:${local.aws_account}:db:${local.db_identifier}"
        },
        {
          Effect   = "Allow"
          Action   = ["elasticloadbalancing:DeregisterTargets", "elasticloadbalancing:RegisterTargets"]
          Resource = module.alb.target_group_arn
        }
        ] : statement if local.rolling], [for instance in module.ec2 : {
        Effect   = "Allow"
        Action   = "ssm:SendCommand"
        Resource = "${local.arn_prefix}:ec2:${var.common.aws_region}:${local.aws_account}:instance/${instance.instance_id}"
    }])
  })
}

output "github_deploy_role_arn" {
  description = "AWS_DEPLOY_ROLE_ARN for this GitHub Environment."
  value       = one(module.github_deploy[*].arn)
}
