terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 6.0.0"
    }
  }
}

resource "aws_cloudwatch_log_group" "this" {
  count             = var.cloudwatch.log_group_name == null ? 0 : 1
  name              = var.cloudwatch.log_group_name
  retention_in_days = var.cloudwatch.log_retention_days
  tags              = var.cloudwatch.tags
}

resource "aws_cloudwatch_metric_alarm" "this" {
  for_each = var.cloudwatch.alarms

  alarm_name          = each.value.name
  comparison_operator = each.value.comparison_operator
  threshold           = each.value.threshold
  evaluation_periods  = each.value.evaluation_periods
  treat_missing_data  = each.value.treat_missing_data
  alarm_actions       = var.cloudwatch.alarm_action_arns
  namespace           = each.value.metric == null ? null : each.value.metric.namespace
  metric_name         = each.value.metric == null ? null : each.value.metric.name
  statistic           = each.value.metric == null ? null : each.value.metric.statistic
  extended_statistic  = each.value.metric == null ? null : each.value.metric.extended_statistic
  period              = each.value.metric == null ? null : each.value.metric.period
  dimensions          = each.value.metric == null ? null : each.value.metric.dimensions
  tags                = var.cloudwatch.tags

  dynamic "metric_query" {
    for_each = each.value.queries
    content {
      id          = metric_query.key
      expression  = metric_query.value.expression
      return_data = metric_query.value.return_data

      dynamic "metric" {
        for_each = metric_query.value.metric[*]
        content {
          namespace   = metric.value.namespace
          metric_name = metric.value.name
          period      = metric.value.period
          stat        = metric.value.stat
          dimensions  = metric.value.dimensions
        }
      }
    }
  }
}
