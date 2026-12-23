variable "network" {
  description = "VPC IPv4 CIDR and either Availability Zones for automatic subnet CIDRs or explicit subnet CIDRs by zone."
  type = object({
    vpc_cidr = string
    azs      = optional(list(string))
    subnets = optional(map(object({
      public_cidr  = string
      private_cidr = string
    })))
  })
  nullable = false

  validation {
    condition     = can(cidrnetmask(var.network.vpc_cidr))
    error_message = "network.vpc_cidr must be a valid IPv4 CIDR block."
  }

  validation {
    condition     = (var.network.azs == null) != (var.network.subnets == null)
    error_message = "Set either network.azs or network.subnets."
  }

  validation {
    condition = var.network.azs == null || (
      length(var.network.azs) > 0 && length(var.network.azs) <= 10 &&
      length(distinct(compact(var.network.azs))) == length(var.network.azs) &&
      can(cidrsubnet(var.network.vpc_cidr, 8, 20)) &&
      try(tonumber(split("/", var.network.vpc_cidr)[1]) <= 20, false)
    )
    error_message = "Automatic subnet CIDRs need 1–10 distinct Availability Zones and a VPC CIDR of /20 or larger. Use network.subnets to supply CIDRs directly."
  }
}

locals {
  network_subnets = var.network.subnets != null ? var.network.subnets : {
    # Preserve the existing public subnet numbers starting at 1 and private numbers starting at 11.
    for index, az in coalesce(var.network.azs, []) : az => {
      public_cidr  = cidrsubnet(var.network.vpc_cidr, 8, index + 1)
      private_cidr = cidrsubnet(var.network.vpc_cidr, 8, index + 11)
    }
  }
}

module "vpc" {
  source = "../modules/vpc"

  network = {
    name     = "${local.tag_prefix}-vpc-${var.common.region_code}-application"
    vpc_cidr = var.network.vpc_cidr
    subnets  = local.network_subnets

    tags = merge(local.common_tags, {
      Category = "network"
    })
  }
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
