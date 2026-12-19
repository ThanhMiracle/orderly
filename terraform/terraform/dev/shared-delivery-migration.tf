# Preserve the account-wide provider from the original workload state.
removed {
  from = aws_iam_openid_connect_provider.github

  lifecycle {
    destroy = false
  }
}

# Keep historical objects intact when retiring the versioned release bucket.
removed {
  from = module.release_bucket

  lifecycle {
    destroy = false
  }
}
