variable "name" {
  description = "Identifier for the Valkey replication group and subnet group."
  type        = string
  nullable    = false
}

variable "private_subnet_ids" {
  description = "Private subnets available to the cache."
  type        = list(string)
  nullable    = false
}

variable "security_group_ids" {
  description = "Security groups permitting connections from application clients."
  type        = list(string)
  nullable    = false
}

variable "availability_zone" {
  description = "Preferred Availability Zone for the single cache node."
  type        = string
  nullable    = false
}

variable "node_type" {
  description = "ElastiCache node type."
  type        = string
  nullable    = false
}

variable "replica_availability_zones" {
  description = "Additional availability zones for Valkey replicas."
  type        = list(string)
  default     = []
}

variable "port" {
  description = "TLS port for Valkey clients."
  type        = number
  default     = 6379
}

variable "tags" {
  description = "Tags for the cache and its subnet group."
  type        = map(string)
  default     = {}
}
