variable "alb_5xx_threshold_percent" {
  description = "Maximum percentage of ALB and target 5xx responses during rollout."
  type        = number
  default     = 1
}

variable "alb_p95_threshold_seconds" {
  description = "Maximum p95 target response time during rollout."
  type        = number
  default     = 0.5
}

locals {
  alb_dimensions = {
    LoadBalancer = module.alb.arn_suffix
    TargetGroup  = module.alb.target_group_arn_suffix
  }

  rollout_alarms = {
    healthy = {
      name                = "${local.tag_prefix}-alb-healthy"
      comparison_operator = "LessThanThreshold"
      threshold           = var.min_serving_targets
      evaluation_periods  = 2
      treat_missing_data  = "breaching"
      metric = {
        namespace  = "AWS/ApplicationELB"
        name       = "HealthyHostCount"
        period     = 60
        statistic  = "Minimum"
        dimensions = local.alb_dimensions
      }
    }
    latency = {
      name                = "${local.tag_prefix}-alb-latency"
      comparison_operator = "GreaterThanThreshold"
      threshold           = var.alb_p95_threshold_seconds
      evaluation_periods  = 2
      treat_missing_data  = "notBreaching"
      metric = {
        namespace          = "AWS/ApplicationELB"
        name               = "TargetResponseTime"
        period             = 60
        extended_statistic = "p95"
        dimensions         = local.alb_dimensions
      }
    }
    errors = {
      name                = "${local.tag_prefix}-alb-5xx"
      comparison_operator = "GreaterThanThreshold"
      threshold           = var.alb_5xx_threshold_percent
      evaluation_periods  = 2
      treat_missing_data  = "notBreaching"
      queries = merge({
        rate = {
          expression  = "100 * (FILL(target,0) + FILL(alb,0)) / MAX([FILL(requests,0) + FILL(alb,0),TIME_SERIES(1)])"
          return_data = true
        }
        }, {
        for key, metric_name in {
          requests = "RequestCount"
          target   = "HTTPCode_Target_5XX_Count"
          alb      = "HTTPCode_ELB_5XX_Count"
          } : key => {
          metric = {
            namespace  = "AWS/ApplicationELB"
            name       = metric_name
            period     = 60
            stat       = "Sum"
            dimensions = { LoadBalancer = module.alb.arn_suffix }
          }
        }
      })
    }
  }
}

module "delivery_monitoring" {
  source = "../modules/cloudwatch"
  count  = local.release_enabled ? 1 : 0

  log_group_name    = local.log_group
  alarm_action_arns = [module.delivery_alerts[0].arn]
  alarms            = { for name, alarm in local.rollout_alarms : name => alarm if local.rolling }
}

moved {
  from = aws_cloudwatch_log_group.delivery[0]
  to   = module.delivery_monitoring[0].aws_cloudwatch_log_group.this[0]
}

moved {
  from = aws_cloudwatch_metric_alarm.rollout["healthy"]
  to   = module.delivery_monitoring[0].aws_cloudwatch_metric_alarm.this["healthy"]
}

moved {
  from = aws_cloudwatch_metric_alarm.rollout["latency"]
  to   = module.delivery_monitoring[0].aws_cloudwatch_metric_alarm.this["latency"]
}

moved {
  from = aws_cloudwatch_metric_alarm.http_errors[0]
  to   = module.delivery_monitoring[0].aws_cloudwatch_metric_alarm.this["errors"]
}
