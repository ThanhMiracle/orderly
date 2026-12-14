resource "aws_security_group" "this" {
  for_each = var.groups

  vpc_id      = var.vpc_id
  name        = each.value.name
  description = each.value.description

  tags = merge(each.value.tags, { Name = each.value.name })
}

resource "aws_vpc_security_group_ingress_rule" "this" {
  for_each = { for key, rule in var.rules : key => rule if rule.direction == "ingress" }

  security_group_id            = aws_security_group.this[each.value.group].id
  referenced_security_group_id = each.value.peer_group == null ? null : aws_security_group.this[each.value.peer_group].id
  prefix_list_id               = each.value.prefix_list_id
  cidr_ipv4                    = each.value.cidr_ipv4
  cidr_ipv6                    = each.value.cidr_ipv6
  ip_protocol                  = each.value.ip_protocol
  from_port                    = each.value.from_port
  to_port                      = each.value.to_port
}

resource "aws_vpc_security_group_egress_rule" "this" {
  for_each = { for key, rule in var.rules : key => rule if rule.direction == "egress" }

  security_group_id            = aws_security_group.this[each.value.group].id
  referenced_security_group_id = each.value.peer_group == null ? null : aws_security_group.this[each.value.peer_group].id
  prefix_list_id               = each.value.prefix_list_id
  cidr_ipv4                    = each.value.cidr_ipv4
  cidr_ipv6                    = each.value.cidr_ipv6
  ip_protocol                  = each.value.ip_protocol
  from_port                    = each.value.from_port
  to_port                      = each.value.to_port
}
