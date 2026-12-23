variable "kms" {
  description = "Symmetric KMS key and alias settings."
  type = object({
    # Key alias name without the alias/ prefix.
    name        = string
    description = string
    tags        = optional(map(string), {})
  })
  nullable = false
}
