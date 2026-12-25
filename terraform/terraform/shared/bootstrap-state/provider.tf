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
  region              = var.common.aws_region
  allowed_account_ids = var.bootstrap_account_id[*]

  default_tags {
    tags = local.common_tags
  }
}

locals {
  common_tags = {
    Environment   = var.common.environment
    SensitiveData = "false"
    Cost          = var.common.cost_center
    ProductOwner  = var.common.product_owner
    Contact       = var.common.contact_email
  }
}
