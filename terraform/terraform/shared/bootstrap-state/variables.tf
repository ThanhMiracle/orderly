variable "bootstrap_account_id" {
  description = "AWS account allowed to provision this bootstrap configuration."
  type        = string
  default     = null

  validation {
    condition     = var.bootstrap_account_id == null || can(regex("^[0-9]{12}$", var.bootstrap_account_id))
    error_message = "Provide a 12-digit AWS account ID."
  }
}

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
