variable "secrets_manager" {
  description = "Secrets Manager secret metadata, encryption, and version settings."
  type = object({
    name        = string
    description = string
    kms_key_arn = string

    # Increment when updating the secret contents.
    secret_version = number
    tags           = optional(map(string), {})

    # Number of days before permanent secret deletion.
    recovery_window_in_days = optional(number, 7)
  })
  nullable = false

  validation {
    condition     = var.secrets_manager.kms_key_arn != null
    error_message = "Specify the KMS key ARN for the secret."
  }

  validation {
    condition     = var.secrets_manager.secret_version != null && var.secrets_manager.secret_version >= 1 && floor(var.secrets_manager.secret_version) == var.secrets_manager.secret_version
    error_message = "The secret version must be a positive integer."
  }

  validation {
    condition = (
      var.secrets_manager.recovery_window_in_days == 0 ||
      (
        var.secrets_manager.recovery_window_in_days >= 7 &&
        var.secrets_manager.recovery_window_in_days <= 30
      )
    )
    error_message = "Recovery window must be 0 or between 7 and 30 days."
  }
}

variable "secret_string" {
  description = "Secret contents supplied through a write-only argument."
  type        = string
  sensitive   = true
  ephemeral   = true
  nullable    = false
}
