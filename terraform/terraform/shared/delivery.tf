resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]

  tags = {
    Name     = "${var.prefix}-${var.project}-shared-oidc-${var.region_code}-github"
    Category = "security"
  }
}

removed {
  from = module.ecr

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.release_bucket

  lifecycle {
    destroy = false
  }
}

removed {
  from = aws_iam_role_policy.github_publish_release

  lifecycle {
    destroy = false
  }
}

removed {
  from = module.github_publish

  lifecycle {
    destroy = false
  }
}
