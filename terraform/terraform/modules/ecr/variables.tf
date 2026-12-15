variable "force_delete" {
  description = "Allow deletion of ECR repositories containing images."
  type        = bool
  default     = false
  nullable    = false
}

variable "repository_names" {
  description = "Private ECR repository names keyed by stable identifiers used in the outputs."
  type        = map(string)
  nullable    = false

  validation {
    condition     = length(distinct(values(var.repository_names))) == length(var.repository_names)
    error_message = "Each ECR repository must have a unique name."
  }
}

variable "role_access" {
  description = "Inline policies for existing IAM roles. Each role can pull from all repositories in this module and optionally push."
  type = map(object({
    role_name   = string
    policy_name = string
    allow_push  = optional(bool, false)
  }))
  default  = {}
  nullable = false

  validation {
    condition     = length(var.role_access) == 0 || length(var.repository_names) > 0
    error_message = "Supply at least one repository when granting role access."
  }
}

variable "tags" {
  description = "Tags applied to each repository."
  type        = map(string)
  default     = null
}
