locals {
  db_connection_target = "${module.rds.address}:${module.rds.port}/${urlencode(var.db_name)}?sslmode=require"

  # Refresh the write-only secret when its format, connection target, or password revision changes.
  db_secret_version = 1 + parseint(substr(sha256(jsonencode([
    "database_url_only",
    local.db_connection_target,
    var.db_username,
    var.db_password_version,
  ])), 0, 12), 16)
}

variable "admin_password" {
  description = "Password for admin@orderly.vn, supplied in the environment's .tfvars.secret file."
  type        = string
  sensitive   = true
  ephemeral   = true
  nullable    = false

  validation {
    condition     = length(var.admin_password) >= 16 && length(var.admin_password) <= 128 && trimspace(var.admin_password) != ""
    error_message = "admin_password must contain 16 to 128 characters and cannot be blank."
  }
}

variable "admin_password_version" {
  description = "Increment in the non-secret .tfvars file when changing admin_password."
  type        = number
  default     = 1
  nullable    = false

  validation {
    condition     = var.admin_password_version >= 1 && var.admin_password_version <= 2147483647 && floor(var.admin_password_version) == var.admin_password_version
    error_message = "admin_password_version must be an integer between 1 and 2147483647."
  }
}

# Keep the demo passwords stable across changes to the admin password.
locals {
  seed_demo_accounts = contains(["dev", "staging"], var.environment)
}

ephemeral "aws_secretsmanager_random_password" "seed" {
  for_each = local.seed_demo_accounts ? toset(["staff", "customer"]) : toset([])

  password_length = 32
}

module "seed_accounts" {
  source = "../modules/secrets-manager"

  name                    = "${local.tag_prefix}-${var.region_code}-seed-accounts"
  description             = "Orderly administrator password for ${var.environment}"
  kms_key_arn             = module.database_secret_key.key_arn
  recovery_window_in_days = var.secrets_recovery_window_in_days

  secret_string = jsonencode({
    admin   = var.admin_password
    version = var.admin_password_version
  })

  # Revision 1 belonged to the previous randomly generated admin password.
  secret_version = 1 + var.admin_password_version

  tags = {
    Name          = "${local.tag_prefix}-secret-${var.region_code}-seed-accounts"
    Category      = "security"
    SensitiveData = "true"
  }
}

module "demo_accounts" {
  count  = local.seed_demo_accounts ? 1 : 0
  source = "../modules/secrets-manager"

  name                    = "${local.tag_prefix}-${var.region_code}-demo-accounts"
  description             = "Initial Orderly barista and customer passwords for ${var.environment}"
  kms_key_arn             = module.database_secret_key.key_arn
  recovery_window_in_days = var.secrets_recovery_window_in_days

  secret_string = jsonencode({
    for role, password in ephemeral.aws_secretsmanager_random_password.seed : role => password.random_password
  })

  secret_version = 1

  tags = {
    Name          = "${local.tag_prefix}-secret-${var.region_code}-demo-accounts"
    Category      = "security"
    SensitiveData = "true"
  }
}

locals {
  ec2_secret_arns = concat(
    [
      module.database_secret.secret_arn,
      module.app_config_secret.secret_arn,
      module.seed_accounts.secret_arn
    ],
    module.demo_accounts[*].secret_arn
  )
}

module "database_secret" {
  source = "../modules/secrets-manager"

  name                    = "${local.db_identifier}-credentials"
  description             = "Master credentials for the ${var.environment} PostgreSQL database"
  kms_key_arn             = module.database_secret_key.key_arn
  recovery_window_in_days = var.secrets_recovery_window_in_days

  tags = {
    Name          = "${local.tag_prefix}-secret-${var.region_code}-postgres-credentials"
    Category      = "security"
    SensitiveData = "true"
  }

  secret_string = jsonencode({
    database_url = "postgresql://${urlencode(var.db_username)}:${urlencode(var.db_password)}@${local.db_connection_target}"
  })

  secret_version = local.db_secret_version

  # Publish the new credentials after RDS has accepted the password update.
  depends_on = [module.rds]
}

moved {
  from = aws_secretsmanager_secret.database
  to   = module.database_secret.aws_secretsmanager_secret.this
}

moved {
  from = aws_secretsmanager_secret_version.database
  to   = module.database_secret.aws_secretsmanager_secret_version.this
}

resource "aws_vpc_endpoint" "secrets_manager" {
  vpc_id              = module.vpc.vpc_id
  service_name        = "com.amazonaws.${var.aws_region}.secretsmanager"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = local.rolling ? values(module.vpc.private_subnet_ids) : [local.ec2_subnet_id]
  security_group_ids  = [module.security_groups.security_group_ids.secrets_manager_endpoint]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = "*"
      Action    = "secretsmanager:GetSecretValue"
      Resource  = local.ec2_secret_arns
      Condition = {
        ArnEquals = {
          "aws:PrincipalArn" = aws_iam_role.ec2.arn
        }
      }
    }]
  })

  tags = {
    Name     = "${local.tag_prefix}-vpce-${var.region_code}-secretsmanager"
    Category = "network"
  }
}

output "db_secret_arn" {
  description = "ARN of the Secrets Manager secret for APP_SECRET_ID."
  value       = module.database_secret.secret_arn
}