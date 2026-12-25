mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition  = "aws"
      dns_suffix = "amazonaws.com"
    }
  }
}

run "staging_bootstrap" {
  command = plan

  variables {
    bootstrap_target     = "staging"
    bootstrap_account_id = "071823998638"
    terraform_ci = {
      repository        = "ThanhMiracle/orderly"
      owner_id          = "127575961"
      repository_id     = "1500069755"
      plan_workloads    = { staging = "lab-oderly-staging" }
      apply_environment = "staging"
    }
  }

  override_data {
    target = data.aws_caller_identity.current
    values = { account_id = "071823998638" }
  }

  override_resource {
    target          = aws_s3_bucket.state
    override_during = plan
    values          = { arn = "arn:aws:s3:::lab-demo-071823998638-ap-southeast-1-tfstate" }
  }

  assert {
    condition = (
      aws_s3_bucket.state.bucket == "lab-demo-071823998638-ap-southeast-1-tfstate" &&
      length(module.terraform_ci) == 1 &&
      aws_iam_role_policy_attachment.terraform_dev_apply["storage"].role == "lab-demo-staging-github-terraform" &&
      aws_iam_policy.terraform_dev_apply["storage"].name == "lab-oderly-staging-terraform-apply-storage" &&
      strcontains(aws_iam_policy.terraform_dev_apply["compute"].policy, "lab-oderly-staging-ec2-apse1-application-asg") &&
      local.ci_state_writers == toset(["staging"]) &&
      length(aws_iam_role_policy.terraform_deployment_history) == 1
    )
    error_message = "Staging must own a separate state bucket, writer role and scoped fleet policies."
  }

  assert {
    condition = (
      module.terraform_ci_plan["staging"].name == "lab-demo-staging-github-terraform-plan" &&
      aws_iam_role_policy.terraform_plan_state["staging"].role == module.terraform_ci_plan["staging"].name &&
      aws_iam_role_policy.terraform_plan_refresh["staging"].role == module.terraform_ci_plan["staging"].name &&
      alltrue([
        for statement in jsondecode(aws_iam_role_policy.terraform_plan_state["staging"].policy).Statement :
        endswith(statement.Resource, "/staging/terraform.tfstate.tflock")
        if contains(flatten([statement.Action]), "s3:PutObject")
      ]) &&
      contains(keys(output.terraform_plan_github_variables), "terraform-plan-staging")
    )
    error_message = "Planning must use its own role with state writes limited to the lockfile."
  }
}

run "production_bootstrap" {
  command = plan

  variables {
    bootstrap_target     = "production"
    bootstrap_account_id = "123456789012"
    terraform_ci = {
      repository        = "ThanhMiracle/orderly"
      owner_id          = "127575961"
      repository_id     = "1500069755"
      plan_workloads    = { production = "lab-oderly-production" }
      apply_environment = "production"
    }
  }

  override_data {
    target = data.aws_caller_identity.current
    values = { account_id = "123456789012" }
  }

  assert {
    condition = (
      length(module.terraform_ci) == 1 &&
      aws_iam_role_policy_attachment.terraform_dev_apply["storage"].role == "lab-demo-production-github-terraform" &&
      aws_iam_policy.terraform_dev_workload_boundary["production"].name == "lab-oderly-production-workload-boundary" &&
      strcontains(aws_iam_policy.terraform_dev_apply["network"].policy, "\"production\"") &&
      !strcontains(aws_iam_policy.terraform_dev_apply["network"].policy, "\"dev\"") &&
      length(aws_iam_role_policy.terraform_deployment_history) == 0
    )
    error_message = "Production must scope the role, network tags and permissions boundary to production."
  }
}
