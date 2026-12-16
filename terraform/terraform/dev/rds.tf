variable "db_instance_class" {
  description = "Instance class for the private PostgreSQL database."
  type        = string
  default     = "db.t4g.micro"
}

variable "db_backup_retention_period" {
  description = "Number of days to retain automated PostgreSQL backups in dev."
  type        = number
  default     = 1
  nullable    = false
}

variable "db_engine_version" {
  description = "RDS PostgreSQL engine version."
  type        = string
  default     = "16"
}

variable "db_name" {
  description = "Initial PostgreSQL database name."
  type        = string
  default     = "orderly"
}

variable "db_username" {
  description = "PostgreSQL master username stored in Secrets Manager."
  type        = string
  default     = "orderly_admin"
}

variable "db_password" {
  description = "PostgreSQL master password supplied in env/dev.tfvars.secret."
  type        = string
  sensitive   = true
  ephemeral   = true
  nullable    = false
}

variable "db_password_version" {
  description = "Increment when changing the password to update RDS and Secrets Manager."
  type        = number
  default     = 1
  nullable    = false
}

variable "db_skip_final_snapshot" {
  description = "Whether to skip the final PostgreSQL snapshot when dev is destroyed."
  type        = bool
  default     = false
}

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
  multi_az                = var.environment == "production"
  deletion_protection     = var.environment == "production"

  tags = {
    Name          = "${local.tag_prefix}-rds-${var.region_code}-postgres"
    Category      = "database"
    SensitiveData = "true"
  }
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
