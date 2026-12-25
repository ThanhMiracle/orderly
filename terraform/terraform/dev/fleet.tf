module "fleet" {
  source = "../modules/asg"
  count  = local.rolling ? 1 : 0

  asg = {
    name                   = local.fleet_name
    launch_template_prefix = "${local.ec2_name}-"
    ami_id                 = var.ec2.ami_id == null ? data.aws_ssm_parameter.al2023[0].insecure_value : var.ec2.ami_id
    instance_type          = var.ec2.instance_type
    instance_profile_name  = aws_iam_instance_profile.ec2.name
    subnet_ids             = values(module.vpc.private_subnet_ids)
    security_group_ids     = [module.security_groups.security_group_ids.ec2]
    target_group_arns      = [module.alb.target_group_arn]
    user_data              = local.docker_bootstrap
    imds_hop_limit         = 2
    tags                   = local.ec2_tags
    instance_tags          = merge(local.ec2_tags, { Name = local.ec2_name, (local.fleet_tag) = local.fleet_name })
    capacity = {
      min     = var.asg.size
      desired = var.asg.size
      max     = var.asg.size
    }

    # The rollout drains targets independently of EC2 health.
    health_check_type = "EC2"
  }

  depends_on = [
    terraform_data.delivery_settings,
    module.fleet_nat,
    module.security_groups,
    aws_vpc_endpoint.ssm,
    aws_vpc_endpoint.secrets_manager,
    aws_vpc_endpoint.s3,
    aws_iam_role_policy_attachment.ec2_ssm,
    aws_iam_role_policy.ec2_delivery,
    aws_iam_role_policy.ec2_shared_images,
    aws_iam_role_policy.ec2_database_secret,
    aws_iam_role_policy.ec2_docker_plugins,
    module.delivery_monitoring,
  ]
}

moved {
  from = aws_launch_template.fleet[0]
  to   = module.fleet[0].aws_launch_template.this
}

moved {
  from = aws_autoscaling_group.fleet[0]
  to   = module.fleet[0].aws_autoscaling_group.this
}

output "asg_name" {
  description = "Auto Scaling group for the rolling fleet."
  value       = one(module.fleet[*].name)
}
