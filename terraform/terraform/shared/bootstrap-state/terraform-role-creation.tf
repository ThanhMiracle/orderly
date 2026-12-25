resource "aws_iam_role_policy" "terraform_workload_role_creation" {
  for_each = local.ci_role_creation_targets

  name = "terraform-workload-role-creation"
  role = module.terraform_ci[each.key].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["iam:CreateRole", "iam:TagRole"]
      Resource = local.ci_workload_role_arns[each.key]
      Condition = {
        StringEquals = { "aws:RequestTag/Environment" = each.key }
      }
    }]
  })
}
