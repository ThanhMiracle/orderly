locals {
  ci_dev_alb_name = "${local.ci_dev_prefix}-alb-${var.common.region_code}"
  ci_dev_elb      = "${local.ci_arn_prefix}:elasticloadbalancing:${local.ci_dev_account}"
  ci_dev_alb_arns = [
    "${local.ci_dev_elb}:loadbalancer/app/${local.ci_dev_alb_name}/*",
    "${local.ci_dev_elb}:targetgroup/${local.ci_dev_alb_name}/*",
    "${local.ci_dev_elb}:listener/app/${local.ci_dev_alb_name}/*/*",
  ]

  ci_dev_service_statements = [
    {
      Sid    = "ManageApplicationLoadBalancer"
      Effect = "Allow"
      Action = [
        "elasticloadbalancing:CreateLoadBalancer", "elasticloadbalancing:DeleteLoadBalancer",
        "elasticloadbalancing:ModifyLoadBalancerAttributes", "elasticloadbalancing:SetSecurityGroups", "elasticloadbalancing:SetSubnets",
        "elasticloadbalancing:CreateTargetGroup", "elasticloadbalancing:DeleteTargetGroup",
        "elasticloadbalancing:ModifyTargetGroup", "elasticloadbalancing:ModifyTargetGroupAttributes",
        "elasticloadbalancing:RegisterTargets", "elasticloadbalancing:DeregisterTargets",
        "elasticloadbalancing:CreateListener", "elasticloadbalancing:ModifyListener", "elasticloadbalancing:DeleteListener",
        "elasticloadbalancing:AddTags", "elasticloadbalancing:RemoveTags",
      ]
      Resource = local.ci_dev_alb_arns
    },
    {
      Sid    = "ManageOrderlyRepositories"
      Effect = "Allow"
      Action = [
        "ecr:CreateRepository", "ecr:DeleteRepository", "ecr:PutImageTagMutability",
        "ecr:TagResource", "ecr:UntagResource",
      ]
      Resource = local.ci_dev_repositories
    },
    {
      Sid    = "ManagePostgres"
      Effect = "Allow"
      Action = [
        "rds:CreateDBInstance", "rds:ModifyDBInstance", "rds:DeleteDBInstance",
        "rds:CreateDBSubnetGroup", "rds:ModifyDBSubnetGroup", "rds:DeleteDBSubnetGroup",
        "rds:AddTagsToResource", "rds:RemoveTagsFromResource",
      ]
      Resource = [
        "${local.ci_arn_prefix}:rds:${local.ci_dev_account}:db:${local.ci_dev_db_name}",
        "${local.ci_arn_prefix}:rds:${local.ci_dev_account}:subgrp:${local.ci_dev_db_name}",
        "${local.ci_arn_prefix}:rds:${local.ci_dev_account}:snapshot:${local.ci_dev_db_name}-final",
      ]
    },
    {
      Sid      = "UseDefaultRdsParameterGroups"
      Effect   = "Allow"
      Action   = ["rds:CreateDBInstance", "rds:ModifyDBInstance"]
      Resource = "${local.ci_arn_prefix}:rds:${local.ci_dev_account}:pg:default.postgres*"
    },
    {
      Sid    = "ManageValkey"
      Effect = "Allow"
      Action = [
        "elasticache:CreateCacheSubnetGroup", "elasticache:ModifyCacheSubnetGroup", "elasticache:DeleteCacheSubnetGroup",
        "elasticache:CreateReplicationGroup", "elasticache:ModifyReplicationGroup", "elasticache:DeleteReplicationGroup",
        "elasticache:IncreaseReplicaCount", "elasticache:DecreaseReplicaCount", "elasticache:AddTagsToResource", "elasticache:RemoveTagsFromResource",
      ]
      Resource = [
        "${local.ci_arn_prefix}:elasticache:${local.ci_dev_account}:subnetgroup:${local.ci_dev_cache_name}",
        "${local.ci_arn_prefix}:elasticache:${local.ci_dev_account}:replicationgroup:${local.ci_dev_cache_name}",
        "${local.ci_arn_prefix}:elasticache:${local.ci_dev_account}:cluster:${local.ci_dev_cache_name}-*",
      ]
    },
    {
      Sid      = "UseDefaultValkeyParameterGroup"
      Effect   = "Allow"
      Action   = ["elasticache:CreateReplicationGroup", "elasticache:ModifyReplicationGroup"]
      Resource = ["${local.ci_arn_prefix}:elasticache:${local.ci_dev_account}:parametergroup:default.valkey8"]
    },
    {
      Sid      = "ManageDeploymentTopic"
      Effect   = "Allow"
      Action   = ["sns:CreateTopic", "sns:DeleteTopic", "sns:SetTopicAttributes", "sns:Subscribe", "sns:TagResource", "sns:UntagResource"]
      Resource = local.ci_dev_sns
    },
    {
      Sid      = "ManageDeploymentSubscriptions"
      Effect   = "Allow"
      Action   = ["sns:SetSubscriptionAttributes", "sns:Unsubscribe"]
      Resource = "${local.ci_dev_sns}:*"
    },
    {
      Sid      = "ManageDeploymentLogs"
      Effect   = "Allow"
      Action   = ["logs:CreateLogGroup", "logs:DeleteLogGroup", "logs:PutRetentionPolicy", "logs:DeleteRetentionPolicy", "logs:TagResource", "logs:UntagResource", "logs:TagLogGroup", "logs:UntagLogGroup"]
      Resource = [local.ci_dev_logs, "${local.ci_dev_logs}:*"]
    },
    {
      Sid      = "BootstrapAssociationDocument"
      Effect   = "Allow"
      Action   = ["ssm:CreateAssociation", "ssm:UpdateAssociation", "ssm:GetDocument", "ssm:DescribeDocument"]
      Resource = local.ci_dev_ssm_document
    },
    {
      Sid       = "CreateTaggedBootstrapAssociation"
      Effect    = "Allow"
      Action    = ["ssm:CreateAssociation", "ssm:AddTagsToResource"]
      Resource  = "${local.ci_dev_ssm}:association/*"
      Condition = local.ci_dev_request_tag
    },
    {
      Sid       = "ManageDevBootstrapAssociation"
      Effect    = "Allow"
      Action    = ["ssm:UpdateAssociation", "ssm:DeleteAssociation", "ssm:AddTagsToResource", "ssm:RemoveTagsFromResource"]
      Resource  = "${local.ci_dev_ssm}:association/*"
      Condition = local.ci_dev_resource_tag
    },
    {
      Sid      = "AssociateOnlyDevInstances"
      Effect   = "Allow"
      Action   = ["ssm:CreateAssociation", "ssm:UpdateAssociation"]
      Resource = "${local.ci_dev_ec2}:instance/*"
      Condition = {
        StringEquals = { "ssm:resourceTag/Environment" = local.ci_apply_environment, "ssm:resourceTag/Name" = local.ci_dev_ec2_name }
      }
    },
  ]

  ci_dev_storage_statements = [
    {
      Sid    = "ManageMediaBucket"
      Effect = "Allow"
      Action = [
        "s3:CreateBucket", "s3:DeleteBucket", "s3:PutBucketPublicAccessBlock",
        "s3:PutBucketOwnershipControls", "s3:PutBucketVersioning", "s3:PutEncryptionConfiguration",
        "s3:PutBucketTagging", "s3:PutBucketPolicy", "s3:DeleteBucketPolicy", "s3:ListBucketVersions",
      ]
      Resource = local.ci_dev_bucket
    },
    {
      Sid      = "WriteDockerBootstrapAssets"
      Effect   = "Allow"
      Action   = ["s3:PutObject", "s3:PutObjectTagging", "s3:DeleteObjectTagging", "s3:AbortMultipartUpload"]
      Resource = "${local.ci_dev_bucket}/bootstrap/docker/*"
    },
    {
      Sid      = "RemoveMediaBucketObjects"
      Effect   = "Allow"
      Action   = ["s3:DeleteObject", "s3:DeleteObjectVersion"]
      Resource = "${local.ci_dev_bucket}/*"
    },
    {
      Sid    = "ManageWorkloadSecrets"
      Effect = "Allow"
      Action = [
        "secretsmanager:CreateSecret", "secretsmanager:DeleteSecret", "secretsmanager:UpdateSecret",
        "secretsmanager:PutSecretValue", "secretsmanager:UpdateSecretVersionStage",
        "secretsmanager:TagResource", "secretsmanager:UntagResource",
      ]
      Resource = local.ci_dev_secret_arns
    },
    {
      Sid      = "CreateTaggedWorkloadKey"
      Effect   = "Allow"
      Action   = ["kms:CreateKey", "kms:TagResource"]
      Resource = "*"
      Condition = {
        StringEquals = {
          "aws:RequestedRegion"        = var.common.aws_region
          "aws:RequestTag/Environment" = local.ci_apply_environment
          "aws:RequestTag/Name"        = local.ci_dev_kms_key_name
        }
      }
    },
    {
      Sid      = "ManageWorkloadKey"
      Effect   = "Allow"
      Action   = ["kms:EnableKeyRotation", "kms:DisableKeyRotation", "kms:ScheduleKeyDeletion", "kms:TagResource", "kms:UntagResource", "kms:CreateAlias", "kms:UpdateAlias", "kms:DeleteAlias"]
      Resource = "${local.ci_dev_kms}:key/*"
      Condition = {
        StringEquals = { "aws:ResourceTag/Environment" = local.ci_apply_environment, "aws:ResourceTag/Name" = local.ci_dev_kms_key_name }
      }
    },
    {
      Sid      = "ManageWorkloadKeyAlias"
      Effect   = "Allow"
      Action   = ["kms:CreateAlias", "kms:UpdateAlias", "kms:DeleteAlias"]
      Resource = "${local.ci_dev_kms}:alias/${local.ci_dev_db_name}-secret"
    },
    {
      Sid      = "EncryptWorkloadSecretsThroughSecretsManager"
      Effect   = "Allow"
      Action   = ["kms:GenerateDataKey", "kms:Decrypt"]
      Resource = "${local.ci_dev_kms}:key/*"
      Condition = {
        StringEquals = { "kms:ViaService" = "secretsmanager.${var.common.aws_region}.${data.aws_partition.current.dns_suffix}" }
        StringLike   = { "kms:EncryptionContext:SecretARN" = local.ci_dev_secret_arns }
      }
    },
  ]
}
