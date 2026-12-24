variable "asg" {
  description = "Rolling fleet capacity and minimum serving targets."
  type = object({
    size                = optional(number, 2)
    min_serving_targets = optional(number, 1)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.asg.size >= 2 && var.asg.size == floor(var.asg.size)
    error_message = "Use at least two instances."
  }

  validation {
    condition     = var.asg.min_serving_targets >= 1 && var.asg.min_serving_targets == floor(var.asg.min_serving_targets)
    error_message = "Use a positive whole number."
  }
}

variable "delivery" {
  description = "Application delivery settings."
  type = object({
    enabled = optional(bool)
  })
  default  = {}
  nullable = false
}

variable "sns" {
  description = "Email subscription for deployment alerts."
  type = object({
    email_address = optional(string)
  })
  default  = {}
  nullable = false
}

variable "state_environment" {
  description = "Environment selected by the CLI when configuring the S3 backend key."
  type        = string
  default     = "dev"
}

locals {
  rolling          = var.common.environment != "dev"
  release_enabled  = local.rolling || coalesce(var.delivery.enabled, var.github_oidc_role.repository != null)
  release_registry = "${local.aws_account}.dkr.ecr.${var.common.aws_region}.amazonaws.com"
  image_prefix     = "${local.release_registry}/${local.tag_prefix}"
  fleet_name       = "${local.ec2_name}-asg"
  fleet_tag        = "OrderlyFleet"
  log_group        = "/orderly/${local.tag_prefix}"
}

resource "terraform_data" "delivery_settings" {
  lifecycle {
    precondition {
      condition     = terraform.workspace == "default" && var.common.environment == var.state_environment
      error_message = "Use the default workspace and ensure the tfvars environment matches the selected backend environment."
    }

    precondition {
      condition     = (var.alb.certificate_arn == null) == (var.alb.domain == null) && (var.alb.hosted_zone_id == null || var.alb.domain != null)
      error_message = "Supply both alb.certificate_arn and alb.domain for HTTPS."
    }

    precondition {
      condition     = !local.release_enabled || var.github_oidc_role.repository != null
      error_message = "Set github_oidc_role.repository for application delivery."
    }

    precondition {
      condition = !local.rolling || (
        length(local.network_subnets) >= 2 && var.ec2.install_docker && var.nat_gateway.enabled &&
        (
          var.common.environment != "production" ||
          var.rds.backup_retention_period > 0
        ) &&
        var.asg.min_serving_targets < var.asg.size
      )
      error_message = "Rolling CD requires two AZs, Docker, NAT, OIDC, RDS backup and spare compute capacity."
    }

    precondition {
      condition     = !local.rolling || local.app_cookie_secure != local.alb_http_only
      error_message = "The cookie Secure setting must match the ALB listener protocol. Omit app.cookie_secure to select it automatically."
    }

    precondition {
      condition     = var.common.environment != "production" || !var.app.seed_demo_data
      error_message = "Demo seeding is forbidden in production."
    }
  }
}

module "delivery_alerts" {
  source = "../modules/sns"
  count  = local.release_enabled ? 1 : 0

  sns = {
    name          = "${local.tag_prefix}-deployment"
    email_address = var.sns.email_address
  }
}

moved {
  from = aws_sns_topic.delivery[0]
  to   = module.delivery_alerts[0].aws_sns_topic.this
}

moved {
  from = aws_sns_topic_subscription.delivery[0]
  to   = module.delivery_alerts[0].aws_sns_topic_subscription.email[0]
}

output "github_publish_variables" {
  description = "Variables for the publish-<environment> GitHub Environment."
  value = local.github_deploy_enabled ? {
    AWS_REGION            = var.common.aws_region
    AWS_PUBLISH_ROLE_ARN  = module.github_publish[0].arn
    ECR_REPOSITORY_PREFIX = local.image_prefix
  } : null
}

output "github_deploy_variables" {
  description = "Settings for the GitHub Environment matching environment."
  value = local.github_deploy_enabled ? merge({
    AWS_REGION            = var.common.aws_region
    ECR_REPOSITORY_PREFIX = local.image_prefix
    AWS_DEPLOY_ROLE_ARN   = module.github_deploy[0].arn
    APP_CONFIG_SECRET_ID  = module.app_config_secret.secret_arn
    ALB_URL               = local.alb_url
    LOG_GROUP             = module.delivery_monitoring[0].log_group_name
    ALERT_TOPIC_ARN       = module.delivery_alerts[0].arn
    }, local.rolling ? {
    ASG_NAME            = module.fleet[0].name
    TARGET_GROUP_ARN    = module.alb.target_group_arn
    DB_IDENTIFIER       = local.db_identifier
    ROLLOUT_ALARMS      = join(",", sort(values(module.delivery_monitoring[0].alarm_names)))
    MIN_SERVING_TARGETS = tostring(var.asg.min_serving_targets)
    } : {
    EC2_INSTANCE_ID = module.ec2[0].instance_id
  }) : null
}
