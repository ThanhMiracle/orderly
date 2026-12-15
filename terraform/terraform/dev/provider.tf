terraform {
  required_version = "= 1.16.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 6.0.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = local.common_tags
  }
}

locals {
  tag_prefix = "${var.prefix}-${var.project}-${var.environment}"

  common_tags = {
    Environment   = var.environment
    SensitiveData = "false"
    Cost          = var.cost_center
    ProductOwner  = var.product_owner
    Contact       = var.contact_email
  }
}
