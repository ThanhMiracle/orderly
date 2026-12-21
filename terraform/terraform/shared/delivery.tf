# Existing providers can move to the independent oidc state without changing IAM.
removed {
  from = aws_iam_openid_connect_provider.github

  lifecycle {
    destroy = false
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
