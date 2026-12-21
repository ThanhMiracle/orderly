variable "app_cookie_secure" {
  description = "Override the cookie Secure attribute. Defaults to true with a certificate and false with the AWS ALB DNS name."
  type        = bool
  default     = null
}

variable "app_seed_demo_data" {
  description = "Legacy release flag. New releases select seed data by environment. Keep false in production."
  type        = bool
  default     = false
  nullable    = false
}

locals {
  alb_http_only     = var.alb_certificate_arn == null
  app_cookie_secure = coalesce(var.app_cookie_secure, !local.alb_http_only)
  app_config = jsonencode({
    AWS_DEFAULT_REGION = var.aws_region
    APP_SECRET_ID      = module.database_secret.secret_arn
    SEED_SECRET_ID     = module.seed_accounts.secret_arn
    DEMO_SECRET_ID     = one(module.demo_accounts[*].secret_arn)
    SEED_ENVIRONMENT   = var.environment
    MEDIA_BUCKET       = module.media_bucket.bucket_name
    REDIS_URL          = local.redis_url
    APP_PORT           = tostring(var.alb_target_port)
    COOKIE_SECURE      = tostring(local.app_cookie_secure)
    ALLOW_HTTP         = tostring(local.alb_http_only)
    SEED_DEMO_DATA     = tostring(var.app_seed_demo_data)

    ADMIN_PASSWORD_VERSION = tostring(var.admin_password_version)
  })
}

module "app_config_secret" {
  source = "../modules/secrets-manager"

  name                    = "${var.prefix}-${var.project}-${var.environment}-${var.region_code}-app-config"
  description             = "Runtime configuration for Orderly on EC2"
  kms_key_arn             = module.database_secret_key.key_arn
  secret_string           = local.app_config
  secret_version          = 1 + parseint(substr(sha256(local.app_config), 0, 12), 16)
  recovery_window_in_days = var.secrets_recovery_window_in_days

  tags = {
    Name          = "${local.tag_prefix}-secret-${var.region_code}-app-config"
    Category      = "security"
    SensitiveData = "true"
  }
}

output "app_config_secret_arn" {
  description = "ARN of the runtime configuration secret for APP_CONFIG_SECRET_ID in GitHub Actions."
  value       = module.app_config_secret.secret_arn
}
