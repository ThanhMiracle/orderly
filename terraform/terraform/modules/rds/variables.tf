variable "identifier" {
  description = "Identifier for the PostgreSQL instance and its DB subnet group."
  type        = string
}

variable "private_subnet_ids" {
  description = "Private subnet IDs spanning at least two Availability Zones in the database VPC."
  type        = set(string)
  nullable    = false

  validation {
    condition     = length(var.private_subnet_ids) >= 2
    error_message = "Provide private subnets in at least two Availability Zones for Amazon RDS."
  }
}

variable "security_group_ids" {
  description = "Security groups that control access to PostgreSQL."
  type        = set(string)
  nullable    = false

  validation {
    condition     = length(var.security_group_ids) > 0
    error_message = "Provide at least one security group for PostgreSQL."
  }
}

variable "engine_version" {
  description = "RDS PostgreSQL engine version."
  type        = string
}

variable "instance_class" {
  description = "RDS instance class."
  type        = string
}

variable "backup_retention_period" {
  description = "Number of days to retain automated backups. Zero disables automated backups."
  type        = number
  default     = 7
  nullable    = false

  validation {
    condition     = var.backup_retention_period >= 0 && var.backup_retention_period <= 35 && floor(var.backup_retention_period) == var.backup_retention_period
    error_message = "The RDS backup retention period must be a whole number of days from 0 to 35."
  }
}

variable "database_name" {
  description = "Name of the initial PostgreSQL database."
  type        = string
}

variable "username" {
  description = "PostgreSQL master username."
  type        = string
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

variable "password_version" {
  description = "Increment this version when updating the PostgreSQL password."
  type        = number
  nullable    = false

  validation {
    condition     = var.password_version >= 1 && floor(var.password_version) == var.password_version
    error_message = "The password version must be a positive integer."
  }
}

variable "skip_final_snapshot" {
  description = "Whether to skip the final snapshot when the database is deleted."
  type        = bool
  default     = false
}

variable "multi_az" {
  description = "Maintain a standby RDS instance in a different AZ."
  type        = bool
  default     = false
}

variable "deletion_protection" {
  description = "Require an explicit change before deleting the database."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags for the PostgreSQL instance and DB subnet group."
  type        = map(string)
  default     = {}
}
