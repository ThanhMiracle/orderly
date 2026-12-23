locals {
  ci_secret_root = "${local.ci_arn_prefix}:secretsmanager:${var.common.aws_region}:${local.ci_account}:secret"

  ci_deployment_history_arns = { for target, prefix in local.ci_plan_workloads :
    target => "${local.ci_arn_prefix}:ssm:${var.common.aws_region}:${local.ci_account}:parameter/orderly/${prefix}/deployments"
    if contains(["dev", "staging"], target)
  }

  ci_workload_role_arns = { for target, prefix in local.ci_plan_workloads : target => [
    "${local.ci_arn_prefix}:iam::${local.ci_account}:role/${prefix}-ec2-${var.common.region_code}-application",
    "${local.ci_arn_prefix}:iam::${local.ci_account}:role/${prefix}-github-publish",
    "${local.ci_arn_prefix}:iam::${local.ci_account}:role/${prefix}-github-deploy",
  ] }

  ci_app_config_arns = { for target, prefix in local.ci_plan_workloads :
    target => "${local.ci_secret_root}:${prefix}-${var.common.region_code}-app-config-??????"
  }

  ci_plan_secrets = { for target, prefix in local.ci_plan_workloads : target => [
    local.ci_app_config_arns[target],
    "${local.ci_secret_root}:${prefix}-${var.common.region_code}-seed-accounts-??????",
    "${local.ci_secret_root}:${prefix}-${var.common.region_code}-demo-accounts-??????",
    "${local.ci_secret_root}:rds-${prefix}-${var.common.region_code}-postgres-credentials-??????",
  ] }
}

# Read permissions Terraform uses to refresh a workload before planning.
# Keep this policy separate from the customer-managed policy that authorizes apply.
resource "aws_iam_role_policy" "terraform_plan" {
  for_each = local.ci_plan_workloads
  name     = "terraform-refresh"
  role     = module.terraform_ci[each.key].name

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Sid    = "RegionalResourceMetadata"
        Effect = "Allow"

        Action = concat(
          [
            "autoscaling:Describe*",
            "cloudwatch:DescribeAlarms",
            "cloudwatch:ListTagsForResource",
            "ec2:Describe*",
            "ecr:DescribeRepositories",
            "ecr:ListTagsForResource",
            "elasticache:Describe*",
            "elasticache:ListTagsForResource",
            "elasticloadbalancing:Describe*",
            "kms:DescribeKey",
            "kms:GetKeyPolicy",
            "kms:GetKeyRotationStatus",
            "kms:ListAliases",
            "kms:ListResourceTags",
            "logs:DescribeLogGroups",
            "logs:ListTagsForResource",
            "logs:ListTagsLogGroup",
            "rds:Describe*",
            "rds:ListTagsForResource",
            "sns:GetSubscriptionAttributes",
            "sns:GetTopicAttributes",
            "sns:ListTagsForResource",
            "ssm:DescribeAssociation",
            "ssm:ListTagsForResource",
          ],
          contains(keys(local.ci_deployment_history_arns), each.key) ? ["ssm:DescribeParameters"] : [],
          each.key == "staging" ? ["secretsmanager:GetRandomPassword"] : [],
        )

        Resource = "*"

        Condition = {
          StringEquals = {
            "aws:RequestedRegion" = var.common.aws_region
          }
        }
      },
      {
        Sid    = "ReadWorkloadParameters"
        Effect = "Allow"
        Action = "ssm:GetParameter"
        Resource = concat([
          "${local.ci_arn_prefix}:ssm:${var.common.aws_region}::parameter/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64",
        ], lookup(local.ci_deployment_history_arns, each.key, null)[*])
      },
      {
        Sid    = "WorkloadRoleMetadata"
        Effect = "Allow"

        Action = [
          "iam:GetRole",
          "iam:GetRolePolicy",
          "iam:ListAttachedRolePolicies",
          "iam:ListInstanceProfilesForRole",
          "iam:ListRolePolicies",
          "iam:ListRoleTags",
        ]

        Resource = local.ci_workload_role_arns[each.key]
      },
      {
        Effect   = "Allow"
        Action   = "iam:GetInstanceProfile"
        Resource = "${local.ci_arn_prefix}:iam::${local.ci_account}:instance-profile/${each.value}-ec2-${var.common.region_code}-application"
      },
      {
        Effect = "Allow"

        Action = [
          "route53:GetHostedZone",
          "route53:ListResourceRecordSets",
        ]

        Resource = "${local.ci_arn_prefix}:route53:::hostedzone/*"
      },
      {
        Sid    = "MediaBucketMetadata"
        Effect = "Allow"

        Action = [
          "s3:GetBucket*",
          "s3:GetEncryptionConfiguration",
          "s3:GetAccelerateConfiguration",
          "s3:GetLifecycleConfiguration",
          "s3:GetReplicationConfiguration",
          "s3:ListBucket",
        ]

        Resource = "${local.ci_arn_prefix}:s3:::${each.value}-${local.ci_account}-${var.common.aws_region}-media"
      },
      {
        Sid    = "DockerBootstrapObjects"
        Effect = "Allow"

        Action = [
          "s3:GetObject",
          "s3:GetObjectTagging",
        ]

        Resource = "${local.ci_arn_prefix}:s3:::${each.value}-${local.ci_account}-${var.common.aws_region}-media/bootstrap/docker/*"
      },
      {
        # AWS provider 6.0.0 calls GetSecretValue while refreshing a secret version.
        Sid    = "WorkloadSecrets"
        Effect = "Allow"

        Action = [
          "secretsmanager:DescribeSecret",
          "secretsmanager:GetResourcePolicy",
          "secretsmanager:GetSecretValue",
          "secretsmanager:ListSecretVersionIds",
        ]

        Resource = local.ci_plan_secrets[each.key]
      },
      {
        Sid      = "DecryptWorkloadSecretsThroughSecretsManager"
        Effect   = "Allow"
        Action   = "kms:Decrypt"
        Resource = "${local.ci_arn_prefix}:kms:${var.common.aws_region}:${local.ci_account}:key/*"

        Condition = {
          StringEquals = {
            "kms:ViaService" = "secretsmanager.${var.common.aws_region}.${data.aws_partition.current.dns_suffix}"
          }

          StringLike = {
            "kms:EncryptionContext:SecretARN" = local.ci_plan_secrets[each.key]
          }
        }
      },
    ]
  })
}
