# Preserve the account-wide provider from the original workload state.
removed {
  from = aws_iam_openid_connect_provider.github

  lifecycle {
    destroy = false
  }
}


