resource "aws_kms_key" "this" {
  description         = var.kms.description
  enable_key_rotation = true

  tags = merge({ Name = var.kms.name }, var.kms.tags)
}

resource "aws_kms_alias" "this" {
  name          = "alias/${var.kms.name}"
  target_key_id = aws_kms_key.this.key_id
}
