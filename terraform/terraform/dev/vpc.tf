module "vpc" {
  source = "../modules/vpc"

  name     = "${local.tag_prefix}-vpc-${var.region_code}-application"
  vpc_cidr = var.vpc_cidr
  subnets  = var.subnets

  tags = merge(local.common_tags, {
    Category = "network"
  })
}
