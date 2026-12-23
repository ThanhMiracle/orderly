resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.network.tags, {
    Name = "${var.network.name}-public-rt"
  })
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

# The NAT module can add standalone routes to these private route tables.
resource "aws_route_table" "private" {
  for_each = var.network.subnets

  vpc_id = aws_vpc.this.id

  tags = merge(var.network.tags, {
    Name = "${var.network.name}-private-rt-${each.key}"
  })
}

resource "aws_route_table_association" "private" {
  for_each = aws_subnet.private

  subnet_id      = each.value.id
  route_table_id = aws_route_table.private[each.key].id
}
