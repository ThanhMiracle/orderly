resource "aws_eip" "this" {
  domain = "vpc"

  tags = merge(var.nat_gateway.tags, { Name = "${var.nat_gateway.name}-eip" })
}

resource "aws_nat_gateway" "this" {
  allocation_id     = aws_eip.this.id
  connectivity_type = "public"
  subnet_id         = var.nat_gateway.public_subnet_id

  tags = merge(var.nat_gateway.tags, { Name = var.nat_gateway.name })
}

resource "aws_route" "private_internet" {
  for_each = var.nat_gateway.private_route_table_ids

  route_table_id         = each.value
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this.id
}
