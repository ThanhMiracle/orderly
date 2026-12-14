variable "name" {
  description = "Name of the Secrets Manager secret."
  type        = string
}

variable "description" {
  description = "Purpose of the secret."
  type        = string
}

variable "kms_key_arn" {
  description = "ARN of the KMS key used to encrypt the secret."
  type        = string
  nullable    = false
}

variable "secret_string" {
  description = "Secret contents supplied through a write-only argument."
  type        = string
  sensitive   = true
  ephemeral   = true
  nullable    = false
}

variable "secret_version" {
  description = "Change this number when updating the secret contents."
  type        = number
  nullable    = false

  validation {
    condition     = var.secret_version >= 1 && floor(var.secret_version) == var.secret_version
    error_message = "The secret version must be a positive integer."
  }
}

variable "tags" {
  description = "Tags for the Secrets Manager secret."
  type        = map(string)
  default     = {}
}
