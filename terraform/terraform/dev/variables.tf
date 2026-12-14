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
