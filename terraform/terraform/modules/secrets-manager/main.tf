resource "aws_secretsmanager_secret" "this" {
  name                    = var.secrets_manager.name
  recovery_window_in_days = var.secrets_manager.recovery_window_in_days
  description             = var.secrets_manager.description
  kms_key_id              = var.secrets_manager.kms_key_arn

  tags = merge({ Name = var.secrets_manager.name }, var.secrets_manager.tags)
}

resource "aws_secretsmanager_secret_version" "this" {
  secret_id                = aws_secretsmanager_secret.this.id
  secret_string_wo         = var.secret_string
  secret_string_wo_version = var.secrets_manager.secret_version
}
