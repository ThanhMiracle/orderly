variable "asg" {
  description = "Auto Scaling group capacity, launch template, and instance settings."
  type = object({
    name = string

    # Defaults to the group name followed by a hyphen.
    launch_template_prefix = optional(string)
    ami_id                 = string
    instance_type          = string
    instance_profile_name  = string
    subnet_ids             = set(string)
    security_group_ids     = set(string)
    target_group_arns      = optional(set(string), [])
    capacity = object({
      min     = number
      desired = number
      max     = number
    })
    health_check_type = optional(string, "EC2")

    # Startup grace period in seconds.
    health_check_grace_period = optional(number, 600)
    wait_for_capacity_timeout = optional(string, "15m")

    # Unencoded bootstrap script to compress for EC2.
    user_data = optional(string)

    # Containerized consumers may need two hops.
    imds_hop_limit = optional(number, 1)

    # Device name and GiB size of the encrypted gp3 root volume.
    root_volume = optional(object({
      device_name = string
      size        = number
      }), {
      device_name = "/dev/xvda"
      size        = 30
    })
    tags          = optional(map(string), {})
    instance_tags = optional(map(string), {})
  })
  nullable = false

  validation {
    condition = (
      alltrue([for value in values(var.asg.capacity) : value >= 0 && value == floor(value)]) &&
      var.asg.capacity.min <= var.asg.capacity.desired && var.asg.capacity.desired <= var.asg.capacity.max
    )
    error_message = "Use nonnegative whole numbers with minimum <= desired <= maximum."
  }

  validation {
    condition     = contains(["EC2", "ELB"], var.asg.health_check_type)
    error_message = "Select EC2 or ELB health checks."
  }
}
