locals {
  ec2_name              = "${var.prefix}-${var.project}-${var.environment}-ec2-${var.region_code}-application"
  ec2_tags              = merge(local.common_tags, { Category = "compute" })
  ec2_availability_zone = var.ec2_availability_zone == null ? keys(var.subnets)[0] : var.ec2_availability_zone
  ec2_subnet_id         = module.vpc.private_subnet_ids[local.ec2_availability_zone]
}

data "aws_ssm_parameter" "al2023" {
  count = var.ec2_ami_id == null ? 1 : 0

  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

data "aws_partition" "current" {}

resource "aws_iam_role" "ec2" {
  name = local.ec2_name
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })

  tags = merge(local.ec2_tags, { Name = local.ec2_name })
}

resource "aws_iam_role_policy_attachment" "ec2_ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2" {
  name = local.ec2_name
  role = aws_iam_role.ec2.name

  tags = merge(local.ec2_tags, { Name = local.ec2_name })
}

resource "aws_security_group" "ec2" {
  name        = "${local.ec2_name}-sg"
  description = "Private application instance"
  vpc_id      = module.vpc.vpc_id

  tags = merge(local.ec2_tags, { Name = "${local.ec2_name}-sg" })
}

resource "aws_security_group" "ssm_endpoints" {
  name        = "${local.ec2_name}-ssm-endpoints-sg"
  description = "Systems Manager interface endpoints"
  vpc_id      = module.vpc.vpc_id

  tags = merge(local.ec2_tags, { Name = "${local.ec2_name}-ssm-endpoints-sg" })
}

resource "aws_vpc_security_group_egress_rule" "ec2_to_ssm" {
  security_group_id            = aws_security_group.ec2.id
  referenced_security_group_id = aws_security_group.ssm_endpoints.id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_security_group_ingress_rule" "ssm_from_ec2" {
  security_group_id            = aws_security_group.ssm_endpoints.id
  referenced_security_group_id = aws_security_group.ec2.id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_endpoint" "ssm" {
  for_each = toset(["ssm", "ssmmessages"])

  vpc_id              = module.vpc.vpc_id
  service_name        = "com.amazonaws.${var.aws_region}.${each.key}"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = [local.ec2_subnet_id]
  security_group_ids  = [aws_security_group.ssm_endpoints.id]

  tags = merge(local.ec2_tags, { Name = "${local.ec2_name}-${each.key}" })
}

module "ec2" {
  source = "../modules/ec2"

  name                 = local.ec2_name
  ami_id               = var.ec2_ami_id == null ? data.aws_ssm_parameter.al2023[0].insecure_value : var.ec2_ami_id
  instance_type        = var.instance_type
  subnet_id            = local.ec2_subnet_id
  security_group_ids   = [aws_security_group.ec2.id]
  iam_instance_profile = aws_iam_instance_profile.ec2.name
  tags                 = local.ec2_tags

  depends_on = [aws_iam_role_policy_attachment.ec2_ssm, aws_vpc_endpoint.ssm]
}
