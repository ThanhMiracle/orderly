variable "vpc_id" {
  description = "ID of the VPC in which to create the security groups."
  type        = string
  nullable    = false
}

variable "groups" {
  description = "Security groups keyed by the names used to reference them in rules."
  type = map(object({
    name        = string
    description = string
    tags        = optional(map(string), {})
  }))
  nullable = false
}

variable "rules" {
  description = "Ingress and egress rules. Each rule specifies one peer group, prefix list, or CIDR."
  type = map(object({
    direction      = string
    group          = string
    peer_group     = optional(string)
    prefix_list_id = optional(string)
    cidr_ipv4      = optional(string)
    cidr_ipv6      = optional(string)
    ip_protocol    = optional(string, "tcp")
    from_port      = optional(number)
    to_port        = optional(number)
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for rule in var.rules :
      contains(["ingress", "egress"], rule.direction) &&
      contains(keys(var.groups), rule.group) &&
      (rule.peer_group == null ? true : contains(keys(var.groups), rule.peer_group))
    ])
    error_message = "Each rule must use direction ingress or egress and reference groups defined in groups."
  }

  validation {
    condition = alltrue([
      for rule in var.rules : length(compact([rule.peer_group, rule.prefix_list_id, rule.cidr_ipv4, rule.cidr_ipv6])) == 1
    ])
    error_message = "Each rule must specify exactly one of peer_group, prefix_list_id, cidr_ipv4, or cidr_ipv6."
  }
}
