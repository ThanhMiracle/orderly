variable "name" {
  description = "Key alias name without the alias/ prefix."
  type        = string
}

variable "description" {
  description = "Purpose of the symmetric encryption key."
  type        = string
}

variable "tags" {
  description = "Tags for the KMS key."
  type        = map(string)
  default     = {}
}
