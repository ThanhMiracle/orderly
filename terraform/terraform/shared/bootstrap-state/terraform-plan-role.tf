module "terraform_ci_plan" {
  source   = "../../modules/github-oidc-role"
  for_each = local.ci_targets

  github_oidc_role = {
    name         = "${local.ci_role_names[each.key]}-plan"
    provider_arn = aws_iam_openid_connect_provider.github.arn
    subjects     = [for repo in local.ci_repositories : "repo:${repo}:environment:terraform-plan-${each.key}"]
    repository_ids = {
      owner      = var.terraform_ci.owner_id
      repository = var.terraform_ci.repository_id
    }
    git_ref              = contains(["production", "shared"], each.key) ? "refs/heads/main" : "refs/heads/${each.key}"
    max_session_duration = 7200
    tags = {
      Environment = each.key
      Category    = "security"
    }
  }
}

resource "aws_iam_role_policy" "terraform_plan_state" {
  for_each = local.ci_targets

  name = "terraform-state"
  role = module.terraform_ci_plan[each.key].name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "s3:ListBucket"
        Resource = aws_s3_bucket.state.arn
      },
      {
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "${aws_s3_bucket.state.arn}/${each.key}/terraform.tfstate"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${aws_s3_bucket.state.arn}/${each.key}/terraform.tfstate.tflock"
      },
    ]
  })
}

resource "aws_iam_role_policy" "terraform_plan_refresh" {
  for_each = local.ci_plan_workloads

  name   = "terraform-refresh"
  role   = module.terraform_ci_plan[each.key].name
  policy = aws_iam_role_policy.terraform_plan[each.key].policy
}

resource "aws_iam_role_policy" "terraform_plan_budget" {
  for_each = setintersection(local.ci_targets, toset(["shared"]))

  name = "terraform-refresh"
  role = module.terraform_ci_plan[each.key].name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["budgets:ViewBudget", "budgets:ListTagsForResource"]
      Resource = "${local.ci_arn_prefix}:budgets::${local.ci_account}:budget/*"
    }]
  })
}
