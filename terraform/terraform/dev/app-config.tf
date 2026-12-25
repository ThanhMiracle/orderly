variable "app" {
  description = "Runtime cookie and demo seeding settings."
  type = object({
    cookie_secure  = optional(bool)
    seed_demo_data = optional(bool, false)
  })
  default  = {}
  nullable = false
}

locals {
  alb_http_only     = var.alb.certificate_arn == null
  app_cookie_secure = coalesce(var.app.cookie_secure, !local.alb_http_only)
  app_config = jsonencode({
    AWS_DEFAULT_REGION = var.common.aws_region
    APP_SECRET_ID      = module.database_secret.secret_arn
    SEED_SECRET_ID     = module.seed_accounts.secret_arn
    DEMO_SECRET_ID     = one(module.demo_accounts[*].secret_arn)
    SEED_ENVIRONMENT   = var.common.environment
    MEDIA_BUCKET       = module.media_bucket.bucket_name
    REDIS_URL          = local.redis_url
    APP_PORT           = tostring(var.alb.target_port)
    COOKIE_SECURE      = tostring(local.app_cookie_secure)
    ALLOW_HTTP         = tostring(local.alb_http_only)
    SEED_DEMO_DATA     = tostring(var.app.seed_demo_data)

    ADMIN_PASSWORD_VERSION = tostring(var.secrets_manager.admin_password_version)
  })
}

module "app_config_secret" {
  source = "../modules/secrets-manager"

  secrets_manager = {
    name                    = "${var.common.prefix}-${var.common.project}-${var.common.environment}-${var.common.region_code}-app-config"
    description             = "Runtime configuration for Orderly on EC2"
    kms_key_arn             = module.database_secret_key.key_arn
    secret_version          = 1 + parseint(substr(sha256(local.app_config), 0, 12), 16)
    recovery_window_in_days = var.secrets_manager.recovery_window_in_days

    tags = {
      Name          = "${local.tag_prefix}-secret-${var.common.region_code}-app-config"
      Category      = "security"
      SensitiveData = "true"
    }
  }

  secret_string = local.app_config
}

output "app_config_secret_arn" {
  description = "ARN of the runtime configuration secret for APP_CONFIG_SECRET_ID in GitHub Actions."
  value       = module.app_config_secret.secret_arn
}
