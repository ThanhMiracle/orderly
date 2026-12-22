aws_region       = "ap-southeast-1"
region_code      = "apse1"
prefix           = "lab"
project          = "oderly"
environment      = "dev"
cost_center      = "lab"
product_owner    = "platform-team"
contact_email    = "dtthanh2909@gmail.com"
ecr_force_delete = true

vpc_cidr = "10.10.0.0/16"

ec2_availability_zone = "ap-southeast-1a"
instance_type         = "m7i-flex.large"
ec2_install_docker    = true

delivery_enabled         = true
github_deploy_repository = "ThanhMiracle/orderly"
github_deploy_repository_ids = {
  owner      = "127575961"
  repository = "1500069755"
}

alb_ingress_cidr    = "0.0.0.0/0"
alb_target_port     = 80
nat_gateway_enabled = true

app_cookie_secure  = false
app_seed_demo_data = true

media_prefix = "media"

elasticache_node_type = "cache.t4g.micro"

db_instance_class          = "db.t4g.micro"
db_backup_retention_period = 0
db_engine_version          = "16"
db_name                    = "orderly"
db_username                = "orderly_admin"
db_password_version        = 1

subnets = {
  ap-southeast-1a = {
    public_cidr  = "10.10.1.0/24"
    private_cidr = "10.10.11.0/24"
  }
  ap-southeast-1b = {
    public_cidr  = "10.10.2.0/24"
    private_cidr = "10.10.12.0/24"
  }
}

secrets_recovery_window_in_days = 0
