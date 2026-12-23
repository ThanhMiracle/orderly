module "database_secret_key" {
  source = "../modules/kms"

  kms = {
    name        = "${local.db_identifier}-secret"
    description = "Encrypt the dev PostgreSQL credentials in Secrets Manager"
    tags = {
      Name          = "${local.tag_prefix}-kms-${var.common.region_code}-postgres-secret"
      Category      = "security"
      SensitiveData = "true"
    }
  }
}

moved {
  from = aws_kms_key.database_secret
  to   = module.database_secret_key.aws_kms_key.this
}

moved {
  from = aws_kms_alias.database_secret
  to   = module.database_secret_key.aws_kms_alias.this
}
