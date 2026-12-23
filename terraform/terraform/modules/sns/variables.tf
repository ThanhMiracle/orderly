variable "sns" {
  description = "SNS topic and optional email subscription."
  type = object({
    name          = string
    email_address = optional(string)
    tags          = optional(map(string), {})
  })
  nullable = false
}
