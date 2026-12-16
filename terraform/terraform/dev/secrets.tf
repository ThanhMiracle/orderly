locals {
  db_connection_target = "${module.rds.address}:${module.rds.port}/${urlencode(var.db_name)}?sslmode=require"

  # Refresh the write-only secret when its format, connection target, or password revision changes.
  db_secret_version = 1 + parseint(substr(sha256(jsonencode([
    "database_url_only",
    local.db_connection_target,
    var.db_username,
    var.db_password_version,
  ])), 0, 12), 16)
}

module "database_secret" {
  source = "../modules/secrets-manager"

  name        = "${local.db_identifier}-credentials"
  description = "Master credentials for the dev PostgreSQL database"
  kms_key_arn = module.database_secret_key.key_arn
  tags = {
    Name          = "${local.tag_prefix}-secret-${var.region_code}-postgres-credentials"
    Category      = "security"
    SensitiveData = "true"
  }

  secret_string = jsonencode({
    database_url = "postgresql://${urlencode(var.db_username)}:${urlencode(var.db_password)}@${local.db_connection_target}"
  })
  secret_version = local.db_secret_version

  # Publish the new credentials after RDS has accepted the password update.
  depends_on = [module.rds]
}

moved {
  from = aws_secretsmanager_secret.database
  to   = module.database_secret.aws_secretsmanager_secret.this
}

moved {
  from = aws_secretsmanager_secret_version.database
  to   = module.database_secret.aws_secretsmanager_secret_version.this
}

resource "aws_vpc_endpoint" "secrets_manager" {
  vpc_id              = module.vpc.vpc_id
  service_name        = "com.amazonaws.${var.aws_region}.secretsmanager"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = local.rolling ? values(module.vpc.private_subnet_ids) : [local.ec2_subnet_id]
  security_group_ids  = [module.security_groups.security_group_ids.secrets_manager_endpoint]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = "*"
      Action    = "secretsmanager:GetSecretValue"
      Resource  = [module.database_secret.secret_arn, module.app_config_secret.secret_arn]
      Condition = {
        ArnEquals = { "aws:PrincipalArn" = aws_iam_role.ec2.arn }
      }
    }]
  })

  tags = {
    Name     = "${local.tag_prefix}-vpce-${var.region_code}-secretsmanager"
    Category = "network"
  }
}

output "db_secret_arn" {
  description = "ARN of the Secrets Manager secret for APP_SECRET_ID."
  value       = module.database_secret.secret_arn
}
