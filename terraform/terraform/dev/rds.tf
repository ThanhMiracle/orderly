variable "rds" {
  description = "PostgreSQL instance, database, backups, and password revision."
  type = object({
    instance_class          = optional(string, "db.t4g.micro")
    backup_retention_period = optional(number, 1)
    engine_version          = optional(string, "16")
    database_name           = optional(string, "orderly")
    username                = optional(string, "orderly_admin")
    password_version        = optional(number, 1)
    skip_final_snapshot     = optional(bool, false)
  })
  default  = {}
  nullable = false
}

variable "db_password" {
  description = "PostgreSQL master password supplied in env/dev.tfvars.secret."
  type        = string
  sensitive   = true
  ephemeral   = true
  nullable    = false
}

locals {
  db_identifier = "rds-${var.common.prefix}-${var.common.project}-${var.common.environment}-${var.common.region_code}-postgres"
}

module "rds" {
  source = "../modules/rds"

  rds = {
    identifier              = local.db_identifier
    private_subnet_ids      = values(module.vpc.private_subnet_ids)
    security_group_ids      = [module.security_groups.security_group_ids.rds]
    instance_class          = var.rds.instance_class
    backup_retention_period = var.rds.backup_retention_period
    engine_version          = var.rds.engine_version
    database_name           = var.rds.database_name
    username                = var.rds.username
    password_version        = var.rds.password_version
    skip_final_snapshot     = var.rds.skip_final_snapshot
    multi_az                = var.common.environment == "production"
    deletion_protection     = var.common.environment == "production"

    tags = {
      Name          = "${local.tag_prefix}-rds-${var.common.region_code}-postgres"
      Category      = "database"
      SensitiveData = "true"
    }
  }

  password = var.db_password
}

output "db_host" {
  description = "Private RDS hostname for DB_HOST."
  value       = module.rds.address
}

output "db_port" {
  description = "PostgreSQL port for DB_PORT."
  value       = module.rds.port
}

output "db_name" {
  description = "PostgreSQL database name for DB_NAME."
  value       = module.rds.database_name
}
