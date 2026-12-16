resource "aws_elasticache_subnet_group" "this" {
  name       = var.name
  subnet_ids = var.private_subnet_ids
  tags       = merge(var.tags, { Name = "${lookup(var.tags, "Name", var.name)}-subnet-group" })
}

resource "aws_elasticache_replication_group" "this" {
  replication_group_id = var.name
  description          = "Private Valkey cache for ${var.name}"
  engine               = "valkey"
  engine_version       = "8.0"
  node_type            = var.node_type
  port                 = var.port

  # The application uses standalone Redis clients for streams, sessions and pub/sub.
  cluster_mode                = "disabled"
  parameter_group_name        = "default.valkey8"
  num_cache_clusters          = 1 + length(var.replica_availability_zones)
  preferred_cache_cluster_azs = concat([var.availability_zone], var.replica_availability_zones)
  automatic_failover_enabled  = length(var.replica_availability_zones) > 0
  multi_az_enabled            = length(var.replica_availability_zones) > 0
  subnet_group_name           = aws_elasticache_subnet_group.this.name
  security_group_ids          = var.security_group_ids
  at_rest_encryption_enabled  = true
  transit_encryption_enabled  = true
  transit_encryption_mode     = "required"

  tags = merge({ Name = var.name }, var.tags)
}
