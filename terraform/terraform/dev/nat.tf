variable "nat_gateway" {
  description = "Outbound access through NAT gateways."
  type = object({
    enabled = optional(bool, false)
  })
  default  = {}
  nullable = false
}

module "nat_gateway" {
  source = "../modules/nat-gateway"
  count  = var.nat_gateway.enabled && !local.rolling ? 1 : 0

  nat_gateway = {
    name                    = "${local.tag_prefix}-nat-${var.common.region_code}-application"
    public_subnet_id        = module.vpc.public_subnet_ids[local.ec2_availability_zone]
    private_route_table_ids = module.vpc.private_route_table_ids
    tags                    = { Category = "network" }
  }

  depends_on = [module.vpc]
}

output "nat_gateway_public_ip" {
  description = "Public IPv4 address used for NAT gateway egress when enabled."
  value       = one(module.nat_gateway[*].public_ip)
}

module "fleet_nat" {
  source   = "../modules/nat-gateway"
  for_each = local.rolling && var.nat_gateway.enabled ? local.network_subnets : {}

  nat_gateway = {
    name                    = "${local.tag_prefix}-nat-${each.key}"
    public_subnet_id        = module.vpc.public_subnet_ids[each.key]
    private_route_table_ids = { (each.key) = module.vpc.private_route_table_ids[each.key] }
    tags                    = { Category = "network" }
  }
}
