variable "ec2_availability_zone" {
  description = "Availability Zone for the instance and its SSM endpoints. Defaults to the first configured zone in sorted order."
  type        = string
  default     = null

  validation {
    condition     = var.ec2_availability_zone == null ? true : contains(keys(var.subnets), var.ec2_availability_zone)
    error_message = "ec2_availability_zone must match a key in subnets."
  }
}

variable "instance_type" {
  description = "Instance type for the private dev EC2 instance."
  type        = string
  default     = "t3.micro"
}

variable "ec2_ami_id" {
  description = "Optional AMI ID to pin for dev. Defaults to the current Amazon Linux 2023 x86_64 AMI."
  type        = string
  default     = null

  validation {
    condition     = var.ec2_ami_id == null ? true : can(regex("^ami-([0-9a-f]{8}|[0-9a-f]{17})$", var.ec2_ami_id))
    error_message = "ec2_ami_id must be a valid AMI ID."
  }
}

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
  subnet_ids          = local.rolling ? values(module.vpc.private_subnet_ids) : [local.ec2_subnet_id]
  security_group_ids  = [module.security_groups.security_group_ids.ssm_endpoints]

  tags = {
    Name     = "${local.tag_prefix}-vpce-${var.region_code}-${each.key}"
    Category = "network"
  }
}

module "ec2" {
  source = "../modules/ec2"
  count  = local.rolling ? 0 : 1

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
  value       = local.rolling ? null : "aws ssm start-session --region ${var.aws_region} --target ${module.ec2[0].instance_id}"
}
