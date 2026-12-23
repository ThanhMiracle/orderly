data "aws_partition" "current" {}

variable "iam" {
  description = "IAM permissions boundary for workload roles managed by Terraform CI."
  type = object({
    use_workload_boundary = optional(bool, false)
  })
  default  = {}
  nullable = false
}

locals {
  workload_boundary_arn = var.iam.use_workload_boundary ? "${local.arn_prefix}:iam::${local.aws_account}:policy/${local.tag_prefix}-workload-boundary" : null
}

resource "aws_iam_role" "ec2" {
  name                 = local.ec2_name
  permissions_boundary = local.workload_boundary_arn
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })

  tags = {
    Name     = "${local.tag_prefix}-iam-${var.common.region_code}-ec2-role"
    Category = "security"
  }
}

resource "aws_iam_role_policy_attachment" "ec2_ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2" {
  name = local.ec2_name
  role = aws_iam_role.ec2.name

  tags = {
    Name     = "${local.tag_prefix}-iam-${var.common.region_code}-ec2-instance-profile"
    Category = "security"
  }
}

resource "aws_iam_role_policy" "ec2_media" {
  name = "s3-media-access"
  role = aws_iam_role.ec2.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ListMediaPrefix"
        Effect   = "Allow"
        Action   = "s3:ListBucket"
        Resource = module.media_bucket.bucket_arn
        Condition = {
          StringLike = { "s3:prefix" = local.media_key_pattern }
        }
      },
      {
        Sid      = "ReadWriteMediaObjects"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "${module.media_bucket.bucket_arn}/${local.media_key_pattern}"
      }
    ]
  })
}

resource "aws_iam_role_policy" "ec2_database_secret" {
  name = "read-database-secret"
  role = aws_iam_role.ec2.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadOrderlySecrets"
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = local.ec2_secret_arns
      },
      {
        Sid      = "DecryptThroughSecretsManager"
        Effect   = "Allow"
        Action   = "kms:Decrypt"
        Resource = module.database_secret_key.key_arn
        Condition = {
          StringEquals = {
            "kms:ViaService"                  = "secretsmanager.${var.common.aws_region}.${data.aws_partition.current.dns_suffix}"
            "kms:EncryptionContext:SecretARN" = local.ec2_secret_arns
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "ec2_docker_plugins" {
  count = var.ec2.install_docker ? 1 : 0

  name = "read-docker-plugins"
  role = aws_iam_role.ec2.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "s3:GetObject"
      Resource = local.docker_plugin_arns
    }]
  })
}

resource "aws_iam_role_policy" "ec2_delivery" {
  count = local.release_enabled ? 1 : 0
  name  = "send-orderly-logs"
  role  = aws_iam_role.ec2.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "logs:DescribeLogGroups"
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:DescribeLogStreams", "logs:PutLogEvents"]
        Resource = "${local.arn_prefix}:logs:${var.common.aws_region}:${local.aws_account}:log-group:${local.log_group}:*"
      }
    ]
  })
}

resource "aws_iam_role_policy" "ec2_shared_images" {
  count = local.release_enabled ? 1 : 0
  name  = local.rolling ? "pull-shared-orderly-images" : "orderly-ecr-ec2"
  role  = aws_iam_role.ec2.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
        Resource = values(module.ecr.repository_arns)
      }
    ]
  })
}
