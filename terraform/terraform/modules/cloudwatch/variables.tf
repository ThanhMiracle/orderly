variable "log_group_name" {
  description = "Name of the optional CloudWatch Logs group."
  type        = string
  default     = null
}

variable "log_retention_days" {
  description = "Retention for the log group, in days."
  type        = number
  default     = 30
}

variable "alarm_action_arns" {
  description = "Targets such as SNS topics invoked when an alarm changes to ALARM."
  type        = list(string)
  default     = []
}

variable "alarms" {
  description = "Named CloudWatch alarms using either a single metric or metric math queries."
  type = map(object({
    name                = string
    comparison_operator = string
    threshold           = number
    evaluation_periods  = number
    treat_missing_data  = optional(string, "missing")
    metric = optional(object({
      namespace          = string
      name               = string
      period             = number
      statistic          = optional(string)
      extended_statistic = optional(string)
      dimensions         = optional(map(string), {})
    }))
    queries = optional(map(object({
      expression  = optional(string)
      return_data = optional(bool, false)
      metric = optional(object({
        namespace  = string
        name       = string
        period     = number
        stat       = string
        dimensions = optional(map(string), {})
      }))
    })), {})
  }))
  default = {}

  validation {
    condition = alltrue([
      for alarm in values(var.alarms) : (alarm.metric != null) != (length(alarm.queries) > 0)
    ])
    error_message = "Set either a single metric or metric math queries for each alarm."
  }
}

variable "tags" {
  description = "Tags for log groups and alarms."
  type        = map(string)
  default     = {}
}
