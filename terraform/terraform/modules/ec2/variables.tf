variable "ec2" {
  description = "EC2 instance, private subnet, and bootstrap settings."
  type = object({
    name                 = string
    ami_id               = string
    instance_type        = string
    subnet_id            = string
    security_group_ids   = set(string)
    iam_instance_profile = string
    user_data            = optional(string)
    tags                 = optional(map(string), {})
  })
  nullable = false

  validation {
    condition     = var.ec2.subnet_id != null
    error_message = "Specify a subnet ID for the instance."
  }

  validation {
    condition     = var.ec2.security_group_ids != null && length(var.ec2.security_group_ids) > 0
    error_message = "Specify at least one security group for the instance."
  }
}
