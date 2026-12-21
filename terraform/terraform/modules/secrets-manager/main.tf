resource "aws_secretsmanager_secret" "this" {
  name                    = var.name
  recovery_window_in_days = var.recovery_window_in_days
  description             = var.description
  kms_key_id              = var.kms_key_arn

  tags = merge({ Name = var.name }, var.tags)
}

resource "aws_secretsmanager_secret_version" "this" {
  secret_id                = aws_secretsmanager_secret.this.id
  secret_string_wo         = var.secret_string
  secret_string_wo_version = var.secret_version
}
