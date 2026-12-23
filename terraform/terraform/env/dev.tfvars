common = {
  aws_region    = "ap-southeast-1"
  region_code   = "apse1"
  prefix        = "lab"
  project       = "oderly"
  environment   = "dev"
  cost_center   = "lab"
  product_owner = "platform-team"
  contact_email = "dtthanh2909@gmail.com"
}

network = {
  vpc_cidr = "10.10.0.0/16"
  azs      = ["ap-southeast-1a", "ap-southeast-1b"]
}

nat_gateway = {
  enabled = true
}

ec2 = {
  availability_zone = "ap-southeast-1a"
  instance_type     = "m7i-flex.large"
  install_docker    = true
}

alb = {
  ingress_cidr = "0.0.0.0/0"
  target_port  = 80
}

ecr = {
  force_delete = true
}

iam = {
  use_workload_boundary = true
}

delivery = {
  enabled = true
}

github_oidc_role = {
  repository = "ThanhMiracle/orderly"
  repository_ids = {
    owner      = "127575961"
    repository = "1500069755"
  }
}

app = {
  cookie_secure  = false
  seed_demo_data = true
}

s3 = {
  media_prefix = "media"
}

elasticache = {
  node_type = "cache.t4g.micro"
}

rds = {
  instance_class          = "db.t4g.micro"
  backup_retention_period = 0
  engine_version          = "16"
  database_name           = "orderly"
  username                = "orderly_admin"
  password_version        = 1
  skip_final_snapshot     = true
}

secrets_manager = {
  recovery_window_in_days = 0
}
