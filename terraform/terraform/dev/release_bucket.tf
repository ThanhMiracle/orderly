module "release_bucket" {
  source = "../modules/s3"
  count  = local.release_enabled ? 1 : 0

  bucket_name          = local.release_bucket
  force_destroy        = false
  create_only_prefixes = ["builds/*", "*/runs/*", "*/inflight.json"]
  tags                 = { Category = "deployment" }
}

resource "aws_iam_role_policy" "github_publish_release" {
  count = local.github_deploy_enabled ? 1 : 0
  name  = "write-release-manifest"
  role  = module.github_publish[0].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "s3:PutObject"
      Resource = "${local.release_arn}/builds/*"
    }]
  })
}
