locals {
  elasticache_name = "${var.prefix}-${var.project}-${var.environment}-${var.region_code}-valkey"
  elasticache_port = 6379
}

module "elasticache" {
  source = "../modules/elasticache"

  name               = local.elasticache_name
  private_subnet_ids = values(module.vpc.private_subnet_ids)
  security_group_ids = [module.security_groups.security_group_ids.elasticache]
  availability_zone  = local.ec2_availability_zone
  node_type          = var.elasticache_node_type
  port               = local.elasticache_port
  tags = {
    Name          = "${local.tag_prefix}-elasticache-${var.region_code}-valkey"
    Category      = "database"
    SensitiveData = "true"
  }
}
