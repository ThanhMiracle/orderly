variable "aws_region" {
  description = "AWS region for resources."
  type        = string
}

variable "region_code" {
  description = "Short region code used in Name tags."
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
    condition     = var.environment == "shared"
    error_message = "This root uses the shared environment and its corresponding state."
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

variable "budget_amount_usd" {
  description = "Monthly account-level budget in USD."
  type        = number
  default     = 20

  validation {
    condition     = var.budget_amount_usd > 0
    error_message = "The budget must be greater than zero."
  }
}

variable "budget_alert_emails" {
  description = "Email addresses to receive budget notifications."
  type        = list(string)

  validation {
    condition = length(var.budget_alert_emails) > 0 && length(var.budget_alert_emails) <= 10 && alltrue([
      for email in var.budget_alert_emails : can(regex("^[^@ ]+@[^@ ]+\\.[^@ ]+$", email))
    ])
    error_message = "Provide between 1 and 10 valid email addresses."
  }
}

variable "budget_actual_thresholds" {
  description = "Actual cost notification thresholds as percentages."
  type        = set(number)
  default     = [50, 80, 100]

  validation {
    condition     = length(var.budget_actual_thresholds) > 0 && length(var.budget_actual_thresholds) <= 4 && alltrue([for t in var.budget_actual_thresholds : t > 0 && t <= 100])
    error_message = "Provide 1-4 actual cost thresholds between 0 and 100 percent."
  }
}
