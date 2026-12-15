variable "aws_region" {
  description = "AWS region for resources."
  type        = string
}

variable "region_code" {
  description = "Short region code used in resource names."
  type        = string
}

variable "prefix" {
  description = "Organization or naming prefix."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.prefix))
    error_message = "Use lowercase letters, digits and single hyphens."
  }
}

variable "project" {
  description = "Project identifier."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.project))
    error_message = "Use lowercase letters, digits and single hyphens."
  }
}

variable "environment" {
  description = "Deployment environment."
  type        = string

  validation {
    condition     = var.environment == "dev"
    error_message = "This root uses the dev environment and its corresponding state."
  }
}

variable "cost_center" {
  description = "Cost allocation identifier."
  type        = string
}

variable "product_owner" {
  description = "Product owner or responsible team."
  type        = string
}

variable "contact_email" {
  description = "Technical contact email."
  type        = string
}

variable "vpc_cidr" {
  description = "IPv4 CIDR block for the VPC."
  type        = string
}

variable "subnets" {
  description = "Public and private subnet CIDRs keyed by Availability Zone."
  type = map(object({
    public_cidr  = string
    private_cidr = string
  }))
}

variable "ec2_availability_zone" {
  description = "Availability Zone for the instance and its SSM endpoints. Defaults to the first configured zone in sorted order."
  type        = string
  default     = null

  validation {
    condition     = var.ec2_availability_zone == null ? true : contains(keys(var.subnets), var.ec2_availability_zone)
    error_message = "ec2_availability_zone must match a key in subnets."
  }
}

variable "instance_type" {
  description = "Instance type for the private dev EC2 instance."
  type        = string
  default     = "t3.micro"
}

variable "ec2_ami_id" {
  description = "Optional AMI ID to pin for dev. Defaults to the current Amazon Linux 2023 x86_64 AMI."
  type        = string
  default     = null

  validation {
    condition     = var.ec2_ami_id == null ? true : can(regex("^ami-([0-9a-f]{8}|[0-9a-f]{17})$", var.ec2_ami_id))
    error_message = "ec2_ami_id must be a valid AMI ID."
  }
}

variable "ec2_install_docker" {
  description = "Install Docker and its CLI plugins on the dev Amazon Linux 2023 x86_64 instance at first launch."
  type        = bool
  default     = false
  nullable    = false
}

variable "alb_ingress_cidr" {
  description = "IPv4 CIDR allowed to reach the public dev ALB listener."
  type        = string
  default     = "0.0.0.0/0"
  nullable    = false

  validation {
    condition     = can(cidrnetmask(var.alb_ingress_cidr))
    error_message = "Provide a valid IPv4 CIDR block for the ALB listener."
  }
}

variable "alb_target_port" {
  description = "HTTP port published by the application on the private EC2 instance."
  type        = number
  default     = 8080
  nullable    = false
}

variable "nat_gateway_enabled" {
  description = "Create a public NAT gateway for private subnet egress in dev."
  type        = bool
  default     = false
  nullable    = false
}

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

variable "elasticache_node_type" {
  description = "Node type for the private Valkey cache."
  type        = string
  default     = "cache.t4g.micro"
  nullable    = false
}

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
