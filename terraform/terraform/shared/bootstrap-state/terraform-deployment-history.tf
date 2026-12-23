resource "aws_iam_role_policy" "terraform_deployment_history" {
  for_each = setintersection(
    toset(keys(local.ci_deployment_history_arns)),
    setunion(toset(keys(local.ci_policies)), local.ci_dev_apply_targets),
  )

  name = "terraform-deployment-history"
  role = module.terraform_ci[each.key].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "ssm:PutParameter", "ssm:DeleteParameter", "ssm:AddTagsToResource", "ssm:RemoveTagsFromResource",
      ]
      Resource = local.ci_deployment_history_arns[each.key]
    }]
  })
}
