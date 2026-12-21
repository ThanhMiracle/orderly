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
    condition     = contains(["dev", "staging", "production"], var.environment)
    error_message = "Choose dev, staging, or production."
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

variable "secrets_recovery_window_in_days" {
  description = "Recovery window before permanent secret deletion."
  type        = number
  default     = 30
  nullable    = false

  validation {
    condition = (
      var.secrets_recovery_window_in_days == 0 ||
      (
        var.secrets_recovery_window_in_days >= 7 &&
        var.secrets_recovery_window_in_days <= 30 &&
        floor(var.secrets_recovery_window_in_days) == var.secrets_recovery_window_in_days
      )
    )

    error_message = "Recovery window must be 0 or an integer between 7 and 30."
  }
}
