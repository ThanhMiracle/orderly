variable "vpc_cidr" {
  description = "IPv4 CIDR block for the VPC."
  type        = string
}

variable "subnets" {
  description = "Public and private subnet CIDRs keyed by Availability Zone."
  type = map(object({
    public_cidr  = string
    private_cidr = string
  }))
}

module "vpc" {
  source = "../modules/vpc"

  name     = "${local.tag_prefix}-vpc-${var.region_code}-application"
  vpc_cidr = var.vpc_cidr
  subnets  = var.subnets

  tags = merge(local.common_tags, {
    Category = "network"
  })
}

output "vpc_id" {
  description = "ID of the VPC."
  value       = module.vpc.vpc_id
}

output "vpc_cidr" {
  description = "IPv4 CIDR of the VPC."
  value       = module.vpc.vpc_cidr
}

output "internet_gateway_id" {
  description = "ID of the Internet Gateway."
  value       = module.vpc.internet_gateway_id
}

output "public_subnet_ids" {
  description = "Public subnet IDs keyed by Availability Zone."
  value       = module.vpc.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Private subnet IDs keyed by Availability Zone."
  value       = module.vpc.private_subnet_ids
}

output "public_route_table_id" {
  description = "ID of the shared public route table."
  value       = module.vpc.public_route_table_id
}

output "private_route_table_ids" {
  description = "Private route table IDs keyed by Availability Zone."
  value       = module.vpc.private_route_table_ids
}

output "default_security_group_id" {
  description = "ID of the restricted default security group."
  value       = module.vpc.default_security_group_id
}
