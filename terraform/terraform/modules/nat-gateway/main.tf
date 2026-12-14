resource "aws_eip" "this" {
  domain = "vpc"

  tags = merge(var.tags, { Name = "${var.name}-eip" })
}

resource "aws_nat_gateway" "this" {
  allocation_id     = aws_eip.this.id
  connectivity_type = "public"
  subnet_id         = var.public_subnet_id

  tags = merge(var.tags, { Name = var.name })
}

resource "aws_route" "private_internet" {
  for_each = var.private_route_table_ids

  route_table_id         = each.value
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this.id
}
