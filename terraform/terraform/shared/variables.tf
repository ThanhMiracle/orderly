variable "common" {
  description = "AWS region, resource naming, environment, and ownership tags."
  type = object({
    aws_region    = string
    region_code   = string
    prefix        = string
    project       = string
    environment   = string
    cost_center   = string
    product_owner = string
    contact_email = string
  })
  nullable = false

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.common.prefix))
    error_message = "Use lowercase letters, digits and single hyphens."
  }

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.common.project))
    error_message = "Use lowercase letters, digits and single hyphens."
  }

  validation {
    condition     = var.common.environment == "shared"
    error_message = "This root uses the shared environment and its corresponding state."
  }
}

variable "budget" {
  description = "Account-level monthly budget and alert settings."
  type = object({
    amount_usd        = optional(number, 20)
    alert_emails      = list(string)
    actual_thresholds = optional(set(number), [50, 80, 100])
  })
  nullable = false

  validation {
    condition     = var.budget.amount_usd > 0
    error_message = "The budget must be greater than zero."
  }

  validation {
    condition = length(var.budget.alert_emails) > 0 && length(var.budget.alert_emails) <= 10 && alltrue([
      for email in var.budget.alert_emails : can(regex("^[^@ ]+@[^@ ]+\\.[^@ ]+$", email))
    ])
    error_message = "Provide between 1 and 10 valid email addresses."
  }

  validation {
    condition     = length(var.budget.actual_thresholds) > 0 && length(var.budget.actual_thresholds) <= 4 && alltrue([for t in var.budget.actual_thresholds : t > 0 && t <= 100])
    error_message = "Provide 1-4 actual cost thresholds between 0 and 100 percent."
  }
}
