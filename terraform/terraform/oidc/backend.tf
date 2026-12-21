terraform {
  backend "s3" {
    key          = "oidc/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
