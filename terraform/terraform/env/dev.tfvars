aws_region    = "ap-southeast-1"
region_code   = "apse1"
prefix        = "lab"
project       = "oderly"
environment   = "dev"
cost_center   = "lab"
product_owner = "platform-team"
contact_email = "dtthanh2909@gmail.com"

vpc_cidr = "10.10.0.0/16"

ec2_availability_zone = "ap-southeast-1a"
instance_type         = "m7i-flex.large"
ec2_install_docker    = true

# Match the GitHub OIDC subject. Use owner@ID/repo@ID for immutable subjects.
github_deploy_repository = "nilnguyen2k@107827974/orderly@1482085997"
enable_ecr               = true

alb_ingress_cidr    = "0.0.0.0/0"
alb_target_port     = 80
nat_gateway_enabled = true

app_cookie_secure  = false
app_seed_demo_data = false

media_prefix = "media"

force_delete = "true"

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
