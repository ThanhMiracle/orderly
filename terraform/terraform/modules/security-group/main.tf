resource "aws_security_group" "this" {
  for_each = var.security_group.groups

  vpc_id      = var.security_group.vpc_id
  name        = each.value.name
  description = each.value.description

  tags = merge({ Name = each.value.name }, each.value.tags)
}

resource "aws_vpc_security_group_ingress_rule" "this" {
  for_each = var.security_group.ingress_rules

  security_group_id            = aws_security_group.this[each.value.sg].id
  referenced_security_group_id = each.value.source == null ? null : aws_security_group.this[each.value.source].id
  prefix_list_id               = each.value.prefix_list_id
  cidr_ipv4                    = each.value.cidr_ipv4
  cidr_ipv6                    = each.value.cidr_ipv6
  ip_protocol                  = each.value.ip_protocol
  from_port                    = each.value.port == null ? each.value.from_port : each.value.port
  to_port                      = each.value.port == null ? each.value.to_port : each.value.port
  description                  = each.key

  tags = merge(aws_security_group.this[each.value.sg].tags, {
    Name = "${aws_security_group.this[each.value.sg].tags.Name}-ingress-${replace(each.key, "_", "-")}"
  })
}

resource "aws_vpc_security_group_egress_rule" "this" {
  for_each = var.security_group.egress_rules

  security_group_id            = aws_security_group.this[each.value.sg].id
  referenced_security_group_id = each.value.destination == null ? null : aws_security_group.this[each.value.destination].id
  prefix_list_id               = each.value.prefix_list_id
  cidr_ipv4                    = each.value.cidr_ipv4
  cidr_ipv6                    = each.value.cidr_ipv6
  ip_protocol                  = each.value.ip_protocol
  from_port                    = each.value.port == null ? each.value.from_port : each.value.port
  to_port                      = each.value.port == null ? each.value.to_port : each.value.port
  description                  = each.key

  tags = merge(aws_security_group.this[each.value.sg].tags, {
    Name = "${aws_security_group.this[each.value.sg].tags.Name}-egress-${replace(each.key, "_", "-")}"
  })
}
