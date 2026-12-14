resource "aws_kms_key" "this" {
  description         = var.description
  enable_key_rotation = true

  tags = merge(var.tags, { Name = var.name })
}

resource "aws_kms_alias" "this" {
  name          = "alias/${var.name}"
  target_key_id = aws_kms_key.this.key_id
}
