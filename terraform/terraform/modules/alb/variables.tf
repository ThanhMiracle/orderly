variable "alb" {
  description = "Application Load Balancer, listeners, DNS alias, and HTTP target."
  type = object({
    name   = string
    vpc_id = string

    # Use public subnets in separate Availability Zones.
    public_subnet_ids  = set(string)
    security_group_ids = set(string)
    target_instance_id = string

    # Set to false when Auto Scaling registers targets.
    attach_instance = optional(bool, true)
    certificate_arn = optional(string)
    dns_alias = optional(object({
      name    = string
      zone_id = string
    }))
    target_port       = number
    health_check_path = optional(string, "/")
    tags              = optional(map(string), {})
  })
  nullable = false

  validation {
    condition     = var.alb.name != null && can(regex("^[a-zA-Z0-9]([a-zA-Z0-9-]{0,30}[a-zA-Z0-9])?$", var.alb.name)) && !startswith(lower(var.alb.name), "internal-")
    error_message = "Use an ALB name of up to 32 letters, digits, and hyphens. Start and end with a letter or digit and avoid the internal- prefix."
  }

  validation {
    condition     = var.alb.public_subnet_ids != null && length(var.alb.public_subnet_ids) >= 2
    error_message = "Provide at least two public subnets in separate Availability Zones."
  }

  validation {
    condition     = var.alb.security_group_ids != null && length(var.alb.security_group_ids) > 0
    error_message = "Provide at least one security group for the ALB."
  }

  validation {
    condition     = var.alb.target_port != null && var.alb.target_port >= 1 && var.alb.target_port <= 65535 && floor(var.alb.target_port) == var.alb.target_port
    error_message = "The target port must be an integer from 1 to 65535."
  }

  validation {
    condition     = startswith(var.alb.health_check_path, "/")
    error_message = "Start the health check path with a forward slash."
  }
}
