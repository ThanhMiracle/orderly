variable "enable_ecr" {
  description = "Create private repositories and allow the GitHub deploy role to publish images."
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

resource "aws_ecr_repository" "app" {
  for_each = var.enable_ecr ? toset(["backend", "web"]) : toset([])

  name                 = "${local.ecr_prefix}-${each.key}"
  image_tag_mutability = "IMMUTABLE"
}

resource "aws_iam_role_policy" "app_images" {
  for_each = local.ecr_roles

  role = each.value
  name = "orderly-ecr-${each.key}"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = concat(
          ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"],
          each.key == "github" ? [
            "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage"
          ] : []
        )
        Resource = [for repository in aws_ecr_repository.app : repository.arn]
      }
    ]
  })
}

output "ecr_repository_prefix" {
  description = "GitHub Actions repository variable ECR_REPOSITORY_PREFIX."
  value       = var.enable_ecr ? trimsuffix(aws_ecr_repository.app["backend"].repository_url, "-backend") : null
}
