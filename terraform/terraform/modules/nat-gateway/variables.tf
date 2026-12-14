variable "name" {
  description = "Name of the NAT gateway."
  type        = string
}

variable "public_subnet_id" {
  description = "ID of the public subnet with a route to the VPC internet gateway."
  type        = string
  nullable    = false
}

variable "private_route_table_ids" {
  description = "Private route table IDs keyed by stable names, such as Availability Zones."
  type        = map(string)
  nullable    = false

  validation {
    condition     = length(var.private_route_table_ids) > 0
    error_message = "Provide at least one private route table for the NAT gateway."
  }
}

variable "tags" {
  description = "Tags for the NAT gateway and its Elastic IP."
  type        = map(string)
  default     = {}
}
