mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws", dns_suffix = "amazonaws.com" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_s3_bucket" {
    override_during = plan
    defaults        = { arn = "arn:aws:s3:::state-example" }
  }
}

run "bootstrap" {
  variables {
    terraform_ci = {
      repository     = "example/orderly"
      owner_id       = "1"
      repository_id  = "2"
      plan_workloads = { dev = "example-orderly-dev" }
    }
  }
  command = plan

  assert {
    condition     = aws_s3_bucket.state.force_destroy && aws_iam_openid_connect_provider.github.url == "https://token.actions.githubusercontent.com"
    error_message = "Bootstrap must enable force deletion for the lab state bucket and own the account-wide GitHub provider."
  }

  assert {
    condition     = module.terraform_ci["dev"].name == "${var.common.prefix}-${var.common.project}-dev-github-terraform" && output.terraform_ci_github_variables["terraform-dev"].TF_STATE_BUCKET == aws_s3_bucket.state.bucket
    error_message = "The Terraform CI role must use the bootstrap bucket."
  }

  assert {
    condition     = jsondecode(aws_iam_role_policy.terraform_state["dev"].policy).Statement[1].Resource == "${aws_s3_bucket.state.arn}/dev/terraform.tfstate"
    error_message = "The dev CI role must target the dev state key."
  }
}
