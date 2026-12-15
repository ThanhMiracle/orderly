variable "app_cookie_secure" {
  description = "Require HTTPS for Orderly session cookies."
  type        = bool
  default     = true
  nullable    = false
}

variable "app_seed_demo_data" {
  description = "Seed demo data on deployment when the menu is empty."
  type        = bool
  default     = false
  nullable    = false
}

locals {
  redis_url = "rediss://${module.elasticache.primary_endpoint}:${module.elasticache.port}/0"
  app_config = jsonencode({
    AWS_DEFAULT_REGION = var.aws_region
    APP_SECRET_ID      = module.database_secret.secret_arn
    MEDIA_BUCKET       = module.media_bucket.bucket_name
    REDIS_URL          = local.redis_url
    APP_PORT           = tostring(var.alb_target_port)
    COOKIE_SECURE      = tostring(var.app_cookie_secure)
    SEED_DEMO_DATA     = tostring(var.app_seed_demo_data)
  })
}

module "app_config_secret" {
  source = "../modules/secrets-manager"

  name           = "${var.prefix}-${var.project}-${var.environment}-${var.region_code}-app-config"
  description    = "Runtime configuration for Orderly on EC2"
  kms_key_arn    = module.database_secret_key.key_arn
  secret_string  = local.app_config
  secret_version = 1 + parseint(substr(sha256(local.app_config), 0, 12), 16)
  tags = {
    Name          = "${local.tag_prefix}-secret-${var.region_code}-app-config"
    Category      = "security"
    SensitiveData = "true"
  }
}
