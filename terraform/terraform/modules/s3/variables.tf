variable "bucket_name" {
  description = "Globally unique name for the private S3 bucket."
  type        = string
  nullable    = false

  validation {
    condition     = length(var.bucket_name) >= 3 && length(var.bucket_name) <= 63
    error_message = "The S3 bucket name must be between 3 and 63 characters."
  }
}

variable "tags" {
  description = "Tags for the S3 bucket."
  type        = map(string)
  default     = {}
}

variable "force_destroy" {
  description = "Allow Terraform to delete a bucket that still contains objects."
  type        = bool
  default     = true
}

variable "create_only_prefixes" {
  description = "Object patterns whose writes must send If-None-Match."
  type        = list(string)
  default     = []
}
