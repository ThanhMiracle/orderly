resource "aws_db_subnet_group" "this" {
  name       = var.identifier
  subnet_ids = var.private_subnet_ids

  tags = merge(var.tags, { Name = "${lookup(var.tags, "Name", var.identifier)}-subnet-group" })
}

resource "aws_db_instance" "this" {
  identifier     = var.identifier
  engine         = "postgres"
  engine_version = var.engine_version
  instance_class = var.instance_class

  db_name             = var.database_name
  username            = var.username
  password_wo         = var.password
  password_wo_version = var.password_version
  port                = 5432

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = var.security_group_ids
  publicly_accessible    = false
  multi_az               = var.multi_az
  deletion_protection    = var.deletion_protection

  allocated_storage         = 20
  storage_type              = "gp3"
  storage_encrypted         = true
  backup_retention_period   = var.backup_retention_period
  copy_tags_to_snapshot     = true
  skip_final_snapshot       = var.skip_final_snapshot
  final_snapshot_identifier = var.skip_final_snapshot ? null : "${var.identifier}-final"

  tags = merge({ Name = var.identifier }, var.tags)
}
