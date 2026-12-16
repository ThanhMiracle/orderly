variable "name" {
  description = "Name of the SNS topic."
  type        = string
}

variable "email_address" {
  description = "Optional email address that receives an SNS subscription request."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags for the SNS topic."
  type        = map(string)
  default     = {}
}
