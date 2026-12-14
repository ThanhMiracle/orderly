# Terraform AWS lab

Reusable VPC and EC2 modules, separate shared infrastructure, and one remote state per environment.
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
├── modules/ec2/       # EC2 instance in a caller-provided private subnet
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
│   ├── vpc.tf
│   ├── ec2.tf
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

- Terraform exactly 1.16.0 and AWS provider exactly 6.0.0.
- Bash, GNU Make; AWS CLI for verifying credentials.
- Optional: TFLint >= 0.46, Checkov, terraform-docs.
- AWS credentials configured through an AWS CLI profile, SSO or other supported credential chain.
  Do not store access keys in Terraform files. Dev provisioning needs EC2 and VPC access, IAM role
  and profile management including `iam:PassRole`, and `ssm:GetParameter` for the default AMI.
  The other roots require S3, STS and AWS Budgets access as applicable.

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

## 3. Deploy the dev VPC and private EC2 instance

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

Dev launches one `t3.micro` instance in the `ap-southeast-1a` private subnet with a 20 GiB encrypted
`gp3` root volume. IMDSv2 is required with a response hop limit of 2 for containers. Set
`ec2_availability_zone` and `instance_type` in `env/dev.tfvars` to change placement or size.
The default AMI comes from the Amazon Linux 2023 x86_64 public parameter. A newer AMI can cause
Terraform to replace the instance on a subsequent apply. Set `ec2_ami_id` to pin a compatible AMI
with a current SSM Agent.

The instance has no public IPv4 address or inbound rules. Its IAM instance profile and the `ssm`
and `ssmmessages` interface endpoints in its private subnet provide Session Manager access. To
start a session, use an AWS identity authorized for Session Manager and install the Session Manager
plugin locally. [AWS Session Manager documentation](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-start.html)

Terraform displays `ec2_ssm_command` after apply. To print just the command from the Terraform project root, run

```bash
terraform -chdir=dev output -raw ec2_ssm_command
```

The EC2 instance, EBS volume, and both interface endpoints can incur charges.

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

AWS-managed default networking components may still be created automatically with the VPC.
The instance security group allows HTTPS to the Systems Manager endpoints. Access to package
repositories, container registries or application services requires separate connectivity.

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
The VPC, private EC2 instance and its supporting resources share dev's state.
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
