variable "name" {
  description = "Name of the IAM role."
  type        = string
}

variable "provider_arn" {
  description = "ARN of an existing GitHub Actions OIDC provider."
  type        = string
}

variable "issuer_host" {
  description = "OIDC issuer hostname used as the IAM claim prefix."
  type        = string
  default     = "token.actions.githubusercontent.com"
}

variable "audience" {
  description = "Exact audience required in the OIDC token."
  type        = string
  default     = "sts.amazonaws.com"
}

variable "subject" {
  description = "Exact GitHub OIDC subject for the trusted repository and environment."
  type        = string
}

variable "max_session_duration" {
  description = "Maximum role session duration in seconds."
  type        = number
  default     = 3600
}

variable "tags" {
  description = "Tags for the IAM role."
  type        = map(string)
  default     = {}
}
