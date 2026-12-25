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

## GitHub Actions plan and approval

1. Run bootstrap for the target AWS account to create the plan and apply roles. The `terraform_ci.apply_environment` setting enables the managed apply policies for that target. In **Settings → Environments**, use `terraform_plan_github_variables` to populate `terraform-plan-<target>` and `terraform_ci_github_variables` to populate `terraform-<target>`. Both environments use the same region and state bucket, with the distinct role ARN from their own output.
2. Restrict both environments to the target branch. Use `dev` for dev, `staging` for staging, and `main` for production or shared. Configure **Required reviewers** on `terraform-<target>`. The planning environment needs to start before review.
3. Generate a strong value with `openssl rand -hex 32` and save it as the `TF_PLAN_PASSPHRASE` secret in both environments for that target. For app targets, also provide matching `TF_DB_PASSWORD` and `TF_ADMIN_PASSWORD` secrets in both environments. Keep these values stable until pending runs finish.
4. Dispatch **Orderly Terraform** once from the target branch. Review the plan job log and approve the waiting apply job using **Review deployments**. The apply job uses the encrypted plan saved by that run. A plan with no changes finishes without approval. Saved artifacts expire after seven days.

## Destroy

```bash
# Sao lưu hoặc chuyển state cần giữ trước khi làm trống bucket, kể cả các phiên bản và delete marker.
# Đặt prevent_destroy = false trong shared/bootstrap-state/main.tf và oidc.tf trước khi hủy.
# Khôi phục prevent_destroy = true sau khi hủy xong.
```

### Dev

Run these commands from `terraform/terraform`. Check that the dev workload has been removed and back up any state history you need. Destroying bootstrap removes the state bucket and its object versions, the GitHub OIDC provider, and the Terraform CI roles.

#### 1. Check the bootstrap state

```bash
export AWS_PROFILE=thanh-lab
export TF_WORKSPACE=default
export TF_DATA_DIR="$PWD/shared/bootstrap-state/.terraform"
terraform -chdir=shared/bootstrap-state init -input=false \
  -backend-config="path=$PWD/shared/bootstrap-state/terraform.tfstate"
terraform -chdir=shared/bootstrap-state state list
```

If `state list` is empty while the bootstrap resources still exist in AWS, review the bootstrap recovery plan. A state file can contain metadata while tracking zero resources.

```bash
make bootstrap-plan ENV=dev
make bootstrap-state ENV=dev
```

Review the imports and any proposed additions or updates before typing `yes` at the bootstrap prompt. Once bootstrap finishes, run `terraform -chdir=shared/bootstrap-state state list` again. Continue when it lists the dev bootstrap resources you intend to remove.

#### 2. Review the destroy plan

```bash
umask 077
bootstrap_account_id="$(aws sts get-caller-identity --query Account --output text)" &&
  test "$bootstrap_account_id" = 979375015501 &&
  terraform -chdir=shared/bootstrap-state plan -destroy \
    -var-file=../../env/bootstrap.tfvars \
    -var="bootstrap_target=dev" \
    -var="bootstrap_account_id=$bootstrap_account_id" \
    -out="$TF_DATA_DIR/dev-bootstrap-destroy.tfplan" &&
  terraform -chdir=shared/bootstrap-state show "$TF_DATA_DIR/dev-bootstrap-destroy.tfplan"
```

#### 3. Apply the reviewed plan

Run this only after confirming the AWS account and the resources listed for deletion. Applying a saved plan starts deletion immediately.

```bash
terraform -chdir=shared/bootstrap-state apply "$TF_DATA_DIR/dev-bootstrap-destroy.tfplan"
terraform -chdir=shared/bootstrap-state state list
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
