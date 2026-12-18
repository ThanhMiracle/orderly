variable "alb_certificate_arn" {
  description = "Issued ACM certificate in the ALB region."
  type        = string
  default     = null
}

variable "alb_domain" {
  description = "Hostname covered by the certificate and mapped to the ALB in DNS."
  type        = string
  default     = null
}

variable "alb_hosted_zone_id" {
  description = "Optional existing Route 53 zone in which to create the ALB alias."
  type        = string
  default     = null
}

variable "alert_email" {
  description = "Optional email subscriber for deployment and CloudWatch alerts."
  type        = string
  default     = null
}

variable "fleet_size" {
  description = "Fixed ASG capacity during the initial rolling deployment rollout."
  type        = number
  default     = 2

  validation {
    condition     = var.fleet_size >= 2 && var.fleet_size == floor(var.fleet_size)
    error_message = "Use at least two instances."
  }
}

variable "min_serving_targets" {
  description = "Minimum number of healthy targets proven to handle traffic during deployment."
  type        = number
  default     = 1

  validation {
    condition     = var.min_serving_targets >= 1 && var.min_serving_targets == floor(var.min_serving_targets)
    error_message = "Use a positive whole number."
  }
}

variable "state_environment" {
  description = "Environment selected by the CLI when configuring the S3 backend key."
  type        = string
  default     = "dev"
}

locals {
  rolling          = var.environment != "dev"
  release_enabled  = local.github_deploy_enabled || local.rolling
  release_bucket   = "${local.tag_prefix}-${local.aws_account}-${var.aws_region}-releases"
  release_arn      = one(module.release_bucket[*].bucket_arn)
  release_registry = "${local.aws_account}.dkr.ecr.${var.aws_region}.amazonaws.com"
  image_prefix     = "${local.release_registry}/${local.tag_prefix}"
  fleet_name       = "${local.ec2_name}-asg"
  fleet_tag        = "OrderlyFleet"
  log_group        = "/orderly/${local.tag_prefix}"
}

resource "terraform_data" "delivery_settings" {
  lifecycle {
    precondition {
      condition     = terraform.workspace == "default" && var.environment == var.state_environment
      error_message = "Use the default workspace and ensure the tfvars environment matches the selected backend environment."
    }

    precondition {
      condition     = (var.alb_certificate_arn == null) == (var.alb_domain == null) && (var.alb_hosted_zone_id == null || var.alb_domain != null)
      error_message = "Supply both alb_certificate_arn and alb_domain for HTTPS."
    }

    precondition {
      condition = !local.rolling || (
        length(var.subnets) >= 2 && var.ec2_install_docker && var.nat_gateway_enabled &&
        local.github_deploy_enabled && var.db_backup_retention_period > 0 &&
        var.min_serving_targets < var.fleet_size
      )
      error_message = "Rolling CD requires two AZs, Docker, NAT, OIDC, RDS backup and spare compute capacity."
    }

    precondition {
      condition     = !local.rolling || local.app_cookie_secure != local.alb_http_only
      error_message = "The cookie Secure setting must match the ALB listener protocol. Omit app_cookie_secure to select it automatically."
    }

    precondition {
      condition     = var.environment != "production" || !var.app_seed_demo_data
      error_message = "Demo seeding is forbidden in production."
    }
  }
}

module "delivery_alerts" {
  source = "../modules/sns"
  count  = local.release_enabled ? 1 : 0

  name          = "${local.tag_prefix}-deployment"
  email_address = var.alert_email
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
    AWS_REGION            = var.aws_region
    AWS_PUBLISH_ROLE_ARN  = module.github_publish[0].arn
    RELEASE_BUCKET        = local.release_bucket
    ECR_REPOSITORY_PREFIX = local.image_prefix
  } : null
}

output "github_deploy_variables" {
  description = "Settings for the GitHub Environment matching environment."
  value = local.github_deploy_enabled ? merge({
    AWS_REGION            = var.aws_region
    RELEASE_BUCKET        = local.release_bucket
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
    MIN_SERVING_TARGETS = tostring(var.min_serving_targets)
    } : {
    EC2_INSTANCE_ID = module.ec2[0].instance_id
  }) : null
}
