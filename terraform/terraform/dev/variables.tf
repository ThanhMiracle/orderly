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
    condition     = contains(["dev", "staging", "production"], var.common.environment)
    error_message = "Choose dev, staging, or production."
  }
}
