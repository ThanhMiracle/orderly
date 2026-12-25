variable "elasticache" {
  description = "Valkey node settings."
  type = object({
    node_type = optional(string, "cache.t4g.micro")
  })
  default  = {}
  nullable = false
}

locals {
  elasticache_name = "${var.common.prefix}-${var.common.project}-${var.common.environment}-${var.common.region_code}-valkey"
  elasticache_port = 6379
  redis_url        = "rediss://${module.elasticache.primary_endpoint}:${module.elasticache.port}/0"
}

module "elasticache" {
  source = "../modules/elasticache"

  elasticache = {
    name               = local.elasticache_name
    private_subnet_ids = values(module.vpc.private_subnet_ids)
    security_group_ids = [module.security_groups.security_group_ids.elasticache]
    availability_zone  = local.ec2_availability_zone
    replica_availability_zones = var.common.environment == "production" ? slice(
      [for az in keys(local.network_subnets) : az if az != local.ec2_availability_zone],
      0, min(1, length(local.network_subnets) - 1)
    ) : []
    node_type = var.elasticache.node_type
    port      = local.elasticache_port
    tags = {
      Name          = "${local.tag_prefix}-elasticache-${var.common.region_code}-valkey"
      Category      = "database"
      SensitiveData = "true"
    }
  }
}

output "elasticache_endpoint" {
  description = "Private ElastiCache primary hostname."
  value       = module.elasticache.primary_endpoint
}

output "elasticache_port" {
  description = "ElastiCache TLS port."
  value       = module.elasticache.port
}

output "redis_url" {
  description = "TLS connection URL for the application's REDIS_URL."
  value       = local.redis_url
}
