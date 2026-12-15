data "aws_partition" "current" {}

resource "aws_iam_role" "ec2" {
  name = local.ec2_name
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })

  tags = {
    Name     = "${local.tag_prefix}-iam-${var.region_code}-ec2-role"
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
    Name     = "${local.tag_prefix}-iam-${var.region_code}-ec2-instance-profile"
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
        Sid      = "ReadDatabaseAndAppConfigSecrets"
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = [module.database_secret.secret_arn, module.app_config_secret.secret_arn]
      },
      {
        Sid      = "DecryptThroughSecretsManager"
        Effect   = "Allow"
        Action   = "kms:Decrypt"
        Resource = module.database_secret_key.key_arn
        Condition = {
          StringEquals = {
            "kms:ViaService"                  = "secretsmanager.${var.aws_region}.${data.aws_partition.current.dns_suffix}"
            "kms:EncryptionContext:SecretARN" = [module.database_secret.secret_arn, module.app_config_secret.secret_arn]
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "ec2_docker_plugins" {
  count = var.ec2_install_docker ? 1 : 0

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
