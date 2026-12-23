common = {
  aws_region    = "ap-southeast-1"
  region_code   = "apse1"
  prefix        = "lab"
  project       = "demo"
  environment   = "shared"
  cost_center   = "lab"
  product_owner = "platform-team"
  contact_email = "your-email@example.com"
}

terraform_ci = {
  repository    = "ThanhMiracle/orderly"
  owner_id      = "127575961"
  repository_id = "1500069755"
  plan_workloads = {
    dev = "lab-oderly-dev"
  }
  app_config_cleanup_targets = ["dev"]
  apply_environment          = "dev"
}
