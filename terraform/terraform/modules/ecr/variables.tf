variable "ecr" {
  description = "Private ECR repositories and access for existing IAM roles."
  type = object({
    force_delete = optional(bool, false)

    # Repository names keyed by stable identifiers used in the outputs.
    repository_names = map(string)

    # Each existing role can pull from all repositories and optionally push.
    role_access = optional(map(object({
      role_name   = string
      policy_name = string
      allow_push  = optional(bool, false)
    })), {})
    tags = optional(map(string))
  })
  nullable = false

  validation {
    condition     = var.ecr.repository_names != null && length(distinct(values(var.ecr.repository_names))) == length(var.ecr.repository_names)
    error_message = "Each ECR repository must have a unique name."
  }

  validation {
    condition     = length(var.ecr.role_access) == 0 || var.ecr.repository_names == null || length(var.ecr.repository_names) > 0
    error_message = "Supply at least one repository when granting role access."
  }
}
