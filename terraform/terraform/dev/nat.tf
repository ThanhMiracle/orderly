module "nat_gateway" {
  source = "../modules/nat-gateway"
  count  = var.nat_gateway_enabled ? 1 : 0

  name                    = "${var.prefix}-${var.project}-${var.environment}-nat-${var.region_code}"
  public_subnet_id        = module.vpc.public_subnet_ids[local.ec2_availability_zone]
  private_route_table_ids = module.vpc.private_route_table_ids
  tags                    = { Category = "network" }

  depends_on = [module.vpc]
}
