variable "github_oidc_role" {
  description = "IAM role and exact GitHub Actions OIDC trust settings."
  type = object({
    permissions_boundary = optional(string)
    name                 = string
    provider_arn         = string

    # OIDC issuer hostname used as the IAM claim prefix.
    issuer_host = optional(string, "token.actions.githubusercontent.com")
    audience    = optional(string, "sts.amazonaws.com")
    subjects    = set(string)

    # Immutable GitHub IDs required alongside the subject when supplied.
    repository_ids = optional(object({
      owner      = string
      repository = string
    }))
    git_ref = optional(string)

    # Maximum role session duration in seconds.
    max_session_duration = optional(number, 3600)
    tags                 = optional(map(string), {})
  })
  nullable = false
}
