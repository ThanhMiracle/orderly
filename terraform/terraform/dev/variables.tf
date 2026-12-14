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
