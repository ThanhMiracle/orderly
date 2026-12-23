variable "network" {
  description = "VPC IPv4 CIDR block and public and private subnets by Availability Zone."
  type = object({
    name     = string
    vpc_cidr = string

    # Public and private IPv4 CIDRs keyed by Availability Zone.
    subnets = map(object({
      public_cidr  = string
      private_cidr = string
    }))
    tags = optional(map(string), {})
  })
  nullable = false

  validation {
    condition     = can(cidrnetmask(var.network.vpc_cidr))
    error_message = "vpc_cidr must be a valid IPv4 CIDR block."
  }

  validation {
    condition = length(var.network.subnets) > 0 && alltrue([
      for subnet in values(var.network.subnets) :
      can(cidrnetmask(subnet.public_cidr)) && can(cidrnetmask(subnet.private_cidr))
    ])
    error_message = "At least one Availability Zone with valid IPv4 subnet CIDRs is required."
  }

  validation {
    condition = length(distinct(flatten([
      for subnet in values(var.network.subnets) : [subnet.public_cidr, subnet.private_cidr]
    ]))) == 2 * length(var.network.subnets)
    error_message = "Public and private subnet CIDRs must be distinct."
  }
}
