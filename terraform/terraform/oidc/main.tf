terraform {
  required_version = "= 1.16.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "= 6.0.0"
    }
  }
}

variable "aws_region" {
  description = "AWS region for the Terraform AWS provider."
  type        = string
}

variable "tags" {
  description = "Tags for the account-wide GitHub OIDC provider."
  type        = map(string)
}

provider "aws" {
  region = var.aws_region
}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  tags           = var.tags
}

output "github_oidc_provider_arn" {
  description = "GitHub OIDC provider ARN for deployment and Terraform roles in this account."
  value       = aws_iam_openid_connect_provider.github.arn
}
