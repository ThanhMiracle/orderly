terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 6.0.0"
    }
  }
}

resource "aws_iam_role" "this" {
  name                 = var.name
  max_session_duration = var.max_session_duration
  tags                 = var.tags

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = var.provider_arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = merge({
          "${var.issuer_host}:aud" = var.audience
          "${var.issuer_host}:sub" = var.subjects
          }, var.repository_ids == null ? {} : {
          "${var.issuer_host}:repository_owner_id" = var.repository_ids.owner
          "${var.issuer_host}:repository_id"       = var.repository_ids.repository
          }, var.git_ref == null ? {} : {
          "${var.issuer_host}:ref" = var.git_ref
        })
      }
    }]
  })
}
