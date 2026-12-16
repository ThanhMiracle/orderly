locals {
  # The compressed launch-template user data contains only scripts and resource names.
  fleet_user_data = local.rolling && var.ec2_install_docker ? join("\n", [
    local.docker_bootstrap,
    "install -d -m 0700 /opt/orderly/bin",
    "base64 --decode <<'ORDERLY_DEPLOY' >/opt/orderly/bin/deploy-ec2.sh",
    filebase64("${path.module}/../../../application/scripts/deploy-ec2.sh"),
    "ORDERLY_DEPLOY",
    "base64 --decode <<'ORDERLY_BOOTSTRAP' >/opt/orderly/bin/bootstrap-release.sh",
    filebase64("${path.module}/../../../application/scripts/bootstrap-release.sh"),
    "ORDERLY_BOOTSTRAP",
    "export AWS_REGION='${var.aws_region}' APP_ENV='${var.environment}' RELEASE_BUCKET='${local.release_bucket}' LOG_GROUP='${local.log_group}'",
    # An empty environment is initialized over SSM after the first pair is published.
    "for attempt in 1 2 3; do",
    "  bash /opt/orderly/bin/bootstrap-release.sh && exit 0",
    "  sleep 15",
    "done",
    "echo 'Stable application unavailable; inspect cloud-init or initialize the fleet over SSM.' >&2",
    "exit 1",
  ]) : null
}

module "fleet" {
  source = "../modules/asg"
  count  = local.rolling ? 1 : 0

  name                   = local.fleet_name
  launch_template_prefix = "${local.ec2_name}-"
  ami_id                 = var.ec2_ami_id == null ? data.aws_ssm_parameter.al2023[0].insecure_value : var.ec2_ami_id
  instance_type          = var.instance_type
  instance_profile_name  = aws_iam_instance_profile.ec2.name
  subnet_ids             = values(module.vpc.private_subnet_ids)
  security_group_ids     = [module.security_groups.security_group_ids.ec2]
  target_group_arns      = [module.alb.target_group_arn]
  user_data              = local.fleet_user_data
  imds_hop_limit         = 2
  tags                   = local.ec2_tags
  instance_tags          = merge(local.ec2_tags, { Name = local.ec2_name, (local.fleet_tag) = local.fleet_name })
  capacity = {
    min     = var.fleet_size
    desired = var.fleet_size
    max     = var.fleet_size
  }

  # The rollout drains targets independently of EC2 health.
  health_check_type = "EC2"

  depends_on = [
    terraform_data.delivery_settings,
    module.fleet_nat,
    module.release_bucket,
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

output "release_bucket_name" {
  description = "Bucket holding the build catalog and environment manifests."
  value       = local.release_enabled ? local.release_bucket : null
}

output "asg_name" {
  description = "Auto Scaling group for the rolling fleet."
  value       = one(module.fleet[*].name)
}
