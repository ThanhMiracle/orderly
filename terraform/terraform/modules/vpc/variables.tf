variable "name" {
  description = "VPC name; related network resources use this as their naming base."
  type        = string
}

variable "vpc_cidr" {
  description = "IPv4 CIDR block for the VPC."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.vpc_cidr))
    error_message = "vpc_cidr must be a valid IPv4 CIDR block."
  }
}

variable "subnets" {
  description = "Public and private IPv4 CIDRs keyed by Availability Zone."
  type = map(object({
    public_cidr  = string
    private_cidr = string
  }))

  validation {
    condition = length(var.subnets) > 0 && alltrue([
      for subnet in values(var.subnets) :
      can(cidrnetmask(subnet.public_cidr)) && can(cidrnetmask(subnet.private_cidr))
    ])
    error_message = "At least one Availability Zone with valid IPv4 subnet CIDRs is required."
  }

  validation {
    condition = length(distinct(flatten([
      for subnet in values(var.subnets) : [subnet.public_cidr, subnet.private_cidr]
    ]))) == 2 * length(var.subnets)
    error_message = "Public and private subnet CIDRs must be distinct."
  }
}

variable "tags" {
  description = "Common tags to apply to network resources; Name is set by each resource."
  type        = map(string)
  default     = {}
}
