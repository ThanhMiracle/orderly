# Terraform AWS lab

Single reusable VPC module, separate shared infrastructure, and one remote state per environment.
This is a lab starter, not a production-hardened baseline.

## Layout

```text
terraform/
├── env/
│   ├── bootstrap.tfvars
│   ├── shared.tfvars
│   ├── dev.tfvars
│   └── backend.hcl.example
├── modules/vpc/
│   ├── versions.tf
│   ├── main.tf
│   ├── subnets.tf
│   ├── routes.tf
│   ├── variables.tf
│   ├── outputs.tf
│   └── tests/vpc.tftest.hcl
├── shared/
│   ├── bootstrap-state/  # local Terraform state
│   ├── provider.tf
│   ├── backend.tf
│   ├── main.tf           # account-wide monthly Budget Alert
│   ├── variables.tf
│   └── outputs.tf
├── dev/
│   ├── provider.tf
│   ├── backend.tf
│   ├── main.tf           # module.vpc only
│   ├── variables.tf
│   └── outputs.tf
├── scripts/
├── Makefile
├── .gitignore
├── .tflint.hcl
├── .checkov.yml
└── .terraform-docs.yml
```

## Prerequisites

- Terraform exactly 1.16.0; AWS provider exactly 6.0.0. All roots and the VPC module use exact version constraints.
- Bash, GNU Make; AWS CLI for verifying credentials.
- Optional: TFLint >= 0.46, Checkov, terraform-docs.
- AWS credentials configured through an AWS CLI profile, SSO or other supported credential chain.
  Do not store access keys in Terraform files. The identity must have access to VPC/EC2 networking,
  S3 backend operations, STS and AWS Budgets. Billing/account restrictions may need administrator setup.

## 1. Edit config and create the backend once

Edit `env/bootstrap.tfvars`, `env/shared.tfvars` and `env/dev.tfvars` to set your naming,
region, cost center, owner and contact. Replace the placeholder budget email before applying shared.
Ensure subnet CIDRs are non-overlapping, contained within the VPC, and AZs exist in the selected region.
Keep `prefix` and `project` consistent. Do not change the bootstrap bucket naming inputs after creation
without a deliberate state migration.

```bash
aws sts get-caller-identity
make bootstrap-state
terraform -chdir=shared/bootstrap-state destroy \
  -var-file=../../env/bootstrap.tfvars
```

This creates a versioned, encrypted, non-public S3 bucket with a TLS-only policy. The bootstrap root
has local state in `shared/bootstrap-state/terraform.tfstate`. Back it up securely; do not commit it.
The script generates `env/backend.hcl` with the bucket and region; credentials are never written there.
The backend bucket has `prevent_destroy` and `force_destroy = false`.
If using an existing S3 bucket instead, copy `env/backend.hcl.example` to `env/backend.hcl`, edit
both values and make sure equivalent protections are in place. Do not create a second bootstrap bucket.

## 2. Deploy shared Budget Alert

```bash
make init ENV=shared
make plan ENV=shared
make apply ENV=shared

make destroy ENV=shared
```

`shared` has a monthly AWS account-wide cost budget, initially USD 20. It sends actual-spend email
alerts above 50%, 80%, and 100%, plus a forecasted alert above 100%. It covers all account costs,
not just dev or the VPC. It does not stop or cap spending; AWS cost data and alerts can be delayed.
It can be changed in `env/shared.tfvars` and reapplied as needed.

## 3. Deploy dev VPC

```bash
make init ENV=dev
make plan ENV=dev
make apply ENV=dev
make output ENV=dev

make destroy ENV=dev
```

Or manually:

```bash
cd dev
terraform init -backend-config=../env/backend.hcl
terraform plan -var-file=../env/dev.tfvars -out=tfplan
terraform show tfplan
terraform apply tfplan
```

After initialization, `terraform plan -var-file=../env/dev.tfvars` is also valid. Bare `terraform init`
may prompt for bucket and region on first use because backend config cannot read tfvars.
Review the saved plan before applying. The Makefile requires an explicit `yes` for saved plan apply.

## Network defaults

| AZ | Public subnet | Private subnet |
|---|---|---|
| ap-southeast-1a | 10.10.1.0/24 | 10.10.11.0/24 |
| ap-southeast-1b | 10.10.2.0/24 | 10.10.12.0/24 |

VPC CIDR: `10.10.0.0/16`. A single Internet Gateway and public route table serve both public subnets.
Each private subnet gets its own route table, ready for a future NAT Gateway module, with no default
internet route at present. Public IPv4 auto-assignment is disabled in all subnets; a public subnet is
public because of its IGW route, not because of automatic IP assignment. Default security group rules
are removed for the new VPC. DNS support and hostnames are enabled.

No NAT Gateway, EC2, RDS, ElastiCache, IAM role, VPC endpoints or Flow Logs are created.
AWS-managed default networking components may still be created automatically with the VPC.
There are no compute charges from this configuration, but S3 state storage/requests and any applicable
budget charges can still incur cost. Private workloads will need an appropriate egress path or VPC
endpoints before they can reach services such as SSM.

## State layout

```text
s3://<state-bucket>/
├── dev/terraform.tfstate
├── dev/terraform.tfstate.tflock      # transient while locked
├── shared/terraform.tfstate
└── shared/terraform.tfstate.tflock   # transient while locked
```

Both roots use native S3 lockfiles, not DynamoDB. The state backend identity needs bucket ListBucket,
GetObject/PutObject on the state keys and GetObject/PutObject/DeleteObject on the corresponding
`.tflock` keys. Lockfile deletion is required to release locks. Do not grant state deletion unless needed.
Dev's `main.tf` can call more modules later; all of them will share dev's single state.
Never initialize two separate roots with the same backend key.

## Tags

VPC example: `lab-demo-dev-vpc-apse1-application`. Common tags are applied through provider
`default_tags`, and each network resource gets a resource-specific Name and Category=network.
The state bucket deliberately uses SensitiveData=true because state may contain sensitive values.

## QA

```bash
make fmt
make fmt-check
make validate-all
make test
make tflint
make checkov
make docs
```

Mock-provider VPC tests do not deploy AWS resources. Checkov reports findings without global
suppression. Lab-specific omissions (e.g. VPC Flow Logs, S3 KMS encryption, access logs or replication)
may trigger findings; review and address them before production use. SSE-S3 encryption is enabled.
Commit generated `.terraform.lock.hcl` files for root modules after initialization.

## Destroy dev only

```bash
make destroy ENV=dev
```

This preserves the shared budget and bootstrap bucket. To remove the budget explicitly, use
`make destroy ENV=shared`. The bootstrap state bucket is intentionally not managed by either command.
Do not delete the bucket or local bootstrap state while remote environments depend on it.
