variable "rds" {
  description = "PostgreSQL instance, networking, and database settings."
  type = object({
    identifier              = string
    private_subnet_ids      = set(string)
    security_group_ids      = set(string)
    engine_version          = string
    instance_class          = string
    backup_retention_period = optional(number, 7)
    database_name           = string
    username                = string

    # Increment this version when updating the PostgreSQL password.
    password_version    = number
    skip_final_snapshot = optional(bool, false)
    multi_az            = optional(bool, false)
    deletion_protection = optional(bool, false)
    tags                = optional(map(string), {})
  })
  nullable = false

  validation {
    condition     = var.rds.private_subnet_ids != null && length(var.rds.private_subnet_ids) >= 2
    error_message = "Provide private subnets in at least two Availability Zones for Amazon RDS."
  }

  validation {
    condition     = var.rds.security_group_ids != null && length(var.rds.security_group_ids) > 0
    error_message = "Provide at least one security group for PostgreSQL."
  }

  validation {
    condition     = var.rds.backup_retention_period >= 0 && var.rds.backup_retention_period <= 35 && floor(var.rds.backup_retention_period) == var.rds.backup_retention_period
    error_message = "The RDS backup retention period must be a whole number of days from 0 to 35."
  }

  validation {
    condition     = var.rds.password_version != null && var.rds.password_version >= 1 && floor(var.rds.password_version) == var.rds.password_version
    error_message = "The password version must be a positive integer."
  }
}

variable "password" {
  description = "PostgreSQL master password, passed to RDS through its write-only argument."
  type        = string
  sensitive   = true
  ephemeral   = true
  nullable    = false

  validation {
    condition     = can(regex("^[!-~]{8,128}$", var.password)) && length(regexall("[/@\"]", var.password)) == 0
    error_message = "Use 8–128 printable ASCII characters without spaces, slashes, double quotes, or @ signs."
  }
}
