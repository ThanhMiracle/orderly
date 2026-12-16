variable "media_prefix" {
  description = "S3 folder path that the EC2 application can access."
  type        = string
  default     = "media"
  nullable    = false

  validation {
    condition     = can(regex("^[^/*?$[:cntrl:]]+(/[^/*?$[:cntrl:]]+)*$", var.media_prefix))
    error_message = "Use a relative folder path like uploads/customer-data without leading or trailing slashes, wildcards, or dollar signs."
  }
}

data "aws_caller_identity" "current" {}

locals {
  media_bucket_name = "${var.prefix}-${var.project}-${var.environment}-${data.aws_caller_identity.current.account_id}-${var.aws_region}-media"
  media_key_pattern = "${var.media_prefix}/*"
}

module "media_bucket" {
  source = "../modules/s3"

  bucket_name   = local.media_bucket_name
  force_destroy = var.environment != "production"
  tags = {
    Name     = "${local.tag_prefix}-s3-${var.region_code}-media"
    Category = "storage"
  }
}

moved {
  from = aws_s3_bucket.media
  to   = module.media_bucket.aws_s3_bucket.this
}

moved {
  from = aws_s3_bucket_public_access_block.media
  to   = module.media_bucket.aws_s3_bucket_public_access_block.this
}

moved {
  from = aws_s3_bucket_ownership_controls.media
  to   = module.media_bucket.aws_s3_bucket_ownership_controls.this
}

moved {
  from = aws_s3_bucket_versioning.media
  to   = module.media_bucket.aws_s3_bucket_versioning.this
}

moved {
  from = aws_s3_bucket_server_side_encryption_configuration.media
  to   = module.media_bucket.aws_s3_bucket_server_side_encryption_configuration.this
}

moved {
  from = aws_s3_bucket_policy.media
  to   = module.media_bucket.aws_s3_bucket_policy.this
}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = module.vpc.vpc_id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = values(module.vpc.private_route_table_ids)

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Effect    = "Allow"
          Principal = "*"
          Action    = ["s3:ListBucket", "s3:GetObject", "s3:PutObject"]
          Resource  = [module.media_bucket.bucket_arn, "${module.media_bucket.bucket_arn}/${local.media_key_pattern}"]
          Condition = {
            ArnEquals = { "aws:PrincipalArn" = aws_iam_role.ec2.arn }
          }
        }
      ],
      local.release_enabled ? [{
        Effect    = "Allow"
        Principal = "*"
        Action    = "s3:GetObject"
        Resource  = "${local.release_arn}/${var.environment}/*"
        Condition = {
          ArnEquals = { "aws:PrincipalArn" = aws_iam_role.ec2.arn }
        }
      }] : [],
      # ECR returns signed download URLs for layers in this AWS-owned regional bucket.
      var.enable_ecr || local.rolling ? [{
        Effect    = "Allow"
        Principal = "*"
        Action    = "s3:GetObject"
        Resource  = "${local.arn_prefix}:s3:::prod-${var.aws_region}-starport-layer-bucket/*"
      }] : [],
      var.ec2_install_docker ? [
        {
          Effect    = "Allow"
          Principal = "*"
          Action    = "s3:GetObject"
          Resource  = "arn:${data.aws_partition.current.partition}:s3:::al2023-repos-${var.aws_region}-de612dc2/*"
        }
      ] : [],
      var.ec2_install_docker ? [
        {
          Effect    = "Allow"
          Principal = "*"
          Action    = "s3:GetObject"
          Resource  = local.docker_plugin_arns
          Condition = {
            ArnEquals = { "aws:PrincipalArn" = aws_iam_role.ec2.arn }
          }
        }
      ] : []
    )
  })

  tags = {
    Name     = "${local.tag_prefix}-vpce-${var.region_code}-s3"
    Category = "network"
  }
}

output "media_bucket_name" {
  description = "Name of the private S3 bucket for application media."
  value       = module.media_bucket.bucket_name
}
