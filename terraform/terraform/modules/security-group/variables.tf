variable "security_group" {
  description = "VPC security groups and their ingress and egress rules."
  type = object({
    vpc_id = string

    # Keys are used to reference security groups in rules.
    groups = map(object({
      name        = string
      description = string
      tags        = optional(map(string), {})
    }))

    ingress_rules = optional(map(object({
      sg             = string
      source         = optional(string)
      prefix_list_id = optional(string)
      cidr_ipv4      = optional(string)
      cidr_ipv6      = optional(string)
      ip_protocol    = optional(string, "tcp")
      port           = optional(number)
      from_port      = optional(number)
      to_port        = optional(number)
    })), {})

    egress_rules = optional(map(object({
      sg             = string
      destination    = optional(string)
      prefix_list_id = optional(string)
      cidr_ipv4      = optional(string)
      cidr_ipv6      = optional(string)
      ip_protocol    = optional(string, "tcp")
      port           = optional(number)
      from_port      = optional(number)
      to_port        = optional(number)
    })), {})
  })
  nullable = false

  validation {
    condition     = var.security_group.vpc_id != null && var.security_group.groups != null
    error_message = "Specify the VPC ID and security groups."
  }

  validation {
    condition = var.security_group.groups == null || alltrue([
      for rule in var.security_group.ingress_rules :
      rule.sg != null && contains(keys(var.security_group.groups), rule.sg) &&
      (rule.source == null || contains(keys(var.security_group.groups), rule.source)) &&
      length(compact([rule.source, rule.prefix_list_id, rule.cidr_ipv4, rule.cidr_ipv6])) == 1
    ])
    error_message = "Each ingress rule must use a defined security group and exactly one source group, prefix list, IPv4 CIDR, or IPv6 CIDR."
  }

  validation {
    condition = var.security_group.groups == null || alltrue([
      for rule in var.security_group.egress_rules :
      rule.sg != null && contains(keys(var.security_group.groups), rule.sg) &&
      (rule.destination == null || contains(keys(var.security_group.groups), rule.destination)) &&
      length(compact([rule.destination, rule.prefix_list_id, rule.cidr_ipv4, rule.cidr_ipv6])) == 1
    ])
    error_message = "Each egress rule must use a defined security group and exactly one destination group, prefix list, IPv4 CIDR, or IPv6 CIDR."
  }

  validation {
    condition = alltrue([
      for rule in concat(values(var.security_group.ingress_rules), values(var.security_group.egress_rules)) :
      rule.port == null || (rule.from_port == null && rule.to_port == null)
    ])
    error_message = "Use either port or from_port and to_port for a rule."
  }
}
