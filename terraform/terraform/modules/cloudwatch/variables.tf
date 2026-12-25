variable "cloudwatch" {
  description = "Optional CloudWatch log group, alarms, and alarm actions."
  type = object({
    log_group_name = optional(string)

    # Log retention in days.
    log_retention_days = optional(number, 30)

    # ARNs such as SNS topics invoked when an alarm changes to ALARM.
    alarm_action_arns = optional(list(string), [])
    alarms = optional(map(object({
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
    })), {})
    tags = optional(map(string), {})
  })
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for alarm in values(var.cloudwatch.alarms) : (alarm.metric != null) != (length(alarm.queries) > 0)
    ])
    error_message = "Set either a single metric or metric math queries for each alarm."
  }
}
