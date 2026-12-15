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

resource "aws_vpc_endpoint" "ssm" {
  for_each = toset(["ssm", "ssmmessages"])

  vpc_id              = module.vpc.vpc_id
  service_name        = "com.amazonaws.${var.aws_region}.${each.key}"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = [local.ec2_subnet_id]
  security_group_ids  = [module.security_groups.security_group_ids.ssm_endpoints]

  tags = {
    Name     = "${local.tag_prefix}-vpce-${var.region_code}-${each.key}"
    Category = "network"
  }
}

module "ec2" {
  source = "../modules/ec2"

  name                 = local.ec2_name
  ami_id               = var.ec2_ami_id == null ? data.aws_ssm_parameter.al2023[0].insecure_value : var.ec2_ami_id
  instance_type        = var.instance_type
  subnet_id            = local.ec2_subnet_id
  security_group_ids   = [module.security_groups.security_group_ids.ec2]
  iam_instance_profile = aws_iam_instance_profile.ec2.name
  user_data            = local.docker_bootstrap
  tags                 = local.ec2_tags

  depends_on = [
    aws_iam_role_policy_attachment.ec2_ssm,
    aws_iam_role_policy.ec2_docker_plugins,
    aws_vpc_endpoint.ssm,
    module.security_groups,
  ]
}
