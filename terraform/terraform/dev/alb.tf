locals {
  alb_name = "${var.prefix}-${var.project}-${var.environment}-alb-${var.region_code}"
}

module "alb" {
  source = "../modules/alb"

  name               = local.alb_name
  vpc_id             = module.vpc.vpc_id
  public_subnet_ids  = values(module.vpc.public_subnet_ids)
  security_group_ids = [module.security_groups.security_group_ids.alb]
  target_instance_id = module.ec2.instance_id
  target_port        = var.alb_target_port
  health_check_path  = "/api/ready"
  tags = {
    Name     = "${local.tag_prefix}-alb-${var.region_code}-application"
    Category = "network"
  }

  depends_on = [module.vpc]
}
