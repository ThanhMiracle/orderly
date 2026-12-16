variable "name" {
  description = "Name of the Auto Scaling group."
  type        = string
}

variable "launch_template_prefix" {
  description = "Optional launch template name prefix. Defaults to the group name followed by a hyphen."
  type        = string
  default     = null
}

variable "ami_id" {
  description = "AMI ID for instances in the launch template."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type."
  type        = string
}

variable "instance_profile_name" {
  description = "IAM instance profile for fleet instances."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnet IDs for the fleet."
  type        = set(string)
}

variable "security_group_ids" {
  description = "Security groups attached to each instance."
  type        = set(string)
}

variable "target_group_arns" {
  description = "Load balancer target groups managed by Auto Scaling."
  type        = set(string)
  default     = []
}

variable "capacity" {
  description = "Minimum, desired and maximum instance counts."
  type = object({
    min     = number
    desired = number
    max     = number
  })

  validation {
    condition = (
      alltrue([for value in values(var.capacity) : value >= 0 && value == floor(value)]) &&
      var.capacity.min <= var.capacity.desired && var.capacity.desired <= var.capacity.max
    )
    error_message = "Use nonnegative whole numbers with minimum <= desired <= maximum."
  }
}

variable "health_check_type" {
  description = "Health check type used by Auto Scaling."
  type        = string
  default     = "EC2"

  validation {
    condition     = contains(["EC2", "ELB"], var.health_check_type)
    error_message = "Select EC2 or ELB health checks."
  }
}

variable "health_check_grace_period" {
  description = "Startup grace period in seconds."
  type        = number
  default     = 600
}

variable "wait_for_capacity_timeout" {
  description = "How long Terraform waits for the requested ASG capacity."
  type        = string
  default     = "15m"
}

variable "user_data" {
  description = "Unencoded bootstrap script to compress for EC2."
  type        = string
  default     = null
}

variable "imds_hop_limit" {
  description = "IMDSv2 response hop limit. Containerized consumers may need two hops."
  type        = number
  default     = 1
}

variable "root_volume" {
  description = "Device name and GiB size of the encrypted gp3 root volume."
  type = object({
    device_name = string
    size        = number
  })
  default = {
    device_name = "/dev/xvda"
    size        = 30
  }
}

variable "tags" {
  description = "Tags for the launch template."
  type        = map(string)
  default     = {}
}

variable "instance_tags" {
  description = "Tags propagated to instances by Auto Scaling."
  type        = map(string)
  default     = {}
}
