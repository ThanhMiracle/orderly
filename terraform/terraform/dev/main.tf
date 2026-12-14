module "vpc" {
  source = "../modules/vpc"

  name     = "${var.prefix}-${var.project}-${var.environment}-vpc-${var.region_code}-application"
  vpc_cidr = var.vpc_cidr
  subnets  = var.subnets

  tags = merge(local.common_tags, {
    Category = "network"
  })
}
