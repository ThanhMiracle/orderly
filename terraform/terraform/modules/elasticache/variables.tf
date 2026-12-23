variable "elasticache" {
  description = "Valkey replication group, private network, and node settings."
  type = object({
    name                       = string
    private_subnet_ids         = list(string)
    security_group_ids         = list(string)
    availability_zone          = string
    node_type                  = string
    replica_availability_zones = optional(list(string), [])

    # TLS port for Valkey clients.
    port = optional(number, 6379)
    tags = optional(map(string), {})
  })
  nullable = false

  validation {
    condition = (
      var.elasticache.name != null &&
      var.elasticache.private_subnet_ids != null &&
      var.elasticache.security_group_ids != null &&
      var.elasticache.availability_zone != null &&
      var.elasticache.node_type != null
    )
    error_message = "Specify the cache name, private subnets, security groups, Availability Zone, and node type."
  }
}
