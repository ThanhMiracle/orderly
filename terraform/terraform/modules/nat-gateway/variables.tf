variable "nat_gateway" {
  description = "Public NAT gateway and the private route tables it serves."
  type = object({
    name             = string
    public_subnet_id = string

    # Route table IDs keyed by stable names such as Availability Zones.
    private_route_table_ids = map(string)
    tags                    = optional(map(string), {})
  })
  nullable = false

  validation {
    condition     = var.nat_gateway.public_subnet_id != null
    error_message = "Specify the public subnet ID for the NAT gateway."
  }

  validation {
    condition     = var.nat_gateway.private_route_table_ids != null && length(var.nat_gateway.private_route_table_ids) > 0
    error_message = "Provide at least one private route table for the NAT gateway."
  }
}
