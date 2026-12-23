common = {
  aws_region    = "ap-southeast-1"
  region_code   = "apse1"
  prefix        = "lab"
  project       = "demo"
  environment   = "shared"
  cost_center   = "orderly"
  product_owner = "platform-team"
  contact_email = "platform@example.com"
}

terraform_ci = {
  apply_environment          = "staging"
  app_config_cleanup_targets = ["staging"]

  repository    = "ThanhMiracle/orderly"
  owner_id      = "127575961"
  repository_id = "1500069755"

  plan_workloads = {
    staging = "lab-oderly-staging"
  }

  # Set policy_arns.staging to the staging account's workload apply policy
  # ARN when enabling workflow apply. The bootstrap role can already plan.
  policy_arns = {}
}
