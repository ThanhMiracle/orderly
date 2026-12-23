# Bootstrap Terraform OIDC

```bash
cd terraform/terraform
```

## Apply

```bash
AWS_PROFILE=thanh-lab make bootstrap-state ENV=dev
AWS_PROFILE=thanh-staging make bootstrap-state ENV=staging
AWS_PROFILE=thanh-product make bootstrap-state ENV=product
```

## Output

```bash
AWS_PROFILE=thanh-lab TF_WORKSPACE=default \
  TF_DATA_DIR="$PWD/shared/bootstrap-state/.terraform" \
  terraform -chdir=shared/bootstrap-state output

AWS_PROFILE=thanh-staging TF_WORKSPACE=default \
  TF_DATA_DIR="$PWD/shared/bootstrap-state/.terraform/staging" \
  terraform -chdir=shared/bootstrap-state output

AWS_PROFILE=thanh-product TF_WORKSPACE=default \
  TF_DATA_DIR="$PWD/shared/bootstrap-state/.terraform/production" \
  terraform -chdir=shared/bootstrap-state output
```

## Destroy

```bash
# Sao lưu hoặc chuyển state cần giữ trước khi làm trống bucket, kể cả các phiên bản và delete marker.
# Đặt prevent_destroy = false trong shared/bootstrap-state/main.tf và oidc.tf trước khi hủy.
# Khôi phục prevent_destroy = true sau khi hủy xong.
```

### Dev

```bash
(
  cd shared/bootstrap-state || exit 1
  export AWS_PROFILE=thanh-lab
  export TF_WORKSPACE=default
  export TF_DATA_DIR="$PWD/.terraform"
  bootstrap_account_id="$(aws --profile "$AWS_PROFILE" sts get-caller-identity --query Account --output text)" &&
    test -s terraform.tfstate &&
    terraform init -reconfigure -backend-config="path=$PWD/terraform.tfstate" &&
    terraform destroy -var-file=../../env/bootstrap.tfvars \
      -var="bootstrap_target=dev" -var="bootstrap_account_id=$bootstrap_account_id"
)
```

### Staging

```bash
(
  cd shared/bootstrap-state || exit 1
  export AWS_PROFILE=thanh-staging
  export TF_WORKSPACE=default
  export TF_DATA_DIR="$PWD/.terraform/staging"
  bootstrap_account_id="$(aws --profile "$AWS_PROFILE" sts get-caller-identity --query Account --output text)" &&
    test -s terraform.staging.tfstate &&
    terraform init -reconfigure -backend-config="path=$PWD/terraform.staging.tfstate" &&
    terraform destroy -var-file=../../env/bootstrap.staging.tfvars \
      -var="bootstrap_target=staging" -var="bootstrap_account_id=$bootstrap_account_id"
)
```

### Product

```bash
(
  cd shared/bootstrap-state || exit 1
  export AWS_PROFILE=thanh-product
  export TF_WORKSPACE=default
  export TF_DATA_DIR="$PWD/.terraform/production"
  bootstrap_account_id="$(aws --profile "$AWS_PROFILE" sts get-caller-identity --query Account --output text)" &&
    test -s terraform.production.tfstate &&
    terraform init -reconfigure -backend-config="path=$PWD/terraform.production.tfstate" &&
    terraform destroy -var-file=../../env/bootstrap.production.tfvars \
      -var="bootstrap_target=production" -var="bootstrap_account_id=$bootstrap_account_id"
)
```
