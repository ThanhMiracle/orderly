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

  assert {
    condition     = length(aws_iam_role_policy.terraform_workload_role_creation) == 0
    error_message = "A plan workload must opt in before Terraform can create its IAM roles."
  }

  assert {
    condition     = length(aws_iam_policy.terraform_dev_apply) == 0
    error_message = "Plan-only identities must not receive managed apply policies."
  }

  assert {
    condition     = length(aws_iam_role_policy.terraform_deployment_history) == 0
    error_message = "Plan-only identities must not be able to write or delete the deployment parameter."
  }
}

run "dev_apply" {
  variables {
    terraform_ci = {
      repository    = "example/orderly"
      owner_id      = "1"
      repository_id = "2"
      plan_workloads = {
        dev     = "lab-oderly-dev"
        staging = "lab-oderly-staging"
      }
      dev_apply_enabled              = true
      workload_role_creation_targets = ["dev"]
    }
  }
  command = plan

  assert {
    condition = (
      toset(keys(aws_iam_policy.terraform_dev_apply)) == toset(["compute", "iam", "network", "services", "storage"]) &&
      alltrue([for attachment in aws_iam_role_policy_attachment.terraform_dev_apply : attachment.role == module.terraform_ci["dev"].name]) &&
      length(aws_iam_role_policy.terraform_workload_role_creation) == 0
    )
    error_message = "The managed policies must replace the narrow creation policy and attach only to the dev CI role."
  }

  assert {
    condition = alltrue([
      for statement in jsondecode(aws_iam_policy.terraform_dev_apply["iam"].policy).Statement :
      statement.Condition.StringEquals["iam:PermissionsBoundary"] == "arn:aws:iam::123456789012:policy/lab-oderly-dev-workload-boundary"
      if try(contains(tolist(statement.Action), "iam:PutRolePolicy"), statement.Action == "iam:CreateRole")
    ])
    error_message = "Creating roles and assigning inline permissions must require the bootstrap-managed runtime boundary."
  }

  assert {
    condition = (
      contains(jsondecode(aws_iam_role_policy.terraform_state["dev"].policy).Statement[1].Action, "s3:PutObject") &&
      !contains(jsondecode(aws_iam_role_policy.terraform_state["staging"].policy).Statement[1].Action, "s3:PutObject")
    )
    error_message = "Only the apply-enabled environment should gain state write access."
  }

  assert {
    condition = (
      toset(keys(aws_iam_role_policy.terraform_deployment_history)) == toset(["dev"]) &&
      contains(jsondecode(aws_iam_role_policy.terraform_deployment_history["dev"].policy).Statement[0].Action, "ssm:DeleteParameter") &&
      jsondecode(aws_iam_role_policy.terraform_deployment_history["dev"].policy).Statement[0].Resource == "arn:aws:ssm:${var.common.aws_region}:123456789012:parameter/orderly/lab-oderly-dev/deployments"
    )
    error_message = "The dev apply role can delete only its own deployment parameter."
  }

  assert {
    condition = one([
      for statement in jsondecode(aws_iam_policy.terraform_dev_apply["storage"].policy).Statement :
      statement.Condition.StringEquals["aws:RequestTag/Name"] if statement.Sid == "CreateTaggedWorkloadKey"
    ]) == "lab-oderly-dev-kms-${var.common.region_code}-postgres-secret"
    error_message = "The key creation policy must match the KMS Name tag sent by the dev workload."
  }

  assert {
    condition = one([
      for statement in jsondecode(aws_iam_policy.terraform_dev_apply["storage"].policy).Statement :
      statement.Condition.StringEquals["aws:ResourceTag/Name"] if statement.Sid == "ManageWorkloadKey"
    ]) == "lab-oderly-dev-kms-${var.common.region_code}-postgres-secret"
    error_message = "The KMS management policy must match the Name tag on the created key."
  }
}

run "staging_ci_role" {
  command = plan

  variables {
    bootstrap_account_id = "123456789012"
    terraform_ci = {
      repository     = "example/orderly"
      owner_id       = "1"
      repository_id  = "2"
      plan_workloads = { staging = "lab-oderly-staging" }
      policy_arns    = { staging = "arn:aws:iam::123456789012:policy/orderly-staging-terraform-apply" }
    }
  }

  assert {
    condition     = toset(keys(module.terraform_ci)) == toset(["staging"]) && module.terraform_ci["staging"].name == "${var.common.prefix}-${var.common.project}-staging-github-terraform"
    error_message = "The staging bootstrap must create only its own Terraform CI role."
  }

  assert {
    condition = (
      aws_iam_role_policy_attachment.terraform_ci["staging"].role == module.terraform_ci["staging"].name &&
      aws_iam_role_policy_attachment.terraform_ci["staging"].policy_arn == var.terraform_ci.policy_arns.staging &&
      length(aws_iam_policy.terraform_dev_apply) == 0
    )
    error_message = "The staging role must use the staging apply policy supplied to bootstrap."
  }

  assert {
    condition = contains(one([
      for statement in jsondecode(aws_iam_role_policy.terraform_plan["staging"].policy).Statement :
      statement.Action if try(statement.Sid, "") == "RegionalResourceMetadata"
    ]), "secretsmanager:GetRandomPassword")
    error_message = "The staging workflow needs to open the ephemeral demo account password resources."
  }

  assert {
    condition = (
      contains(jsondecode(aws_iam_role_policy.terraform_state["staging"].policy).Statement[1].Action, "s3:PutObject") &&
      jsondecode(aws_iam_role_policy.terraform_state["staging"].policy).Statement[1].Resource == "${aws_s3_bucket.state.arn}/staging/terraform.tfstate"
    )
    error_message = "The staging apply role must write only the staging state key."
  }
}

run "dev_workload_role_creation" {
  variables {
    terraform_ci = {
      repository    = "example/orderly"
      owner_id      = "1"
      repository_id = "2"
      plan_workloads = {
        dev     = "lab-oderly-dev"
        staging = "lab-oderly-staging"
      }
      workload_role_creation_targets = ["dev"]
    }
  }
  command = plan

  assert {
    condition = (
      toset(keys(aws_iam_role_policy.terraform_workload_role_creation)) == toset(["dev"]) &&
      aws_iam_role_policy.terraform_workload_role_creation["dev"].role == module.terraform_ci["dev"].name
    )
    error_message = "Only the dev CI role should receive the workload role creation policy."
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.terraform_workload_role_creation["dev"].policy).Statement == jsondecode(jsonencode([{
      Effect = "Allow"
      Action = ["iam:CreateRole", "iam:TagRole"]
      Resource = [
        "arn:aws:iam::123456789012:role/lab-oderly-dev-ec2-${var.common.region_code}-application",
        "arn:aws:iam::123456789012:role/lab-oderly-dev-github-publish",
        "arn:aws:iam::123456789012:role/lab-oderly-dev-github-deploy",
      ]
      Condition = { StringEquals = { "aws:RequestTag/Environment" = "dev" } }
    }]))
    error_message = "The policy must grant only role creation and tagging for the three environment-tagged dev role ARNs."
  }

  assert {
    condition = (
      contains(jsondecode(aws_iam_role_policy.terraform_state["dev"].policy).Statement[1].Action, "s3:PutObject") &&
      !contains(jsondecode(aws_iam_role_policy.terraform_state["staging"].policy).Statement[1].Action, "s3:PutObject")
    )
    error_message = "The role creation opt-in must make only the dev state writable."
  }
}
