resource "aws_db_subnet_group" "this" {
  name       = var.rds.identifier
  subnet_ids = var.rds.private_subnet_ids

  tags = merge(var.rds.tags, { Name = "${lookup(var.rds.tags, "Name", var.rds.identifier)}-subnet-group" })
}

resource "aws_db_instance" "this" {
  identifier     = var.rds.identifier
  engine         = "postgres"
  engine_version = var.rds.engine_version
  instance_class = var.rds.instance_class

  db_name             = var.rds.database_name
  username            = var.rds.username
  password_wo         = var.password
  password_wo_version = var.rds.password_version
  port                = 5432

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = var.rds.security_group_ids
  publicly_accessible    = false
  multi_az               = var.rds.multi_az
  deletion_protection    = var.rds.deletion_protection

  allocated_storage         = 20
  storage_type              = "gp3"
  storage_encrypted         = true
  backup_retention_period   = var.rds.backup_retention_period
  copy_tags_to_snapshot     = true
  skip_final_snapshot       = var.rds.skip_final_snapshot
  final_snapshot_identifier = var.rds.skip_final_snapshot ? null : "${var.rds.identifier}-final"

  tags = merge({ Name = var.rds.identifier }, var.rds.tags)
}
