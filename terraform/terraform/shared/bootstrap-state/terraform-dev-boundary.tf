resource "aws_iam_policy" "terraform_dev_workload_boundary" {
  for_each = local.ci_apply_targets

  name        = "${local.ci_dev_prefix}-workload-boundary"
  description = "Maximum runtime, image publishing, and application delivery permissions for Orderly ${each.key} roles."

  lifecycle {
    ignore_changes = [description]
  }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Sid    = "SsmAgentAndStatus"
        Effect = "Allow"
        Action = [
          "ssm:DescribeAssociation", "ssm:GetDeployablePatchSnapshotForInstance", "ssm:GetDocument",
          "ssm:DescribeDocument", "ssm:GetManifest", "ssm:ListAssociations",
          "ssm:ListInstanceAssociations", "ssm:PutComplianceItems", "ssm:PutConfigurePackageResult",
          "ssm:PutInventory", "ssm:UpdateAssociationStatus", "ssm:UpdateInstanceAssociationStatus",
          "ssm:UpdateInstanceInformation", "ssmmessages:*", "ec2messages:*",
          "ssm:GetCommandInvocation", "logs:DescribeLogGroups",
        ]
        Resource  = "*"
        Condition = local.ci_dev_region
      },
      {
        Sid      = "Repositories"
        Effect   = "Allow"
        Action   = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:DescribeRepositories", "ecr:DescribeImages", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage"]
        Resource = local.ci_dev_repositories
      },
      {
        Sid       = "RegistryLogin"
        Effect    = "Allow"
        Action    = "ecr:GetAuthorizationToken"
        Resource  = "*"
        Condition = local.ci_dev_region
      },
      {
        Effect   = "Allow"
        Action   = "s3:ListBucket"
        Resource = local.ci_dev_bucket
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "${local.ci_dev_bucket}/*"
      },
      {
        Sid      = "ProtectBootstrapObjects"
        Effect   = "Deny"
        Action   = "s3:PutObject"
        Resource = "${local.ci_dev_bucket}/bootstrap/docker/*"
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:DescribeLogStreams", "logs:PutLogEvents"]
        Resource = "${local.ci_dev_logs}:*"
      },
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:DescribeSecret", "secretsmanager:GetSecretValue"]
        Resource = local.ci_dev_secret_arns
      },
      {
        Effect   = "Allow"
        Action   = "kms:Decrypt"
        Resource = "${local.ci_dev_kms}:key/*"
        Condition = {
          StringEquals = { "kms:ViaService" = "secretsmanager.${var.common.aws_region}.${data.aws_partition.current.dns_suffix}" }
          StringLike   = { "kms:EncryptionContext:SecretARN" = local.ci_dev_secret_arns }
        }
      },
      {
        Effect   = "Allow"
        Action   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:PutParameter"]
        Resource = "${local.ci_dev_ssm}:parameter/orderly/${local.ci_dev_prefix}/deployments"
      },
      {
        Effect   = "Allow"
        Action   = "ssm:SendCommand"
        Resource = local.ci_dev_ssm_document
      },
      {
        Effect   = "Allow"
        Action   = "ssm:SendCommand"
        Resource = "${local.ci_dev_ec2}:instance/*"
        Condition = {
          StringEquals = { "ssm:resourceTag/Environment" = each.key, "ssm:resourceTag/Name" = local.ci_dev_ec2_name }
        }
      },
      {
        Effect   = "Allow"
        Action   = "sns:Publish"
        Resource = local.ci_dev_sns
      },
    ], [for statement in local.ci_fleet_boundary : statement if local.ci_rolling])
  })
}
