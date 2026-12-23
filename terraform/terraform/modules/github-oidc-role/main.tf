terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 6.0.0"
    }
  }
}

resource "aws_iam_role" "this" {
  name                 = var.github_oidc_role.name
  max_session_duration = var.github_oidc_role.max_session_duration
  permissions_boundary = var.github_oidc_role.permissions_boundary
  tags                 = var.github_oidc_role.tags

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = var.github_oidc_role.provider_arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = merge({
          "${var.github_oidc_role.issuer_host}:aud" = var.github_oidc_role.audience
          "${var.github_oidc_role.issuer_host}:sub" = var.github_oidc_role.subjects
          }, var.github_oidc_role.repository_ids == null ? {} : {
          "${var.github_oidc_role.issuer_host}:repository_owner_id" = var.github_oidc_role.repository_ids.owner
          "${var.github_oidc_role.issuer_host}:repository_id"       = var.github_oidc_role.repository_ids.repository
          }, var.github_oidc_role.git_ref == null ? {} : {
          "${var.github_oidc_role.issuer_host}:ref" = var.github_oidc_role.git_ref
        })
      }
    }]
  })
}
