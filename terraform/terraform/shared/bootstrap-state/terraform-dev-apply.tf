locals {
  ci_dev_prefix       = lookup(local.ci_plan_workloads, local.ci_apply_environment, "")
  ci_dev_account      = "${var.common.aws_region}:${local.ci_account}"
  ci_dev_iam          = "${local.ci_arn_prefix}:iam::${local.ci_account}"
  ci_dev_role_arns    = lookup(local.ci_workload_role_arns, local.ci_apply_environment, [])
  ci_dev_ec2_name     = "${local.ci_dev_prefix}-ec2-${var.common.region_code}-application"
  ci_dev_ec2_role     = "${local.ci_dev_iam}:role/${local.ci_dev_ec2_name}"
  ci_dev_profile      = "${local.ci_dev_iam}:instance-profile/${local.ci_dev_ec2_name}"
  ci_dev_ssm_core     = "${local.ci_arn_prefix}:iam::aws:policy/AmazonSSMManagedInstanceCore"
  ci_dev_boundary     = "${local.ci_dev_iam}:policy/${local.ci_dev_prefix}-workload-boundary"
  ci_dev_ec2          = "${local.ci_arn_prefix}:ec2:${local.ci_dev_account}"
  ci_dev_ssm          = "${local.ci_arn_prefix}:ssm:${local.ci_dev_account}"
  ci_dev_ssm_document = "${local.ci_arn_prefix}:ssm:${var.common.aws_region}::document/AWS-RunShellScript"
  ci_dev_bucket       = "${local.ci_arn_prefix}:s3:::${local.ci_dev_prefix}-${local.ci_account}-${var.common.aws_region}-media"
  ci_dev_repositories = [for name in ["backend", "web"] : "${local.ci_arn_prefix}:ecr:${local.ci_dev_account}:repository/${local.ci_dev_prefix}-${name}"]
  ci_dev_secret_arns  = lookup(local.ci_plan_secrets, local.ci_apply_environment, [])
  ci_dev_db_name      = "rds-${local.ci_dev_prefix}-${var.common.region_code}-postgres"
  ci_dev_cache_name   = "${local.ci_dev_prefix}-${var.common.region_code}-valkey"
  ci_dev_sns          = "${local.ci_arn_prefix}:sns:${local.ci_dev_account}:${local.ci_dev_prefix}-deployment"
  ci_dev_logs         = "${local.ci_arn_prefix}:logs:${local.ci_dev_account}:log-group:/orderly/${local.ci_dev_prefix}"
  ci_dev_kms          = "${local.ci_arn_prefix}:kms:${local.ci_dev_account}"
  ci_dev_kms_key_name = "${local.ci_dev_prefix}-kms-${var.common.region_code}-postgres-secret"
  ci_dev_region       = { StringEquals = { "aws:RequestedRegion" = var.common.aws_region } }
  ci_dev_request_tag  = { StringEquals = { "aws:RequestTag/Environment" = local.ci_apply_environment } }
  ci_dev_resource_tag = { StringEquals = { "aws:ResourceTag/Environment" = local.ci_apply_environment } }

  ci_dev_iam_statements = [
    {
      Sid      = "CreateBoundedWorkloadRoles"
      Effect   = "Allow"
      Action   = "iam:CreateRole"
      Resource = local.ci_dev_role_arns
      Condition = {
        StringEquals = {
          "iam:PermissionsBoundary"    = local.ci_dev_boundary
          "aws:RequestTag/Environment" = local.ci_apply_environment
        }
      }
    },
    {
      Sid       = "SetWorkloadBoundary"
      Effect    = "Allow"
      Action    = "iam:PutRolePermissionsBoundary"
      Resource  = local.ci_dev_role_arns
      Condition = { StringEquals = { "iam:PermissionsBoundary" = local.ci_dev_boundary } }
    },
    {
      Sid       = "WriteBoundedWorkloadPolicies"
      Effect    = "Allow"
      Action    = ["iam:PutRolePolicy", "iam:UpdateAssumeRolePolicy"]
      Resource  = local.ci_dev_role_arns
      Condition = { StringEquals = { "iam:PermissionsBoundary" = local.ci_dev_boundary } }
    },
    {
      Sid      = "ManageWorkloadRoles"
      Effect   = "Allow"
      Action   = ["iam:TagRole", "iam:UntagRole", "iam:UpdateRole", "iam:DeleteRolePolicy", "iam:DeleteRole"]
      Resource = local.ci_dev_role_arns
    },
    {
      Sid       = "ManageEc2SsmAttachment"
      Effect    = "Allow"
      Action    = ["iam:AttachRolePolicy", "iam:DetachRolePolicy"]
      Resource  = local.ci_dev_ec2_role
      Condition = { ArnEquals = { "iam:PolicyARN" = local.ci_dev_ssm_core, "iam:PermissionsBoundary" = local.ci_dev_boundary } }
    },
    {
      Sid    = "ManageEc2InstanceProfile"
      Effect = "Allow"
      Action = [
        "iam:CreateInstanceProfile", "iam:DeleteInstanceProfile",
        "iam:TagInstanceProfile", "iam:UntagInstanceProfile",
        "iam:AddRoleToInstanceProfile", "iam:RemoveRoleFromInstanceProfile",
      ]
      Resource = local.ci_dev_profile
    },
    {
      Sid       = "PassEc2WorkloadRole"
      Effect    = "Allow"
      Action    = "iam:PassRole"
      Resource  = local.ci_dev_ec2_role
      Condition = { StringEqualsIfExists = { "iam:PassedToService" = "ec2.amazonaws.com" } }
    },
    {
      Sid      = "CreateWorkloadServiceLinkedRoles"
      Effect   = "Allow"
      Action   = "iam:CreateServiceLinkedRole"
      Resource = "${local.ci_dev_iam}:role/aws-service-role/*"
      Condition = {
        StringEquals = { "iam:AWSServiceName" = [
          "elasticache.amazonaws.com", "elasticloadbalancing.amazonaws.com", "rds.amazonaws.com",
        ] }
      }
    },
  ]

  ci_dev_policy_statements = {
    compute  = concat(local.ci_dev_compute_statements, [for statement in local.ci_fleet_statements : statement if local.ci_rolling])
    iam      = local.ci_dev_iam_statements
    network  = local.ci_dev_network_statements
    services = local.ci_dev_service_statements
    storage  = local.ci_dev_storage_statements
  }

  # The policy categories are known during import even when the ARNs are not.
  ci_dev_apply_policies = {
    for category, statements in local.ci_dev_policy_statements : category => statements if local.ci_apply_enabled
  }
}

# Preserve the original resource addresses for accounts with existing dev state.
resource "aws_iam_policy" "terraform_dev_apply" {
  for_each = local.ci_dev_apply_policies

  name        = "${local.ci_dev_prefix}-terraform-apply-${each.key}"
  description = "Terraform apply permissions for the Orderly ${local.ci_apply_environment} workload (${each.key})."
  policy      = jsonencode({ Version = "2012-10-17", Statement = each.value })

  lifecycle {
    # IAM descriptions are immutable. Keep the original text on imported policies.
    ignore_changes = [description]

    precondition {
      condition     = length(jsonencode({ Version = "2012-10-17", Statement = each.value })) <= 6144
      error_message = "Each managed Terraform apply policy must fit the IAM managed policy size quota."
    }
  }
}

resource "aws_iam_role_policy_attachment" "terraform_dev_apply" {
  for_each = local.ci_dev_apply_policies

  role       = module.terraform_ci[local.ci_apply_environment].name
  policy_arn = aws_iam_policy.terraform_dev_apply[each.key].arn
}
