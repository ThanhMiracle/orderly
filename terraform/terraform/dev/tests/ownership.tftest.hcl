# The mock AWS provider cannot validate ephemeral password resources. Plan
# offline with dummy credentials and override the only AWS identity lookup.
provider "aws" {
  region                      = "ap-southeast-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true

  default_tags {
    tags = { Environment = "dev" }
  }
}

override_data {
  target = data.aws_caller_identity.current
  values = { account_id = "123456789012" }
}

variables {
  delivery = { enabled = true }
  github_oidc_role = {
    repository     = "example/orderly"
    repository_ids = { owner = "1", repository = "2" }
  }
  ec2 = {
    install_docker = false
    ami_id         = "ami-12345678"
  }
  db_password    = "mock-database-password"
  admin_password = uuid()
}

run "delivery_roles" {
  command = plan

  assert {
    condition     = aws_iam_role.ec2.permissions_boundary == "arn:aws:iam::123456789012:policy/${local.tag_prefix}-workload-boundary"
    error_message = "The dev EC2 role must use the boundary created in bootstrap."
  }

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
    delivery = { enabled = false }
  }

  assert {
    condition     = length(module.github_publish) == 0 && length(module.github_deploy) == 0 && length(aws_iam_role_policy.github_deploy) == 0
    error_message = "Disabling dev delivery must retire the application roles and policies."
  }

  assert {
    condition = (
      aws_ssm_parameter.deployment_history[0].name == "/orderly/${local.tag_prefix}/deployments" &&
      jsondecode(aws_ssm_parameter.deployment_history[0].value) == { stable = null, previous = null }
    )
    error_message = "The environment must create an empty deployment history even when delivery is disabled."
  }
}
