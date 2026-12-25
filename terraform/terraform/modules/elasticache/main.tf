resource "aws_elasticache_subnet_group" "this" {
  name       = var.elasticache.name
  subnet_ids = var.elasticache.private_subnet_ids
  tags       = merge(var.elasticache.tags, { Name = "${lookup(var.elasticache.tags, "Name", var.elasticache.name)}-subnet-group" })
}

resource "aws_elasticache_replication_group" "this" {
  replication_group_id = var.elasticache.name
  description          = "Private Valkey cache for ${var.elasticache.name}"
  engine               = "valkey"
  engine_version       = "8.0"
  node_type            = var.elasticache.node_type
  port                 = var.elasticache.port

  # The application uses standalone Redis clients for streams, sessions and pub/sub.
  cluster_mode                = "disabled"
  parameter_group_name        = "default.valkey8"
  num_cache_clusters          = 1 + length(var.elasticache.replica_availability_zones)
  preferred_cache_cluster_azs = concat([var.elasticache.availability_zone], var.elasticache.replica_availability_zones)
  automatic_failover_enabled  = length(var.elasticache.replica_availability_zones) > 0
  multi_az_enabled            = length(var.elasticache.replica_availability_zones) > 0
  subnet_group_name           = aws_elasticache_subnet_group.this.name
  security_group_ids          = var.elasticache.security_group_ids
  at_rest_encryption_enabled  = true
  transit_encryption_enabled  = true
  transit_encryption_mode     = "required"

  tags = merge({ Name = var.elasticache.name }, var.elasticache.tags)
}
