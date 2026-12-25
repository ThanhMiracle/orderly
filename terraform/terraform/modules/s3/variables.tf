variable "s3" {
  description = "Private S3 bucket and object write settings."
  type = object({
    bucket_name   = string
    tags          = optional(map(string), {})
    force_destroy = optional(bool, true)

    # Object patterns whose writes must send If-None-Match.
    create_only_prefixes = optional(list(string), [])
  })
  nullable = false

  validation {
    condition     = var.s3.bucket_name != null && length(var.s3.bucket_name) >= 3 && length(var.s3.bucket_name) <= 63
    error_message = "The S3 bucket name must be between 3 and 63 characters."
  }
}
