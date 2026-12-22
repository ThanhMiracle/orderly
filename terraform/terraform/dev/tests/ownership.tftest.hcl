# The mock AWS provider cannot validate ephemeral password resources. Plan
# offline with dummy credentials and override the only AWS identity lookup.
provider "aws" {
  region                      = "ap-southeast-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
}

override_data {
  target = data.aws_caller_identity.current
  values = { account_id = "123456789012" }
}

variables {
  environment                  = "dev"
  delivery_enabled             = true
  github_deploy_repository     = "example/orderly"
  github_deploy_repository_ids = { owner = "1", repository = "2" }
  ec2_install_docker           = false
  ec2_ami_id                   = "ami-12345678"
  db_password                  = "mock-database-password"
  admin_password               = "mock-admin-password"
}

run "delivery_roles" {
  command = plan

  assert {
    condition     = module.github_publish[0].name == "${local.tag_prefix}-github-publish" && module.github_deploy[0].name == "${local.tag_prefix}-github-deploy"
    error_message = "The environment must own separate publish and deploy roles."
  }

  assert {
    condition     = aws_iam_role_policy.github_deploy[0].role == module.github_deploy[0].name && local.github_provider_arn == "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
    error_message = "Deploy permissions must use this environment's role and account."
  }
}

run "delivery_disabled" {
  command = plan
  variables {
    delivery_enabled = false
  }

  assert {
    condition     = length(module.github_publish) == 0 && length(module.github_deploy) == 0 && length(aws_iam_role_policy.github_deploy) == 0
    error_message = "Disabling dev delivery must retire the application roles and policies."
  }
}
