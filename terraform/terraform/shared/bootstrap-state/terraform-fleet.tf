# The staging and production workload roots deploy an Auto Scaling group.
locals {
  ci_rolling      = contains(["staging", "production"], local.ci_apply_environment)
  ci_fleet_arn    = "${local.ci_arn_prefix}:autoscaling:${local.ci_dev_account}:autoScalingGroup:*:autoScalingGroupName/${local.ci_dev_ec2_name}-asg"
  ci_template_arn = "${local.ci_dev_ec2}:launch-template/*"
  ci_alarm_prefix = "${local.ci_arn_prefix}:cloudwatch:${local.ci_dev_account}:alarm:${local.ci_dev_prefix}-alb"

  ci_fleet_statements = [
    {
      Effect = "Allow"
      Action = [
        "autoscaling:CreateAutoScalingGroup", "autoscaling:UpdateAutoScalingGroup",
        "autoscaling:DeleteAutoScalingGroup", "autoscaling:CreateOrUpdateTags", "autoscaling:DeleteTags",
        "autoscaling:AttachLoadBalancerTargetGroups", "autoscaling:DetachLoadBalancerTargetGroups",
        "autoscaling:SetDesiredCapacity",
      ]
      Resource = local.ci_fleet_arn
    },
    {
      Effect    = "Allow"
      Action    = ["ec2:CreateLaunchTemplate", "ec2:CreateTags"]
      Resource  = local.ci_template_arn
      Condition = local.ci_dev_request_tag
    },
    {
      Effect = "Allow"
      Action = [
        "ec2:CreateLaunchTemplateVersion", "ec2:DeleteLaunchTemplateVersions",
        "ec2:DeleteLaunchTemplate", "ec2:ModifyLaunchTemplate", "ec2:RunInstances",
      ]
      Resource  = local.ci_template_arn
      Condition = local.ci_dev_resource_tag
    },
    {
      Effect   = "Allow"
      Action   = ["cloudwatch:PutMetricAlarm", "cloudwatch:DeleteAlarms", "cloudwatch:TagResource", "cloudwatch:UntagResource"]
      Resource = [for suffix in ["healthy", "latency", "5xx"] : "${local.ci_alarm_prefix}-${suffix}"]
    },
    {
      Effect    = "Allow"
      Action    = "iam:CreateServiceLinkedRole"
      Resource  = "${local.ci_dev_iam}:role/aws-service-role/autoscaling.amazonaws.com/AWSServiceRoleForAutoScaling"
      Condition = { StringEquals = { "iam:AWSServiceName" = "autoscaling.amazonaws.com" } }
    }
  ]

  ci_fleet_boundary = [
    {
      Effect   = "Allow"
      Action   = ["autoscaling:DescribeAutoScalingGroups", "cloudwatch:DescribeAlarms", "elasticloadbalancing:DescribeTargetHealth"]
      Resource = "*"
    },
    {
      Effect   = "Allow"
      Action   = "rds:DescribeDBInstances"
      Resource = "${local.ci_arn_prefix}:rds:${local.ci_dev_account}:db:${local.ci_dev_db_name}"
    },
    {
      Effect   = "Allow"
      Action   = ["elasticloadbalancing:DeregisterTargets", "elasticloadbalancing:RegisterTargets"]
      Resource = "${local.ci_dev_elb}:targetgroup/${local.ci_dev_alb_name}/*"
    }
  ]
}
