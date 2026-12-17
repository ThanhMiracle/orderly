terraform {
  backend "s3" {
    key                  = "dev/terraform.tfstate"
    workspace_key_prefix = "environments"
    encrypt              = true
    use_lockfile         = true
  }
}
