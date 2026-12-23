variable "ec2" {
  description = "Compute instance type, placement, AMI, and Docker bootstrap."
  type = object({
    availability_zone = optional(string)
    instance_type     = optional(string, "t3.micro")
    ami_id            = optional(string)
    install_docker    = optional(bool, false)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.ec2.availability_zone == null ? true : contains(keys(local.network_subnets), var.ec2.availability_zone)
    error_message = "ec2.availability_zone must match a zone configured in network."
  }

  validation {
    condition     = var.ec2.ami_id == null ? true : can(regex("^ami-([0-9a-f]{8}|[0-9a-f]{17})$", var.ec2.ami_id))
    error_message = "ec2.ami_id must be a valid AMI ID."
  }
}

locals {
  ec2_name              = "${var.common.prefix}-${var.common.project}-${var.common.environment}-ec2-${var.common.region_code}-application"
  ec2_tags              = merge(local.common_tags, { Category = "compute" })
  ec2_availability_zone = var.ec2.availability_zone == null ? keys(local.network_subnets)[0] : var.ec2.availability_zone
  ec2_subnet_id         = module.vpc.private_subnet_ids[local.ec2_availability_zone]
}

data "aws_ssm_parameter" "al2023" {
  count = var.ec2.ami_id == null ? 1 : 0

  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_vpc_endpoint" "ssm" {
  for_each = toset(["ssm", "ssmmessages"])

  vpc_id              = module.vpc.vpc_id
  service_name        = "com.amazonaws.${var.common.aws_region}.${each.key}"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = local.rolling ? values(module.vpc.private_subnet_ids) : [local.ec2_subnet_id]
  security_group_ids  = [module.security_groups.security_group_ids.ssm_endpoints]

  tags = {
    Name     = "${local.tag_prefix}-vpce-${var.common.region_code}-${each.key}"
    Category = "network"
  }
}

module "ec2" {
  source = "../modules/ec2"
  count  = local.rolling ? 0 : 1

  ec2 = {
    name                 = local.ec2_name
    ami_id               = var.ec2.ami_id == null ? data.aws_ssm_parameter.al2023[0].insecure_value : var.ec2.ami_id
    instance_type        = var.ec2.instance_type
    subnet_id            = local.ec2_subnet_id
    security_group_ids   = [module.security_groups.security_group_ids.ec2]
    iam_instance_profile = aws_iam_instance_profile.ec2.name
    user_data            = local.docker_bootstrap
    tags                 = local.ec2_tags
  }

  depends_on = [
    aws_iam_role_policy_attachment.ec2_ssm,
    aws_iam_role_policy.ec2_docker_plugins,
    aws_vpc_endpoint.ssm,
    module.security_groups,
  ]
}

moved {
  from = module.ec2
  to   = module.ec2[0]
}

output "ec2_instance_id" {
  description = "ID of the private dev EC2 instance."
  value       = one(module.ec2[*].instance_id)
}

output "ec2_private_ip" {
  description = "Private IPv4 address of the dev EC2 instance."
  value       = one(module.ec2[*].private_ip)
}

output "ec2_ssm_command" {
  description = "AWS CLI command to start a Session Manager session on the dev EC2 instance."
  value       = local.rolling ? null : "aws ssm start-session --region ${var.common.aws_region} --target ${module.ec2[0].instance_id}"
}
