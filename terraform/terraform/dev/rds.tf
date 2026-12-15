locals {
  db_identifier = "rds-${var.prefix}-${var.project}-${var.environment}-${var.region_code}-postgres"
}

module "rds" {
  source = "../modules/rds"

  identifier              = local.db_identifier
  private_subnet_ids      = values(module.vpc.private_subnet_ids)
  security_group_ids      = [module.security_groups.security_group_ids.rds]
  instance_class          = var.db_instance_class
  backup_retention_period = var.db_backup_retention_period
  engine_version          = var.db_engine_version
  database_name           = var.db_name
  username                = var.db_username
  password                = var.db_password
  password_version        = var.db_password_version
  skip_final_snapshot     = var.db_skip_final_snapshot

  tags = {
    Name          = "${local.tag_prefix}-rds-${var.region_code}-postgres"
    Category      = "database"
    SensitiveData = "true"
  }
}
