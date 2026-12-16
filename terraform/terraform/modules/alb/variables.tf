variable "name" {
  description = "Name of the Application Load Balancer and target group."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-zA-Z0-9]([a-zA-Z0-9-]{0,30}[a-zA-Z0-9])?$", var.name)) && !startswith(lower(var.name), "internal-")
    error_message = "Use an ALB name of up to 32 letters, digits, and hyphens. Start and end with a letter or digit and avoid the internal- prefix."
  }
}

variable "vpc_id" {
  description = "ID of the VPC containing the load balancer and its target."
  type        = string
}

variable "public_subnet_ids" {
  description = "Public subnet IDs in at least two Availability Zones for the internet-facing ALB."
  type        = set(string)
  nullable    = false

  validation {
    condition     = length(var.public_subnet_ids) >= 2
    error_message = "Provide at least two public subnets in separate Availability Zones."
  }
}

variable "security_group_ids" {
  description = "Security group IDs to attach to the Application Load Balancer."
  type        = set(string)
  nullable    = false

  validation {
    condition     = length(var.security_group_ids) > 0
    error_message = "Provide at least one security group for the ALB."
  }
}

variable "target_instance_id" {
  description = "EC2 instance ID to register as the HTTP target."
  type        = string
}

variable "attach_instance" {
  description = "Attach a standalone EC2 target. Disable when Auto Scaling manages registration."
  type        = bool
  default     = true
}

variable "certificate_arn" {
  description = "ACM certificate ARN for the HTTPS listener."
  type        = string
  default     = null
}

variable "dns_alias" {
  description = "Optional hostname and hosted zone in Route 53 for the load balancer."
  type = object({
    name    = string
    zone_id = string
  })
  default = null
}

variable "target_port" {
  description = "TCP port on the EC2 instance serving HTTP."
  type        = number
  nullable    = false

  validation {
    condition     = var.target_port >= 1 && var.target_port <= 65535 && floor(var.target_port) == var.target_port
    error_message = "The target port must be an integer from 1 to 65535."
  }
}

variable "health_check_path" {
  description = "Path on the HTTP target that returns 200 when the application is ready."
  type        = string
  default     = "/"
  nullable    = false

  validation {
    condition     = startswith(var.health_check_path, "/")
    error_message = "Start the health check path with a forward slash."
  }
}

variable "tags" {
  description = "Tags for the load balancer, listener and target group."
  type        = map(string)
  default     = {}
}
