variable "name" {
  description = "Name of the EC2 instance."
  type        = string
}

variable "ami_id" {
  description = "AMI ID in the instance region."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type compatible with the AMI."
  type        = string
}

variable "subnet_id" {
  description = "ID of the private subnet for the instance."
  type        = string
  nullable    = false
}

variable "security_group_ids" {
  description = "Security group IDs from the subnet's VPC."
  type        = set(string)
  nullable    = false

  validation {
    condition     = length(var.security_group_ids) > 0
    error_message = "Specify at least one security group for the instance."
  }
}

variable "iam_instance_profile" {
  description = "Name of the IAM instance profile to attach."
  type        = string
}

variable "user_data" {
  description = "Optional EC2 user data to run at first launch."
  type        = string
  default     = null
}

variable "tags" {
  description = "Common tags for the instance and its root volume."
  type        = map(string)
  default     = {}
}
