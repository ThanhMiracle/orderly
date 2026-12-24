iam = {
  use_workload_boundary = true
}

common = {
  aws_region    = "ap-southeast-1"
  region_code   = "apse1"
  prefix        = "lab"
  project       = "oderly"
  environment   = "staging"
  cost_center   = "orderly"
  product_owner = "platform-team"
  contact_email = "platform@example.com"
}

network = {
  vpc_cidr = "10.20.0.0/16"
  azs      = ["ap-southeast-1a", "ap-southeast-1b"]
}

nat_gateway = {
  enabled = true
}

ec2 = {
  instance_type  = "t3.large"
  install_docker = true
}

asg = {
  size                = 2
  min_serving_targets = 1
}

alb = {
  target_port = 8080
}

ecr = {
  force_delete = true
}

github_oidc_role = {
  repository = "ThanhMiracle/orderly"
  repository_ids = {
    owner      = "127575961"
    repository = "1500069755"
  }
}

sns = {
  # email_address = "on-call@example.com"
}

app = {
  seed_demo_data = true
}

rds = {
  backup_retention_period = 7
  skip_final_snapshot     = true
}

secrets_manager = {
  recovery_window_in_days = 0
}
