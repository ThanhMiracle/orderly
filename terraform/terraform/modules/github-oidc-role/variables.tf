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

variable "subjects" {
  description = "Exact GitHub OIDC subjects for the trusted repository and environment."
  type        = set(string)
}

variable "repository_ids" {
  description = "Optional immutable GitHub IDs required alongside the subject."
  type = object({
    owner      = string
    repository = string
  })
  default = null
}

variable "git_ref" {
  description = "Optional exact Git ref required in the GitHub OIDC token."
  type        = string
  default     = null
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
